import 'dart:async';

import 'package:command_it/command_it.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submissions_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_dashboard_command_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/ordinary_view_model_lifecycle_support.dart';

void main() {
  late DisposalEventProbe probe;
  late List<Object> reports;
  late List<StackTrace> stacks;
  setUp(() {
    probe = DisposalEventProbe();
    addTearDown(probe.dispose);
    reports = [];
    stacks = [];
    final previous = Command.globalExceptionHandler;
    final reportAll = Command.reportAllExceptions;
    Command.reportAllExceptions = false;
    Command.globalExceptionHandler = (failure, stack) {
      reports.add(failure.error);
      stacks.add(stack);
    };
    addTearDown(() {
      Command.globalExceptionHandler = previous;
      Command.reportAllExceptions = reportAll;
    });
  });

  group('submissions', () {
    for (final inNotification in [false, true]) {
      testWidgets('S2 revoke before entry notification=$inNotification', (
        tester,
      ) async {
        final h = AdminDashboardCommandHarness(probe: probe);
        expect(h.resultNotifiers, hasLength(1));
        if (inNotification) h.owner.addListener(h.owner.dispose);
        h.request();
        h.owner.dispose();
        final state = h.state();
        final notifications = h.notifications;
        await pumpPhysicalCommandDisposal(tester);
        expect(h.calls, 0);
        expect(h.state(), state);
        expect(h.notifications, notifications);
        await h.original;
        expect(h.completions, 1);
        for (final notifier in h.resultNotifiers) {
          expect(probe.count(notifier), 1);
        }
        expect(reports, isEmpty);
      });
    }

    for (final domain in [false, true]) {
      testWidgets('S1/S3 late ${domain ? 'domain' : 'success'} settlement', (
        tester,
      ) async {
        final h = AdminDashboardCommandHarness(probe: probe)..request();
        await pumpCommandTurns(tester);
        expect(h.calls, 1);
        h.owner.dispose();
        final state = h.state();
        final notifications = h.notifications;
        await pumpPhysicalCommandDisposal(tester);
        expect(h.completions, 0);
        final active = h.resultNotifiers.single;
        expect(probe.count(active), 0);
        if (domain) {
          h.failDomain();
        } else {
          h.succeed();
        }
        await pumpPhysicalCommandDisposal(tester);
        await h.original;
        expect(h.completions, 1);
        expect(h.state(), state);
        expect(h.notifications, notifications);
        expect(h.calls, 1);
        expect(probe.count(active), 1);
        expect(reports, isEmpty);
        expect(tester.takeException(), isNull);
      });
    }

    for (final failure in ['StateError', 'TypeError', 'AssertionError']) {
      testWidgets('S4/S6/E1 late $failure preserves original reporting', (
        tester,
      ) async {
        late AdminDashboardCommandHarness h;
        final uncaught = <Object>[];
        final uncaughtStacks = <StackTrace>[];
        runZonedGuarded(
          () {
            h = AdminDashboardCommandHarness(probe: probe)..request();
          },
          (error, stack) {
            uncaught.add(error);
            uncaughtStacks.add(stack);
          },
        );
        await pumpCommandTurns(tester);
        h.owner.dispose();
        final state = h.state();
        final notifications = h.notifications;
        await pumpPhysicalCommandDisposal(tester);
        final error = switch (failure) {
          'StateError' => StateError('original dashboard runtime'),
          'TypeError' => TypeError(),
          _ => AssertionError('original dashboard assertion'),
        };
        final stack = StackTrace.fromString(
          '#0 originalDashboardRead (file:///dashboard_repository.dart:7:3)',
        );
        h.failRuntime(error, stack);
        await pumpPhysicalCommandDisposal(tester);
        await h.original;
        expect(h.completions, 1);
        if (failure == 'AssertionError') {
          expect(uncaught, [same(error)]);
          expect(
            uncaughtStacks.single.toString(),
            contains('dashboard_repository.dart'),
          );
          expect(reports, isEmpty);
        } else {
          expect(reports, [same(error)]);
          expect(
            stacks.single.toString(),
            contains('dashboard_repository.dart'),
          );
          expect(uncaught, isEmpty);
        }
        expect(h.state(), state);
        expect(h.notifications, notifications);
        for (final notifier in h.resultNotifiers) {
          expect(probe.count(notifier), 1);
        }
        expect(h.calls, 1);
        expect(tester.takeException(), isNull);
      });
    }

    for (final completeFirst in [false, true]) {
      testWidgets('S5 same-turn settlement completeFirst=$completeFirst', (
        tester,
      ) async {
        final h = AdminDashboardCommandHarness(probe: probe)..request();
        await pumpCommandTurns(tester);
        if (completeFirst) h.succeed();
        h.owner.dispose();
        if (!completeFirst) h.succeed();
        await pumpPhysicalCommandDisposal(tester);
        expect(h.completions, 1);
        await h.original;
        for (final notifier in h.resultNotifiers) {
          expect(probe.count(notifier), 1);
        }
      });
    }

    testWidgets('S5/E3 revoke in terminal result notification', (tester) async {
      final h = AdminDashboardCommandHarness(probe: probe)..request();
      await pumpCommandTurns(tester);
      var terminalObserved = false;
      h.resultNotifiers.single.addListener(() {
        final result = h.resultNotifiers.single.value as CommandResult;
        if (!result.isRunning) {
          terminalObserved = true;
          h.owner.dispose();
        }
      });
      h.succeed();
      await pumpPhysicalCommandDisposal(tester);
      expect(terminalObserved, isTrue);
      await h.original;
      expect(h.completions, 1);
      for (final notifier in h.resultNotifiers) {
        expect(probe.count(notifier), 1);
      }
      expect(h.calls, 1);
    });

    testWidgets('S7 physical nontermination remains pending after revoke', (
      tester,
    ) async {
      final h = AdminDashboardCommandHarness(probe: probe)..request();
      await pumpCommandTurns(tester);
      h.owner.dispose();
      await pumpPhysicalCommandDisposal(tester);
      expect(h.calls, 1);
      expect(h.completions, 0);
      expect(probe.count(h.resultNotifiers.single), 0);
      // Test cleanup resolves the physical work after proving noncompletion;
      // production supplies no fabricated timeout or cancellation.
      h.succeed();
      await pumpPhysicalCommandDisposal(tester);
    });

    testWidgets('E1 live runtime terminal remains unexpected', (tester) async {
      final h = AdminDashboardCommandHarness(probe: probe)..request();
      await pumpCommandTurns(tester);
      final error = StateError('live dashboard runtime');
      final stack = StackTrace.fromString(
        '#0 originalDashboardRead (file:///dashboard_repository.dart:9:3)',
      );
      h.failRuntime(error, stack);
      await pumpCommandTurns(tester);
      expect(h.snapshot.unexpectedError, same(error));
      expect(h.snapshot.domainError, isNull);
      expect(reports, [same(error)]);
      expect(stacks.single.toString(), contains('dashboard_repository.dart'));
      await h.original;
      expect(h.completions, 1);
      h.owner.dispose();
      await pumpPhysicalCommandDisposal(tester);
    });
  });

  testWidgets('D1/D2/D4 the read reserves before its deferred entry', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    expect(h.owner.loadSnapshot.idle, isTrue);
    h.request();
    expect(h.owner.loading, isTrue);
    expect(h.owner.canRefresh, isFalse);
    final snapshot = h.owner.loadSnapshot;
    await h.owner.refreshSubmissions();
    expect(h.owner.startRefresh(), isNull);
    expect(h.owner.loadSnapshot, same(snapshot));
    expect(h.calls, 0);
    await pumpCommandTurns(tester);
    expect(h.calls, 1);
    h.owner.setFilter(AdminSubmissionStatus.accepted);
    expect(h.calls, 1);
    h.succeed();
    await pumpCommandTurns(tester);
    await h.original;
    expect(h.owner.canRefresh, isTrue);
    expect(h.owner.items.single.id, 8);
    expect(h.owner.filteredItems, isEmpty);
    expect(h.calls, 1);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets('E3 reentrant next intent survives old finally', (tester) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final nextMain = Completer<Result<List<AdminSubmission>>>();
    Future<void>? second;
    var reentered = false;
    h.owner.addListener(() {
      if (!reentered && h.snapshot.completed && h.owner.canRefresh) {
        reentered = true;
        h.repository.pendingList = nextMain;
        second = h.owner.refreshSubmissions();
      }
    });
    h.request();
    await pumpCommandTurns(tester);
    h.succeed();
    await pumpCommandTurns(tester);
    expect(reentered, isTrue);
    expect(h.calls, 2);
    expect(h.owner.canRefresh, isFalse);
    expect(h.snapshot.isRunning, isTrue);
    await h.owner.refreshSubmissions();
    nextMain.complete(const Result.success([]));
    await pumpCommandTurns(tester);
    await h.original;
    await second;
    expect(h.calls, 2);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets('S5/E3 owner terminal notify revokes forwarding', (tester) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    var terminalNotifications = 0;
    h.owner.addListener(() {
      if (h.snapshot.completed) {
        terminalNotifications++;
        h.owner.dispose();
        expectSync(probe.count(h.owner), 0);
        expectSync(probe.count(h.resultNotifiers.single), 0);
      }
    });
    h.request();
    await pumpCommandTurns(tester);
    h.succeed();
    await pumpPhysicalCommandDisposal(tester);
    await h.original;
    expect(h.completions, 1);
    expect(terminalNotifications, 1);
    expect(h.calls, 1);
    for (final notifier in h.resultNotifiers) {
      expect(probe.count(notifier), 1);
    }
    expect(probe.count(h.owner), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D1 busy submissions read leaves no deferred editor demand', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe)..request();
    await pumpCommandTurns(tester);
    final changed = h.owner.refreshSubmissions();
    var completed = false;
    unawaited(changed.then((_) => completed = true));
    await pumpCommandTurns(tester);
    expect(completed, isTrue);
    expect(h.owner.loadSnapshot.isRunning, isTrue);
    h.succeed();
    await pumpCommandTurns(tester);
    await h.original;
    expect(h.repository.listCallCount, 1);
    expect(h.owner.items.single.id, 8);
    // Recovery is a separate ordinary read, never a repeat editor mutation.
    h.repository
      ..pendingList = null
      ..listResult = Result.success([sampleAdminSubmission(id: 99)]);
    final retry = h.owner.refreshSubmissions();
    await pumpCommandTurns(tester);
    await retry;
    expect(h.repository.listCallCount, 2);
    expect(h.owner.items.single.id, 99);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets('D5 overlapping editor requests do not extend accepted Future', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    var completed = 0;
    final first = h.owner.refreshSubmissions();
    final second = h.owner.refreshSubmissions();
    final third = h.owner.refreshSubmissions();
    for (final future in [first, second, third]) {
      unawaited(future.then((_) => completed++));
    }
    await pumpCommandTurns(tester);
    expect(h.calls, 1);
    expect(completed, 2);
    h.succeed();
    await pumpCommandTurns(tester);
    await Future.wait([first, second, third]);
    expect(completed, 3);
    expect(h.calls, 1);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  for (final failure in ['domain', 'runtime']) {
    testWidgets(
      'D2 $failure settles accepted refresh once without retry or rethrow',
      (tester) async {
        final h = AdminDashboardCommandHarness(probe: probe);
        final changed = h.owner.refreshSubmissions();
        var completed = 0;
        unawaited(changed.then((_) => completed++));
        await pumpCommandTurns(tester);
        final error = StateError('post-editor original failure');
        if (failure == 'domain') {
          h.failDomain();
        } else {
          h.failRuntime(
            error,
            StackTrace.fromString(
              '#0 originalEditorRead (file:///editor_repository.dart:7:3)',
            ),
          );
        }
        await pumpCommandTurns(tester);
        await pumpCommandTurns(tester);
        await changed;
        expect(completed, 1);
        expect(h.repository.listCallCount, 1);
        expect(h.owner.loadSnapshot.hasFailure, isTrue);
        expect(reports, failure == 'runtime' ? [same(error)] : isEmpty);
        if (failure == 'runtime') {
          expect(stacks.single.toString(), contains('editor_repository.dart'));
        }
        h.owner.dispose();
        await pumpPhysicalCommandDisposal(tester);
      },
    );
  }

  testWidgets('D4 disposal during accepted editor read', (tester) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    var completed = false;
    final changed = h.owner.refreshSubmissions();
    unawaited(changed.then((_) => completed = true));
    await pumpCommandTurns(tester);
    await pumpCommandTurns(tester);
    expect(h.calls, 1);
    expect(completed, isFalse);
    h.owner.dispose();
    final state = h.state();
    final notifications = h.notifications;
    await pumpPhysicalCommandDisposal(tester);
    expect(completed, isFalse);
    expect(probe.count(h.resultNotifiers.single), 0);
    h.succeed();
    await pumpPhysicalCommandDisposal(tester);
    await changed;
    expect(completed, isTrue);
    expect(probe.count(h.resultNotifiers.single), 1);
    expect(h.calls, 1);
    expect(h.state(), state);
    expect(h.notifications, notifications);
    expect(tester.takeException(), isNull);
  });

  testWidgets('D4 synchronous admission disposal starts no repository phase', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    h.owner.addListener(h.owner.dispose);
    final changed = h.owner.refreshSubmissions();
    await pumpPhysicalCommandDisposal(tester);
    await changed;
    expect(h.calls, 0);
    expect(h.owner.loadSnapshot.completed, isFalse);
    for (final notifier in h.resultNotifiers) {
      expect(probe.count(notifier), 1);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('D4 assertion abort settles accepted refresh once', (
    tester,
  ) async {
    late AdminDashboardCommandHarness h;
    late Future<void> changed;
    final uncaught = <Object>[];
    var completed = 0;
    runZonedGuarded(() {
      h = AdminDashboardCommandHarness(probe: probe);
      changed = h.owner.refreshSubmissions();
      unawaited(changed.then((_) => completed++));
    }, (error, _) => uncaught.add(error));
    await pumpCommandTurns(tester);
    final failure = AssertionError('post-editor assertion');
    h.failRuntime(failure, StackTrace.current);
    await pumpCommandTurns(tester);
    await changed;
    expect(completed, 1);
    expect(uncaught, [same(failure)]);
    expect(reports, isEmpty);
    expect(h.repository.listCallCount, 1);
    expect(h.owner.loadSnapshot.completed, isFalse);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets('R1 receipt captures its admitted success', (tester) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final refresh = h.owner.startRefresh();
    expect(refresh, isNotNull);
    await pumpCommandTurns(tester);
    expect(h.repository.listCallCount, 1);
    expect(h.owner.loading, isTrue);
    h.succeed();
    await pumpCommandTurns(tester);
    final result = await refresh!.settled;
    expect(result.outcome, AdminDashboardRefreshOutcome.success);
    expect(result.error, isNull);
    expect(h.repository.listCallCount, 1);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  for (final runtimeKind in ['StateError', 'TypeError']) {
    testWidgets(
      'R1 receipt preserves expected and handled $runtimeKind failures',
      (tester) async {
        final expected = AdminDashboardCommandHarness(probe: probe);
        final expectedRefresh = expected.owner.startRefresh()!;
        await pumpCommandTurns(tester);
        expected.failDomain();
        await pumpCommandTurns(tester);
        final expectedResult = await expectedRefresh.settled;
        expect(
          expectedResult.outcome,
          AdminDashboardRefreshOutcome.expectedFailure,
        );
        expect(expectedResult.error, isA<TestException>());
        expected.owner.dispose();
        await pumpPhysicalCommandDisposal(tester);

        final runtime = AdminDashboardCommandHarness(probe: probe);
        final runtimeRefresh = runtime.owner.startRefresh()!;
        await pumpCommandTurns(tester);
        final failure = runtimeKind == 'StateError'
            ? StateError('receipt original runtime failure')
            : TypeError();
        runtime.failRuntime(failure, StackTrace.current);
        await pumpCommandTurns(tester);
        final runtimeResult = await runtimeRefresh.settled;
        expect(
          runtimeResult.outcome,
          AdminDashboardRefreshOutcome.unexpectedFailure,
        );
        expect(runtimeResult.error, same(failure));
        expect(reports, [same(failure)]);
        runtime.owner.dispose();
        await pumpPhysicalCommandDisposal(tester);
      },
    );
  }

  testWidgets('R1 refused admission has no receipt or extra request', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final admitted = h.owner.startRefresh()!;
    await pumpCommandTurns(tester);
    expect(h.owner.startRefresh(), isNull);
    expect(h.repository.listCallCount, 1);
    h.succeed();
    await pumpCommandTurns(tester);
    expect(
      (await admitted.settled).outcome,
      AdminDashboardRefreshOutcome.success,
    );
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets('R1 disposal before deferred entry settles as revoked', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final refresh = h.owner.startRefresh()!;
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
    expect(
      (await refresh.settled).outcome,
      AdminDashboardRefreshOutcome.revoked,
    );
    expect(h.repository.listCallCount, 0);
    expect(reports, isEmpty);
  });

  testWidgets('R1 revoked receipt stays pending until physical work settles', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final refresh = h.owner.startRefresh()!;
    await pumpCommandTurns(tester);
    expect(h.repository.listCallCount, 1);

    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
    var settled = false;
    unawaited(refresh.settled.then((_) => settled = true));
    await pumpCommandTurns(tester);
    expect(settled, isFalse);

    h.succeed();
    await pumpPhysicalCommandDisposal(tester);
    expect(
      (await refresh.settled).outcome,
      AdminDashboardRefreshOutcome.revoked,
    );
  });

  testWidgets('R1 reentrant read cannot replace its earlier receipt outcome', (
    tester,
  ) async {
    final h = AdminDashboardCommandHarness(probe: probe);
    final firstGate = Completer<Result<List<AdminSubmission>>>();
    final secondGate = Completer<Result<List<AdminSubmission>>>();
    h.repository.pendingList = firstGate;
    final first = h.owner.startRefresh()!;
    AdminDashboardRefresh? second;
    var startingSecond = false;
    void startNextAfterSafeSettlement() {
      if (startingSecond || second != null || !h.owner.loadSnapshot.completed) {
        return;
      }
      if (h.owner.loading) return;
      startingSecond = true;
      h.repository.pendingList = secondGate;
      second = h.owner.startRefresh();
    }

    h.owner.addListener(startNextAfterSafeSettlement);
    await pumpCommandTurns(tester);
    firstGate.complete(Result.success([sampleAdminSubmission(id: 81)]));
    await pumpCommandTurns(tester);
    expect(second, isNotNull);
    await pumpCommandTurns(tester);
    expect(h.repository.listCallCount, 2);
    expect(h.owner.loading, isTrue);

    secondGate.complete(Result.error(TestException('second read failed')));
    await pumpCommandTurns(tester);
    expect((await first.settled).outcome, AdminDashboardRefreshOutcome.success);
    expect(
      (await second!.settled).outcome,
      AdminDashboardRefreshOutcome.expectedFailure,
    );
    expect(h.owner.loadSnapshot.domainError, isA<TestException>());

    h.owner.removeListener(startNextAfterSafeSettlement);
    h.owner.dispose();
    await pumpPhysicalCommandDisposal(tester);
  });

  testWidgets(
    'R1 assertion settlement reports abnormal without fabricating result',
    (tester) async {
      late AdminDashboardCommandHarness h;
      late AdminDashboardRefresh refresh;
      final uncaught = <Object>[];
      runZonedGuarded(() {
        h = AdminDashboardCommandHarness(probe: probe);
        refresh = h.owner.startRefresh()!;
      }, (error, _) => uncaught.add(error));
      await pumpCommandTurns(tester);
      final failure = AssertionError('receipt abnormal execution');
      h.failRuntime(failure, StackTrace.current);
      await pumpCommandTurns(tester);
      expect(
        (await refresh.settled).outcome,
        AdminDashboardRefreshOutcome.abnormal,
      );
      expect(uncaught, [same(failure)]);
      expect(h.owner.loadSnapshot.completed, isFalse);
      expect(reports, isEmpty);
      h.owner.dispose();
      await pumpPhysicalCommandDisposal(tester);
    },
  );

  for (final phase in ['running', 'terminal', 'safe']) {
    testWidgets('D5 reentrant editor request from $phase follows admission', (
      tester,
    ) async {
      final h = AdminDashboardCommandHarness(probe: probe);
      final fresh = Completer<Result<List<AdminSubmission>>>();
      Future<void>? changed;
      var registered = false;
      var completed = false;
      h.owner.addListener(() {
        final reached = switch (phase) {
          'running' => h.owner.loadSnapshot.isRunning,
          'terminal' => h.owner.loadSnapshot.completed && h.owner.loading,
          _ => h.owner.loadSnapshot.completed && h.owner.canRefresh,
        };
        if (!registered && reached) {
          registered = true;
          changed = h.owner.refreshSubmissions();
          unawaited(changed!.then((_) => completed = true));
        }
      });
      h.request();
      await pumpCommandTurns(tester);
      h.repository.pendingList = fresh;
      h.succeed();
      await pumpCommandTurns(tester);
      expect(registered, isTrue);
      if (phase == 'safe') {
        expect(h.repository.listCallCount, 2);
        expect(completed, isFalse);
        fresh.complete(Result.success([sampleAdminSubmission(id: 99)]));
        await pumpCommandTurns(tester);
      }
      await changed;
      await h.original;
      expect(completed, isTrue);
      expect(h.repository.listCallCount, phase == 'safe' ? 2 : 1);
      expect(h.owner.items.single.id, phase == 'safe' ? 99 : 8);
      h.owner.dispose();
      await pumpPhysicalCommandDisposal(tester);
    });
  }
}
