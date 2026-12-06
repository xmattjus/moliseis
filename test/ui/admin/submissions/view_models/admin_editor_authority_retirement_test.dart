import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthResponse;

import '../../../../support/admin_draft_repositories.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';

void main() {
  const account = AdminDraftSessionHarness.accountA;
  late AdminSubmissionEditorViewModel vm;
  setUp(() => addTearDown(installCommandTestReporting(MockLogger())));

  testOwnerUI('silently retired authority refuses Editor Save and typing '
      'before the frame', (tester) async {
    final local = AdminDraftSessionHarness();
    final remote = FakeAdminContentSubmissionRepository();
    vm = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: FakeContentSubmissionRepository(),
      draftSession: local.session,
    );
    final auth = ControllableAdminAuth(
      initialUser: makeAuthUser(id: account, isAdmin: true),
    );
    try {
      await tester.idle();
      final interval = auth.viewModel.authority!;
      vm.bindAuth(auth.viewModel);
      expect(await vm.activate(accountId: account), isA<Success<void>>());
      final activation = vm.activation!;
      vm
        ..setName('Authorized name', activation: activation)
        ..setCity('Campobasso', activation: activation)
        ..setCategory(ContentCategory.history, activation: activation);
      final before = local.session.state!;
      expect(before.current.name, 'Authorized name');
      expect(before.hasUncheckpointedChanges, isTrue);
      expect(vm.canRequestSave, isTrue);
      expect(auth.viewModel.ownsLiveAuthority(interval), isTrue);
      var notifications = 0;
      auth.viewModel.addListener(() => notifications++);

      auth.setSession(null);
      expect(
        auth.viewModel.ownsLiveAuthority(interval, deferNotification: true),
        isFalse,
      );
      expect(auth.viewModel.authority, isNull);
      expect(notifications, 0);
      expect(vm.activation, same(activation));
      expect(vm.isActivationCurrent(activation), isTrue);

      vm.setName('Obsolete name', activation: activation);
      final admitted = vm.requestSave(activation: activation);
      expect(
        (admitted, vm.name),
        (false, 'Authorized name'),
        reason:
            'the installed activation cannot admit Save or local typing '
            'once its Auth interval has retired',
      );
      expect(local.session.state, same(before));
      expect(vm.saveExecutionId, isNull);
      expect(vm.isSaveRunning, isFalse);
      expect(notifications, 0);
      expect(local.drafts.saves, isEmpty);
      expect(remote.createInputs, isEmpty);

      tester.binding.scheduleFrame();
      await tester.pump();
      expect(notifications, 1);
      expect(vm.isActivationCurrent(activation), isFalse);
      expect(vm.activation, isNull);
      expect(vm.name, isNull);
      expect(local.session.state, isNull);
      final preserved = local.drafts.saves.single;
      expect(preserved.owner, activation.owner);
      expect(preserved.snapshot, before.current);
      expect(local.drafts.drafts[activation.owner.lookupKey], preserved);
      expect(remote.createInputs, isEmpty);
    } finally {
      auth.dispose();
    }
  }, disposeOwners: () => vm.dispose());

  testOwnerUI(
    'same-account successor grant retires the original Editor before the frame',
    (tester) async {
      final local = AdminDraftSessionHarness();
      final remote = FakeAdminContentSubmissionRepository();
      vm = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: FakeContentSubmissionRepository(),
        draftSession: local.session,
      );
      final user = makeAuthUser(id: account, isAdmin: true);
      final auth = ControllableAdminAuth(initialUser: user);
      final password = Completer<AuthResponse>();
      final checkpoint = Completer<Result<void>>();
      try {
        await tester.idle();
        final interval = auth.viewModel.authority!;
        vm.bindAuth(auth.viewModel);
        expect(await vm.activate(accountId: account), isA<Success<void>>());
        final activation = vm.activation!;
        vm.setName('Original unsaved name', activation: activation);
        expect(vm.hasUncheckpointedChanges, isTrue);
        expect(vm.canRequestExit, isTrue);
        expect(auth.viewModel.ownsLiveAuthority(interval), isTrue);
        local.drafts.onSave = (_) => checkpoint.future;

        // Start password login while the original interval can still receive
        // its command notifications. Verification admission would notify
        // while authority is null and retire the Editor before the grant.
        auth.onPassword = () => password.future;
        expect(
          auth.viewModel.requestLogin((
            email: 'admin@example.test',
            password: 'fixture-password',
          )),
          isTrue,
        );
        await tester.idle();
        expect(auth.passwordCalls, 1);
        expect(auth.viewModel.authority, same(interval));
        expect(vm.activation, same(activation));
        final notifiedAuthorities = <Object?>[];
        auth.viewModel.addListener(
          () => notifiedAuthorities.add(auth.viewModel.authority),
        );

        auth.setUser(user);
        expect(
          auth.viewModel.ownsLiveAuthority(interval, deferNotification: true),
          isFalse,
        );
        auth.emit(AuthChangeEvent.signedIn);
        await tester.idle();
        expect(auth.viewModel.authority, isNull);
        expect(notifiedAuthorities, isEmpty);
        expect(vm.activation, same(activation));
        expect(vm.isActivationCurrent(activation), isTrue);
        expect(local.drafts.saves, isEmpty);

        password.complete(
          AuthResponse(session: auth.client.currentSession, user: user),
        );
        await tester.idle();
        final successor = auth.viewModel.authority!;
        expect(successor, isNot(same(interval)));
        expect(successor.accountId, interval.accountId);
        expect(successor.sessionId, isNot(interval.sessionId));
        expect(auth.viewModel.isAdmin, isTrue);
        expect(auth.viewModel.ownsLiveAuthority(successor), isTrue);
        expect(notifiedAuthorities, isNotEmpty);
        expect(notifiedAuthorities, everyElement(same(successor)));
        expect(
          vm.isActivationCurrent(activation),
          isFalse,
          reason: 'an Admin grant for a different interval retires the Editor',
        );
        expect(vm.activation, isNull);
        expect(local.session.state, isNull);
        expect(vm.name, isNull);
        expect(vm.requestSave(activation: activation), isFalse);
        final preserved = local.drafts.saves.single;
        expect(preserved.owner, activation.owner);
        expect(preserved.snapshot.name, 'Original unsaved name');
        expect(local.drafts.drafts[activation.owner.lookupKey], isNull);

        final opening = vm.activate(accountId: account, submissionId: 8);
        expect(local.session.state!.owner.submissionId, 8);
        expect(local.session.state!.ready, isFalse);
        checkpoint.complete(const Result.success(null));
        expect(await opening, isA<Success<void>>());
        final next = vm.activation!;
        expect(next.owner, isNot(activation.owner));
        expect(vm.name, isNull);
        expect(local.session.state!.physicalCheckpoint, isNull);
        expect(local.session.state!.effective.name, isNull);
        expect(vm.saveExecutionId, isNull);
        expect(vm.operationRunning, isFalse);
        vm
          ..setName('Successor name', activation: next)
          ..setName('Obsolete name', activation: activation);
        expect(vm.requestSave(activation: activation), isFalse);
        expect(vm.name, 'Successor name');
        final nextState = local.session.state;
        final notificationsBeforeFrame = notifiedAuthorities.length;

        tester.binding.scheduleFrame();
        await tester.pump();
        expect(notifiedAuthorities, hasLength(notificationsBeforeFrame));
        expect(auth.viewModel.authority, same(successor));
        expect(vm.activation, same(next));
        expect(local.session.state, same(nextState));
        expect(local.drafts.saves, [preserved]);
        expect(local.drafts.drafts.values, [preserved]);
        expect(remote.createInputs, isEmpty);
      } finally {
        if (!password.isCompleted) password.complete(AuthResponse());
        if (!checkpoint.isCompleted) {
          checkpoint.complete(const Result.success(null));
        }
        auth.dispose();
      }
    },
    disposeOwners: () => vm.dispose(),
  );
}
