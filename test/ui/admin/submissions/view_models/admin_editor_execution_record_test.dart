import 'package:command_it/command_it.dart' as commands;
import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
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

  List<int?> ids() => [
    ...harness.executionIds,
    owner.operations.reconcile.executionId,
  ];
  List<commands.CommandResult<void, Result<dynamic>?>> results() => [
    ...harness.snapshots,
    owner.operations.reconcile.snapshot,
  ];

  void expectNothingShown() {
    expect(ids(), everyElement(isNull));
    expect(results().map((result) => result.idle), everyElement(isTrue));
  }

  test('a later opening shows no earlier id or result of any operation, '
      'and no id is reused', () async {
    harness.pickerGate.complete(null);
    var highest = 0;
    for (var lane = 0; lane <= harness.requests.length; lane++) {
      harness.repository.getByIdResults[1] = Result.success(harness.submission);
      await harness.initialize();
      final reconcile = lane == harness.requests.length;
      final observation = reconcile ? await harness.compare() : null;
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
    expect(owner.operations.load.executionId, greaterThan(highest));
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
      expect(owner.operations.load.executionId, greaterThan(pendingId));
      harness.release();
      await settleEditorRequest(admitted: true);
    });
  }

  test('a reconciliation runs, publishes once and ends the block '
      'without a new Load', () async {
    await harness.initialize();
    final observation = await harness.compare();
    final loadId = owner.operations.load.executionId;
    expect(owner.block?.comparison, same(observation));
    final seen = <commands.CommandResult<void, Result<void>?>>[];
    int? firstId;
    owner.addListener(() {
      firstId ??= owner.operations.reconcile.executionId;
      if (seen.isEmpty ||
          !identical(seen.last, owner.operations.reconcile.snapshot)) {
        seen.add(owner.operations.reconcile.snapshot);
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
    expect(firstId, owner.operations.reconcile.executionId);
    expect(firstId, greaterThan(loadId!));
    expect(owner.block, isNull);
    expect(owner.operations.load.executionId, loadId);
  });

  test(
    'a reconciliation whose presentation retires publishes nothing',
    () async {
      await harness.initialize();
      final observation = await harness.compare();
      var live = true;
      final admitted = owner.requestReconcile(
        observation,
        acceptRemote: true,
        activation: harness.activation,
        ownerValid: () => live,
      );
      expect(admitted, isTrue);
      expect(owner.operations.reconcile.snapshot.isRunning, isTrue);
      live = false;
      await settleEditorRequest(admitted: admitted);
      expect(owner.operations.reconcile.snapshot.data, isNull);
      expect(owner.operations.reconcile.snapshot.error, isNull);
      expect(owner.fields.name, 'Mine');
      expect(owner.operations.mutationRunning, isFalse);
    },
  );

  test('without an installed editor nothing is admitted', () async {
    await harness.initialize();
    expect(owner.save.canRequest, isTrue);
    final before = harness.calls;
    owner.revoke();
    for (final request in harness.requests) {
      expect(request(), isFalse);
    }
    await settleEditorRequest(admitted: true);
    expect(harness.calls, before);
    expectNothingShown();
    expect(owner.isDirty, isFalse);
    expect(owner.fields.name, isNull);
  });

  test(
    'photos need the loaded detail only on an existing submission',
    () async {
      harness.pickerGate.complete(null);
      await harness.open();
      await settleEditorRequest(
        admitted: owner.photos.requestAdd(activation: harness.activation),
      );
      expect(owner.operations.addAsset.snapshot.domainError, isNotNull);
      expect(harness.picker.pickImageSources, isEmpty);

      owner.revoke();
      expect(
        owner.activate(accountId: AdminEditorSessionHarness.accountA),
        isA<Success<void>>(),
      );
      await settleEditorRequest(
        admitted: owner.photos.requestAdd(activation: owner.activation),
      );
      expect(owner.operations.addAsset.snapshot.completed, isTrue);
    },
  );
}
