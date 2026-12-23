import 'package:command_it/command_it.dart' as commands;
import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_logger.dart';

/// Last execution id and result kept for each Editor operation.
void main() {
  late AdminEditorCommandHarness harness;
  late AdminSubmissionEditorViewModel owner;

  setUp(() {
    addTearDown(installCommandTestReporting(MockLogger()));
    harness = AdminEditorCommandHarness();
    owner = harness.owner;
    addTearDown(owner.dispose);
  });

  List<int?> ids() => [...harness.executionIds, owner.reconcileExecutionId];
  List<commands.CommandResult<void, Result<dynamic>?>> results() => [
    ...harness.snapshots,
    owner.reconcileSnapshot,
  ];

  void expectNothingShown() {
    expect(ids(), everyElement(isNull));
    expect(results().map((result) => result.idle), everyElement(isTrue));
  }

  /// Leaves a comparison between a local name and a different remote one.
  Future<AdminEditorRecoveryObservation> compare() async {
    owner.setName('Mine', activation: harness.activation);
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Other'),
    );
    await settleEditorRequest(
      admitted: owner.requestLoad(activation: harness.activation),
    );
    expect(owner.loadSnapshot.hasFailure, isTrue);
    return owner.recoveryObservation!;
  }

  test('a later opening shows no earlier id or result of any operation, '
      'and no id is reused', () async {
    harness.pickerGate.complete(null);
    var highest = 0;
    for (var lane = 0; lane <= harness.requests.length; lane++) {
      harness.repository.getByIdResults[1] = Result.success(harness.submission);
      await harness.initialize();
      final reconcile = lane == harness.requests.length;
      final observation = reconcile ? await compare() : null;
      final admitted = reconcile
          ? owner.requestReconcile(
              observation!,
              acceptRemote: true,
              activation: harness.activation,
            )
          : harness.requests[lane]();
      expect(admitted, isTrue, reason: 'operation $lane');
      await settleEditorRequest(admitted: admitted);
      expect(results()[lane].isRunning, isFalse, reason: 'operation $lane');
      expect(results()[lane].idle, isFalse, reason: 'operation $lane');
      expect(ids()[lane], greaterThan(highest), reason: 'operation $lane');
      highest = ids().nonNulls.fold(highest, (a, b) => a > b ? a : b);

      owner.revoke();
      expectNothingShown();
      await harness.open();
      expectNothingShown();
    }
    expect(harness.requests.first(), isTrue);
    expect(owner.loadExecutionId, greaterThan(highest));
    await settleEditorRequest(admitted: true);
  });

  for (
    var lane = 0;
    lane < AdminEditorCommandHarness.laneNames.length;
    lane++
  ) {
    final name = AdminEditorCommandHarness.laneNames[lane];
    // Revocation abandons the native picker, so its request settles at once.
    if (name == 'Aa') continue;
    test('a reset keeps the reservation of a pending $name '
        'and never shows its result', () async {
      await harness.initialize();
      harness.hold();
      await settleEditorRequest(admitted: harness.requests[lane]());
      expect(harness.calls[lane], 1);
      final pendingId = ids()[lane]!;

      owner.revoke();
      await harness.open();
      expectNothingShown();
      expect(harness.requests[lane](), isFalse);
      expect(harness.requests.first(), isFalse);
      expectNothingShown();

      harness.releaseLane(lane);
      await settleEditorRequest(admitted: true);
      expectNothingShown();
      expect(harness.requests.first(), isTrue);
      expect(owner.loadExecutionId, greaterThan(pendingId));
      harness.release();
      await settleEditorRequest(admitted: true);
    });
  }

  test('an edit clears the Preview result and keeps its id', () async {
    await harness.initialize();
    final id = owner.previewExecutionId;
    expect(id, isNotNull);
    expect(owner.previewSnapshot.completed, isTrue);
    owner.setName('Mine', activation: harness.activation);
    expect(owner.previewSnapshot.idle, isTrue);
    expect(owner.previewExecutionId, id);
  });

  test('a reconciliation runs, publishes once and clears the Load result '
      'without its id', () async {
    await harness.initialize();
    final observation = await compare();
    final loadId = owner.loadExecutionId;
    final seen = <commands.CommandResult<void, Result<void>?>>[];
    int? firstId;
    owner.addListener(() {
      firstId ??= owner.reconcileExecutionId;
      if (seen.isEmpty || !identical(seen.last, owner.reconcileSnapshot)) {
        seen.add(owner.reconcileSnapshot);
      }
    });
    await settleEditorRequest(
      admitted: owner.requestReconcile(
        observation,
        acceptRemote: false,
        activation: harness.activation,
      ),
    );
    expect(seen, hasLength(2));
    expect(seen.first.isRunning, isTrue);
    expect(seen.last.completed, isTrue);
    expect(firstId, owner.reconcileExecutionId);
    expect(firstId, greaterThan(loadId!));
    expect(owner.loadSnapshot.idle, isTrue);
    expect(owner.loadExecutionId, loadId);
  });

  test(
    'a reconciliation whose presentation retires publishes nothing',
    () async {
      await harness.initialize();
      final observation = await compare();
      var live = true;
      final admitted = owner.requestReconcile(
        observation,
        acceptRemote: true,
        activation: harness.activation,
        ownerValid: () => live,
      );
      expect(admitted, isTrue);
      expect(owner.reconcileSnapshot.isRunning, isTrue);
      live = false;
      await settleEditorRequest(admitted: admitted);
      expect(owner.reconcileSnapshot.data, isNull);
      expect(owner.reconcileSnapshot.error, isNull);
      expect(owner.name, 'Mine');
      expect(owner.operationRunning, isFalse);
    },
  );

  test('without an installed editor nothing is admitted', () async {
    await harness.initialize();
    expect(owner.canRequestSave, isTrue);
    final before = harness.calls;
    owner.revoke();
    for (final request in harness.requests) {
      expect(request(), isFalse);
    }
    await settleEditorRequest(admitted: true);
    expect(harness.calls, before);
    expectNothingShown();
    expect(owner.isDirty, isFalse);
    expect(owner.name, isNull);
  });

  test(
    'photos need the loaded detail only on an existing submission',
    () async {
      harness.pickerGate.complete(null);
      await harness.open();
      await settleEditorRequest(
        admitted: owner.requestAddAsset(activation: harness.activation),
      );
      expect(owner.addAssetSnapshot.domainError, isNotNull);
      expect(harness.picker.pickImageSources, isEmpty);

      owner.revoke();
      expect(
        owner.activate(accountId: AdminEditorSessionHarness.accountA),
        isA<Success<void>>(),
      );
      await settleEditorRequest(
        admitted: owner.requestAddAsset(activation: owner.activation),
      );
      expect(owner.addAssetSnapshot.completed, isTrue);
    },
  );
}
