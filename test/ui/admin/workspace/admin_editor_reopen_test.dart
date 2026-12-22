import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

import '../../../support/admin_editor_interactions.dart';
import '../../../support/admin_editor_reopen_fixture.dart';
import '../../../support/command_test_support.dart';
import '../../../support/fake_repositories.dart';

/// Opening an existing submission while earlier Editor work is pending
/// (OpenSpec change `fix-admin-editor-reopen-admission`, group 1 and 3).
void main() {
  late AdminEditorReopenFixture fixture;
  setUp(() => fixture = AdminEditorReopenFixture());

  /// Opens A (submission 1), enters [work] and retires A.
  Future<void> leavePending(WidgetTester tester, EarlierWork work) async {
    await fixture.start(tester);
    if (work == EarlierWork.load) {
      fixture.harness.repository.onGetById = (_) => fixture.load.future;
    }
    await fixture.open(tester, 1);
    await fixture.enter(tester, work);
    fixture.harness.repository.onGetById = null;
    if (work == EarlierWork.candidates || work == EarlierWork.preview) {
      await fixture.leave(tester);
    } else {
      fixture.replaceAuthority();
      await fixture.frames(tester);
      expect(fixture.editorOpen, isFalse);
    }
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(fixture.reads, [1]);
  }

  for (final work in EarlierWork.values) {
    for (final target in [1, 2]) {
      for (final outcome in WorkOutcome.values) {
        testOwnerUI(
          'opening $target waits for ${work.name} of 1 (${outcome.name})',
          (tester) async {
            await leavePending(tester, work);
            await fixture.open(tester, target);
            fixture.expectWaiting(tester);
            expect(fixture.reads, [1]);
            // Only operations the current rules exclude are refused.
            if (work == EarlierWork.reject) {
              expect(fixture.owner.canRequestReject, isFalse);
              expect(fixture.owner.canRequestSave, isFalse);
              expect(fixture.owner.canRequestFindCandidates, isTrue);
            }

            // The row current at settlement, not at opening, must be shown.
            fixture.harness.repository.getByIdResults[target] = Result.success(
              fixture.detail(target, name: 'Current $target'),
            );
            fixture.settle(work, outcome);
            await fixture.frames(tester);

            expect(fixture.reads, [1, target]);
            fixture
              ..expectShown(target, name: 'Current $target')
              ..expectReported(outcome);
            await fixture.frames(tester);
            expect(fixture.reads, [1, target]);
          },
          disposeOwners: () => fixture.dispose(),
        );
      }
    }
  }

  testOwnerUI('opening with nothing pending loads at once', (tester) async {
    await fixture.start(tester);
    await fixture.open(tester, 2);
    expect(fixture.reads, [2]);
    fixture.expectShown(2);
  }, disposeOwners: () => fixture.dispose());

  const work = [
    EarlierWork.candidates,
    EarlierWork.preview,
    EarlierWork.reject,
  ];
  for (final order in const [
    [0, 1, 2],
    [2, 1, 0],
    [1, 2, 0],
  ]) {
    testOwnerUI('several earlier operations settle in order $order', (
      tester,
    ) async {
      await fixture.start(tester);
      await fixture.open(tester, 1);
      // Candidates stay admissible during a mutation; preview does not.
      await fixture.enter(tester, EarlierWork.preview);
      await fixture.enter(tester, EarlierWork.reject);
      await fixture.enter(tester, EarlierWork.candidates);
      fixture.replaceAuthority();
      await fixture.frames(tester);
      await fixture.open(tester, 2);
      for (final index in order) {
        fixture.expectWaiting(tester);
        expect(fixture.reads, [1]);
        fixture.settle(work[index]);
        await fixture.frames(tester);
      }
      expect(fixture.reads, [1, 2]);
      fixture.expectShown(2);
    }, disposeOwners: () => fixture.dispose());
  }

  for (final retirement in ['Back', 'authority loss', 'replacement']) {
    testOwnerUI('an Editor retired by $retirement while waiting never loads', (
      tester,
    ) async {
      await leavePending(tester, EarlierWork.load);
      await fixture.open(tester, 2);
      fixture.expectWaiting(tester);
      switch (retirement) {
        case 'Back':
          await fixture.leave(tester);
        case 'authority loss':
          fixture.harness.auth
            ..setUser(null)
            ..emit(AuthChangeEvent.signedOut);
          await fixture.frames(tester);
          expect(find.byType(AdminDashboardScreen), findsNothing);
        case 'replacement':
          fixture.replaceAuthority();
          await fixture.frames(tester);
      }
      expect(fixture.editorOpen, isFalse);
      final successor = retirement != 'authority loss';
      if (successor) {
        await fixture.open(tester, 3);
        fixture.expectWaiting(tester);
      }
      expect(fixture.reads, [1]);

      fixture.settle(EarlierWork.load, WorkOutcome.raw);
      await fixture.frames(tester);
      expect(fixture.reads, successor ? [1, 3] : [1]);
      fixture.expectReported(WorkOutcome.raw);
      if (successor) {
        fixture.expectShown(3);
        expect(fixture.owner.loadSnapshot.hasFailure, isFalse);
        expect(find.byType(SnackBar), findsNothing);
      } else {
        expect(fixture.owner.activation, isNull);
      }
    }, disposeOwners: () => fixture.dispose());
  }

  testOwnerUI('an admitted request retired before entry never enters', (
    tester,
  ) async {
    await fixture.start(tester);
    var retired = 0;
    void retireAtAdmission() {
      if (retired == 0 && fixture.owner.loading) {
        retired++;
        fixture.replaceAuthority();
      }
    }

    fixture.owner.addListener(retireAtAdmission);
    await tester.tap(find.text('Target 2'));
    await fixture.frames(tester);
    fixture.owner.removeListener(retireAtAdmission);
    expect(retired, 1, reason: 'the request was admitted');
    expect(fixture.editorOpen, isFalse);
    expect(fixture.reads, isEmpty);
    await fixture.open(tester, 3);
    expect(fixture.reads, [3]);
    fixture.expectShown(3);
  }, disposeOwners: () => fixture.dispose());

  for (final outcome in WorkOutcome.values) {
    testOwnerUI('an entered request retired later settles privately '
        '(${outcome.name})', (tester) async {
      await fixture.start(tester);
      final read = Completer<Result<AdminSubmission>>();
      fixture.harness.repository.onGetById = (_) => read.future;
      await fixture.open(tester, 2);
      expect(fixture.reads, [2]);
      fixture
        ..replaceAuthority()
        ..harness.repository.onGetById = null;
      await fixture.frames(tester);
      await fixture.open(tester, 3);
      fixture.expectWaiting(tester);

      AdminEditorReopenFixture.complete(
        read,
        outcome,
        fixture.detail(2, name: 'Obsolete 2'),
      );
      await fixture.frames(tester);
      expect(fixture.reads, [2, 3]);
      fixture
        ..expectShown(3)
        ..expectReported(outcome);
      expect(fixture.owner.loadSnapshot.hasFailure, isFalse);
    }, disposeOwners: () => fixture.dispose());
  }

  testOwnerUI('a popped waiting page still in transition requests nothing', (
    tester,
  ) async {
    await leavePending(tester, EarlierWork.load);
    await fixture.open(tester, 2);
    final outgoing = tester.element(find.byType(AdminSubmissionEditorRoute));
    fixture.harness.workspaceNavigator(tester).pop();
    fixture.harness.pushEditor(tester, target: 3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(outgoing.mounted, isTrue);
    expect(find.byType(AdminSubmissionEditorScreen), findsNothing);
    expect(fixture.owner.activation?.owner.submissionId, 3);
    fixture.settle(EarlierWork.load);
    await pumpCommandTurns(tester);
    expect(outgoing.mounted, isTrue);
    expect(fixture.reads, [1, 3]);
    await fixture.frames(tester);
    expect(fixture.reads, [1, 3]);
    fixture.expectShown(3);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a loaded page never shows the waiting text while it leaves', (
    tester,
  ) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    fixture.harness.back(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(fixture.editorOpen, isTrue);
    expect(fixture.owner.activation, isNull);
    expect(AdminEditorReopenFixture.waitingText, findsNothing);
    await fixture.frames(tester);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('reentrant notifications admit one Load', (tester) async {
    await leavePending(tester, EarlierWork.candidates);
    var notifications = 0;
    var accepted = 0;
    void reenter() {
      notifications++;
      final owner = fixture.owner;
      if (owner.submissionId == 2 && !owner.hasLoadedDetail) {
        // The first call may win the reservation; the route must respect it.
        if (owner.requestLoad(activation: owner.activation)) accepted++;
      }
    }

    fixture.owner.addListener(reenter);
    await fixture.open(tester, 2);
    fixture.settle(EarlierWork.candidates);
    await fixture.frames(tester);
    fixture.owner.removeListener(reenter);
    expect(notifications, greaterThan(2));
    expect(accepted, lessThanOrEqualTo(1));
    expect(fixture.reads, [1, 2]);
    fixture.expectShown(2);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('work that never settles keeps a usable waiting page', (
    tester,
  ) async {
    await leavePending(tester, EarlierWork.preview);
    await fixture.open(tester, 2);
    final semantics = tester.getSemantics(find.byType(BackButton));
    expect(semantics.tooltip, isNotEmpty);
    for (var i = 0; i < 3; i++) {
      // Any owner notification may be mistaken for availability.
      final review = fixture.owner.beginExitDecision(fixture.owner.activation)!;
      fixture.owner.endExitDecision(review);
      await tester.pump(const Duration(minutes: 1));
      fixture.expectWaiting(tester);
    }
    expect(fixture.reads, [1]);
    await tester.tap(find.byType(BackButton));
    await fixture.frames(tester);
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(fixture.editorOpen, isFalse);
    expect(fixture.reads, [1]);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a failed first request after waiting needs an explicit Retry', (
    tester,
  ) async {
    await leavePending(tester, EarlierWork.candidates);
    fixture.harness.repository.getByIdResults[2] = Result.error(
      TestException('offline'),
    );
    await fixture.open(tester, 2);
    fixture.settle(EarlierWork.candidates);
    await fixture.frames(tester);
    expect(fixture.reads, [1, 2]);
    await fixture.frames(tester);
    expect(fixture.reads, [1, 2]);
    expect(fixture.route(tester).popGestureEnabled, isTrue);
    await tester.pump(const Duration(seconds: 10));
    await showAdminEditorActions(tester);
    expect(find.byKey(const ValueKey('admin_recovery_return')), findsOneWidget);
    fixture.harness.repository.getByIdResults[2] = Result.success(
      fixture.detail(2),
    );
    final retry = find.byKey(const ValueKey('admin_recovery_reload'));
    await revealAdminEditorWidget(tester, retry);
    await tester.tap(retry);
    await fixture.frames(tester);
    expect(fixture.reads, [1, 2, 2]);
    fixture.expectShown(2);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a dirty new submission keeps its decision over earlier work', (
    tester,
  ) async {
    await leavePending(tester, EarlierWork.candidates);
    fixture.harness.pushEditor(tester);
    await fixture.frames(tester);
    expect(AdminEditorReopenFixture.waitingText, findsNothing);
    fixture.owner.setName('Unsaved', activation: fixture.owner.activation);
    await tester.pump();
    fixture.harness.back(tester);
    await fixture.frames(tester);
    expect(find.byType(UnsavedChangesDialog), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await fixture.frames(tester);
    expect(fixture.editorOpen, isTrue);
    expect(fixture.owner.name, 'Unsaved');

    fixture.harness.back(tester);
    await fixture.frames(tester);
    // Settlement under the open decision neither answers nor dismisses it.
    fixture.settle(EarlierWork.candidates);
    await fixture.frames(tester);
    await tester.tap(find.text('Esci senza salvare'));
    await fixture.frames(tester);
    expect(fixture.editorOpen, isFalse);
    expect(fixture.reads, [1]);
  }, disposeOwners: () => fixture.dispose());

  for (final settleFirst in [true, false]) {
    testOwnerUI('Create adoption starts no automatic Load '
        '(earlier work settled first: $settleFirst)', (tester) async {
      await leavePending(tester, EarlierWork.candidates);
      fixture.harness.repository.createResult = Result.success(
        fixture.detail(7, name: 'Created'),
      );
      fixture.harness.pushEditor(tester);
      await fixture.frames(tester);
      final editor = tester.state(find.byType(AdminSubmissionEditorRoute));
      final session = fixture.owner.activation!.owner.sessionId;
      if (settleFirst) {
        fixture.settle(EarlierWork.candidates);
        await fixture.frames(tester);
      }
      fixture.owner
        ..setName('Created', activation: fixture.owner.activation)
        ..setCity('Campobasso', activation: fixture.owner.activation);
      expect(
        fixture.owner.requestSave(activation: fixture.owner.activation),
        isTrue,
      );
      await fixture.frames(tester);
      if (!settleFirst) {
        fixture.settle(EarlierWork.candidates);
        await fixture.frames(tester);
      }
      expect(fixture.harness.repository.createInputs, hasLength(1));
      expect(fixture.owner.activation!.owner.submissionId, 7);
      expect(fixture.owner.activation!.owner.sessionId, session);
      expect(
        tester.state(find.byType(AdminSubmissionEditorRoute)),
        same(editor),
      );
      expect(AdminEditorReopenFixture.waitingText, findsNothing);
      expect(fixture.reads, [1]);
    }, disposeOwners: () => fixture.dispose());
  }

  /// Runs with an error zone that receives assertions left uncaught.
  Future<List<Object>> startGuarded(
    WidgetTester tester,
    void Function(Zone zone) capture,
  ) async {
    final uncaught = <Object>[];
    late Zone zone;
    runZonedGuarded(() {
      zone = Zone.current;
    }, (error, _) => uncaught.add(error));
    capture(zone);
    await fixture.start(tester, zone: zone);
    return uncaught;
  }

  for (final first in [true, false]) {
    testOwnerUI('an assertion in current work stops the owner visibly '
        '(first read: $first)', (tester) async {
      late Zone zone;
      final uncaught = await startGuarded(tester, (value) => zone = value);
      final read = zone.run(Completer<Result<AdminSubmission>>.new);
      final original = AssertionError('original');
      if (first) {
        fixture.harness.repository.onGetById = (_) => read.future;
        await zone.run(() => fixture.open(tester, 1));
      } else {
        await zone.run(() => fixture.open(tester, 1));
        fixture.harness.repository.onGetById = (_) => read.future;
        zone.run(
          () => expect(
            fixture.owner.requestLoad(activation: fixture.owner.activation),
            isTrue,
          ),
        );
        await fixture.frames(tester);
      }
      expect(uncaught, isEmpty);
      read.completeError(original);
      await fixture.frames(tester);
      expect(uncaught, [same(original)]);
      expect(fixture.logger.calls, isEmpty);
      fixture.harness.repository.onGetById = null;
      final reads = List.of(fixture.reads);
      expect(
        AdminEditorReopenFixture.stoppedText,
        first ? findsOneWidget : findsNothing,
      );
      await fixture.leave(tester);

      await fixture.open(tester, 2);
      expect(AdminEditorReopenFixture.stoppedText, findsOneWidget);
      expect(AdminEditorReopenFixture.waitingText, findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('Riprova'), findsNothing);
      expect(fixture.reads, reads);
      await tester.tap(find.byType(BackButton));
      await fixture.frames(tester);
      expect(fixture.editorOpen, isFalse);
    }, disposeOwners: () => fixture.dispose());
  }

  testOwnerUI('an assertion in retired work does not stop the successor', (
    tester,
  ) async {
    late Zone zone;
    final uncaught = await startGuarded(tester, (value) => zone = value);
    final read = zone.run(Completer<Result<AdminSubmission>>.new);
    fixture.harness.repository.onGetById = (_) => read.future;
    await zone.run(() => fixture.open(tester, 1));
    fixture
      ..harness.repository.onGetById = null
      ..replaceAuthority();
    await fixture.frames(tester);
    await fixture.open(tester, 2);
    fixture.expectWaiting(tester);
    final original = AssertionError('original');
    read.completeError(original);
    await fixture.frames(tester);
    expect(uncaught, [same(original)]);
    expect(fixture.logger.calls, isEmpty);
    expect(fixture.reads, [1, 2]);
    fixture.expectShown(2);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a lost rejection then 409 tells the operator to reopen', (
    tester,
  ) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    final repository = fixture.harness.repository
      ..rejectResult = Result.error(TestException('connection lost'));
    expect(
      fixture.owner.requestReject(activation: fixture.owner.activation),
      isTrue,
    );
    await fixture.frames(tester);
    await tester.pump(const Duration(seconds: 10));
    repository.rejectResult = const Result.error(
      AdminContentSubmissionApiException(
        statusCode: 409,
        code: 'INVALID_STATUS_TRANSITION',
        message: 'Already moderated.',
      ),
    );
    expect(
      fixture.owner.requestReject(activation: fixture.owner.activation),
      isTrue,
    );
    await fixture.frames(tester);
    expect(repository.rejectIds, [1, 1]);
    expect(
      find.text(
        'Il contributo non è più in attesa. Torna alla lista e riaprilo.',
      ),
      findsWidgets,
    );
    expect(find.textContaining('Ricarica'), findsNothing);

    repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Detail 1',
        description: null,
        status: AdminSubmissionStatus.rejected,
        modifiedAtToken: '2026-08-21T00:00:00.123456Z',
      ),
    );
    await tester.pump(const Duration(seconds: 10));
    await fixture.leave(tester);
    await fixture.open(tester, 1);
    expect(fixture.reads, [1, 1]);
    expect(fixture.owner.status, AdminSubmissionStatus.rejected);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a restart loses unsaved Admin work and offers no recovery', (
    tester,
  ) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    fixture.owner.setName('Unsaved', activation: fixture.owner.activation);
    await tester.pump();
    final restoration = await tester.getRestorationData();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    fixture.dispose();

    fixture = AdminEditorReopenFixture();
    await fixture.start(tester);
    await tester.restoreFrom(restoration);
    await tester.pumpAndSettle();
    expect(fixture.editorOpen, isFalse);
    expect(fixture.reads, isEmpty);
    expect(
      find.textContaining(RegExp('bozza|recuper|ripristin')),
      findsNothing,
    );
    fixture.harness.router.go('/admin');
    await tester.pumpAndSettle();
    await fixture.open(tester, 1);
    fixture.expectShown(1);
    expect(fixture.harness.repository.updateInputs, isEmpty);
  }, disposeOwners: () => fixture.dispose());
}
