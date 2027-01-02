import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/fake_repositories.dart';

/// Requests every operation and proves that none was admitted. Only an open
/// comparison, given as [observation], has something to reconcile.
void expectExclusive(
  AdminEditorCommandHarness harness, [
  AdminRemoteComparison? observation,
]) {
  final owner = harness.owner;
  final ids = [...harness.executionIds, owner.operations.reconcile.executionId];
  final snapshots = [...harness.snapshots, owner.operations.reconcile.snapshot];
  final calls = harness.calls;
  final name = owner.fields.name;
  var notifications = 0;
  void count() => notifications++;
  owner.addListener(count);
  for (final request in [
    ...harness.requests,
    if (observation != null)
      () => owner.requestReconcile(
        observation,
        acceptRemote: true,
        activation: harness.activation,
      ),
  ]) {
    expect(request(), isFalse);
  }
  owner.removeListener(count);
  expect([
    ...harness.executionIds,
    owner.operations.reconcile.executionId,
  ], ids);
  final after = [...harness.snapshots, owner.operations.reconcile.snapshot];
  for (var lane = 0; lane < after.length; lane++) {
    expect(after[lane], same(snapshots[lane]));
  }
  expect(harness.calls, calls);
  expect(owner.fields.name, name);
  expect(notifications, 0);
}

void main() {
  // Every operation is exclusive with itself and with all the others, so one
  // pending row refuses each request without a trace.
  for (final phase in ['before entry', 'repository pending']) {
    for (var row = 0; row < AdminEditorCommandHarness.laneNames.length; row++) {
      final name = AdminEditorCommandHarness.laneNames[row];
      test('A1/A2 $name excludes every operation $phase', () async {
        final harness = AdminEditorCommandHarness();
        final owner = harness.owner;
        try {
          await harness.initialize();
          harness.hold();
          expect(harness.requests[row](), isTrue);
          expect(harness.snapshots[row].isRunning, isTrue);
          final pending = phase == 'repository pending';
          if (pending) await pumpEventQueue(times: 4);
          expect(harness.calls[row], pending ? 1 : 0);
          expectExclusive(harness);

          await pumpEventQueue(times: 4);
          expect(harness.calls[row], 1);
          harness.releaseLane(row);
          await pumpEventQueue(times: 4);
          expect(harness.snapshots[row].isRunning, isFalse);
          expect(owner.operations.canAdmit, isTrue);
        } finally {
          owner.dispose();
          harness.release();
          await pumpEventQueue(times: 4);
        }
      });
    }
  }

  test('A1/A2 every operation but Save excludes Rc', () async {
    // A comparison refuses Save itself, so a pending Save never meets one.
    for (final name in ['Ld', 'Rj', 'Pr', 'Aa', 'Da']) {
      final row = AdminEditorCommandHarness.laneNames.indexOf(name);
      final harness = AdminEditorCommandHarness();
      final owner = harness.owner;
      try {
        await harness.initialize();
        final observation = await harness.compare();
        harness.hold();
        expect(owner.canReconcile(observation, acceptRemote: true), isTrue);
        expect(harness.requests[1](), isFalse, reason: 'Sv');
        expect(harness.requests[row](), isTrue, reason: name);
        expect(harness.snapshots[row].isRunning, isTrue, reason: name);
        expectExclusive(harness, observation);
      } finally {
        owner.dispose();
        harness.release();
        await pumpEventQueue(times: 4);
      }
    }
  });

  test('A1/A2 Rc excludes every operation until it ends', () async {
    final harness = AdminEditorCommandHarness();
    final owner = harness.owner;
    try {
      await harness.initialize();
      final observation = await harness.compare();
      harness.hold();
      expect(
        owner.requestReconcile(
          observation,
          acceptRemote: true,
          activation: harness.activation,
        ),
        isTrue,
      );
      expect(owner.operations.reconcile.snapshot.isRunning, isTrue);
      expectExclusive(harness, observation);
      await pumpEventQueue(times: 4);
      expect(owner.operations.reconcile.snapshot.completed, isTrue);
      expect(owner.operations.canAdmit, isTrue);
    } finally {
      owner.dispose();
      harness.release();
      await pumpEventQueue(times: 4);
    }
  });

  test('a Save held at its Update keeps the whole Sv admission row', () async {
    final harness = AdminEditorCommandHarness();
    final owner = harness.owner;
    try {
      await harness.initialize();
      harness.hold();
      owner.fields.setName('Changed', activation: harness.activation);
      expect(owner.save.request(activation: harness.activation), isTrue);
      final saveId = owner.operations.save.executionId;
      await pumpEventQueue(times: 4);

      expect(harness.repository.updateIds, [1]);
      expect(harness.repository.updateInputs.single.name, 'Changed');
      expect(harness.repository.updateExpectedModifiedAt, [sampleAdminVersion]);
      expect(harness.saveRefreshes, 0);

      final ids = harness.executionIds;
      final snapshots = harness.snapshots;
      final calls = harness.calls;
      var notifications = 0;
      void count() => notifications++;
      owner.addListener(count);
      for (var lane = 0; lane < harness.requests.length; lane++) {
        final name = AdminEditorCommandHarness.laneNames[lane];
        expect(harness.requests[lane](), isFalse, reason: name);
        await pumpEventQueue(times: 4);
        expect(harness.executionIds, ids, reason: name);
        for (var other = 0; other < snapshots.length; other++) {
          expect(harness.snapshots[other], same(snapshots[other]));
        }
        expect(harness.calls, calls, reason: name);
        expect(notifications, 0, reason: name);
      }
      owner.removeListener(count);
      final runs = <bool>[];
      owner.addListener(() {
        final running = owner.operations.save.snapshot.isRunning;
        if (runs.isEmpty || runs.last != running) runs.add(running);
      });
      harness.updateGate.complete(Result.success(harness.submission));
      await pumpEventQueue(times: 4);
      expect(harness.saveRefreshes, 1);
      expect(owner.operations.save.snapshot.isRunning, isTrue);
      harness.refreshGate.complete(harness.repository.getByIdResults[1]!);
      await pumpEventQueue(times: 4);
      expect(owner.operations.save.snapshot.completed, isTrue);
      expect(owner.operations.save.executionId, saveId);
      expect(runs.last, isFalse);
      expect(runs.where((running) => !running), hasLength(1));
      expect(harness.saveRefreshes, 1);
      expect(harness.repository.updateIds, [1]);
      expect(owner.isDirty, isFalse);

      expect(owner.save.request(activation: harness.activation), isTrue);
      expect(owner.operations.save.executionId, greaterThan(saveId!));
    } finally {
      owner.dispose();
      harness.release();
      await pumpEventQueue(times: 4);
    }
  });
}
