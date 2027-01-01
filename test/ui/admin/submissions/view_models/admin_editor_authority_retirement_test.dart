import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show AuthChangeEvent, AuthResponse;

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';

void main() {
  const account = AdminEditorSessionHarness.accountA;
  late AdminSubmissionEditorViewModel vm;
  setUp(() => addTearDown(installCommandTestReporting(MockLogger())));

  testOwnerUI('silently retired authority refuses Editor Save and typing '
      'before the frame', (tester) async {
    final local = AdminEditorSessionHarness();
    final remote = FakeAdminContentSubmissionRepository();
    final auth = ControllableAdminAuth(
      initialUser: makeAuthUser(id: account, isAdmin: true),
    );
    vm = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: FakeContentSubmissionRepository(),
      editorSession: local.session,
      auth: auth.viewModel,
    );
    try {
      await tester.idle();
      final interval = auth.viewModel.authority!;
      expect(vm.activate(accountId: account), isA<Success<void>>());
      final activation = vm.activation!;
      vm
        ..fields.setName('Authorized name', activation: activation)
        ..fields.setCity('Campobasso', activation: activation)
        ..fields.setCategory(ContentCategory.history, activation: activation);
      final before = local.session.state!;
      expect(before.current.name, 'Authorized name');
      expect(before.hasDiscardableWork, isTrue);
      expect(vm.save.canRequest, isTrue);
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

      vm.fields.setName('Obsolete name', activation: activation);
      final admitted = vm.save.request(activation: activation);
      expect(
        (admitted, vm.fields.name),
        (false, 'Authorized name'),
        reason:
            'the installed activation cannot admit Save or local typing '
            'once its Auth interval has retired',
      );
      expect(local.session.state, same(before));
      expect(vm.operations.save.executionId, isNull);
      expect(vm.operations.save.isRunning, isFalse);
      expect(notifications, 0);
      expect(remote.createInputs, isEmpty);

      tester.binding.scheduleFrame();
      await tester.pump();
      expect(notifications, 1);
      expect(vm.isActivationCurrent(activation), isFalse);
      expect(vm.activation, isNull);
      expect(vm.fields.name, isNull);
      expect(local.session.state, isNull);
      expect(remote.createInputs, isEmpty);
    } finally {
      auth.dispose();
    }
  }, disposeOwners: () => vm.dispose());

  testOwnerUI(
    'same-account successor grant retires the original Editor before the frame',
    (tester) async {
      final local = AdminEditorSessionHarness();
      final remote = FakeAdminContentSubmissionRepository();
      final user = makeAuthUser(id: account, isAdmin: true);
      final auth = ControllableAdminAuth(initialUser: user);
      vm = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: FakeContentSubmissionRepository(),
        editorSession: local.session,
        auth: auth.viewModel,
      );
      final password = Completer<AuthResponse>();
      try {
        await tester.idle();
        final interval = auth.viewModel.authority!;
        expect(vm.activate(accountId: account), isA<Success<void>>());
        final activation = vm.activation!;
        vm.fields.setName('Original unsaved name', activation: activation);
        expect(vm.hasDiscardableWork, isTrue);
        expect(vm.canRequestExit, isTrue);
        expect(auth.viewModel.ownsLiveAuthority(interval), isTrue);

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
        expect(vm.fields.name, isNull);
        expect(vm.save.request(activation: activation), isFalse);
        expect(
          vm.activate(accountId: account, submissionId: 8),
          isA<Success<void>>(),
        );
        final next = vm.activation!;
        expect(next.owner, isNot(activation.owner));
        expect(vm.fields.name, isNull);
        expect(local.session.state!.fieldWriteIntent, isNull);
        expect(local.session.state!.effective.name, isNull);
        expect(vm.operations.save.executionId, isNull);
        expect(vm.operations.mutationRunning, isFalse);
        vm
          ..fields.setName('Successor name', activation: next)
          ..fields.setName('Obsolete name', activation: activation);
        expect(vm.save.request(activation: activation), isFalse);
        expect(vm.fields.name, 'Successor name');
        final nextState = local.session.state;
        final notificationsBeforeFrame = notifiedAuthorities.length;

        tester.binding.scheduleFrame();
        await tester.pump();
        expect(notifiedAuthorities, hasLength(notificationsBeforeFrame));
        expect(auth.viewModel.authority, same(successor));
        expect(vm.activation, same(next));
        expect(local.session.state, same(nextState));
        expect(remote.createInputs, isEmpty);
      } finally {
        if (!password.isCompleted) password.complete(AuthResponse());
        auth.dispose();
      }
    },
    disposeOwners: () => vm.dispose(),
  );

  // The SDK can lose its session before it delivers the Auth event.
  for (final (lane, name) in AdminEditorCommandHarness.laneNames.indexed) {
    late AdminEditorCommandHarness harness;
    testOwnerUI('$name sends nothing once its session is silently lost', (
      tester,
    ) async {
      harness = AdminEditorCommandHarness();
      await harness.open();
      expect(harness.requests[0](), isTrue);
      await pumpCommandTurns(tester);
      harness
        ..hold()
        ..owner.addListener(() => harness.auth.setSession(null));

      expect(harness.requests[lane](), isTrue);
      await pumpCommandTurns(tester);

      expect(harness.calls, everyElement(0));
      expect(harness.owner.activation, isNull);
      expect(harness.owner.operations.isIdle, isTrue);
    }, disposeOwners: () => harness.owner.dispose());

    testOwnerUI(
      '$name shows no late failure once its session is silently lost',
      (tester) async {
        harness = AdminEditorCommandHarness();
        await harness.open();
        expect(harness.requests[0](), isTrue);
        await pumpCommandTurns(tester);
        harness.hold();
        expect(harness.requests[lane](), isTrue);
        await pumpCommandTurns(tester);
        expect(harness.calls[lane], 1);

        harness.auth.setSession(null);
        harness.releaseLane(lane, error: StateError('late original'));
        await pumpCommandTurns(tester);

        expect(harness.snapshots.any((item) => item.hasFailure), isFalse);
        expect(harness.owner.activation, isNull);
        expect(harness.owner.operations.isIdle, isTrue);
      },
      disposeOwners: () => harness.owner.dispose(),
    );
  }
}
