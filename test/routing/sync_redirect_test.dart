import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/dtos/city_dto.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/models/theme_type.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/core/ui/route_error_screen.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/settings/view_models/theme_view_model.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/ui/sync/widgets/sync_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../support/command_test_support.dart';
import '../support/fake_repositories.dart';
import '../support/fixtures.dart';
import '../support/mock_gotrue_client.dart';
import '../support/mock_logger.dart';
import '../support/sync_harness.dart';

void main() {
  group('buildAppRouter sync redirect', () {
    testOwnerUI('F2 runtime nonfatal feedback survives ordinary return once', (
      tester,
    ) async {
      final failure = StateError('sync commit runtime');
      final logger = MockLogger();
      addTearDown(installCommandTestReporting(logger));
      final harness = SyncHarness(onCommit: () => throw failure);
      final fixture = buildSyncRouterApp(harness);
      await tester.pumpWidget(fixture.app);
      await pumpSyncRedirects(tester);
      harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);
      expect(fixture.router.state.matchedLocation, RoutePaths.sync);
      harness.release();
      await pumpSyncRedirects(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(fixture.router.state.matchedLocation, RoutePaths.home);
      expect(
        find.text(
          "Si è verificato un errore durante l'aggiornamento dei contenuti",
        ),
        findsOneWidget,
      );
      expect(
        harness.viewModel.sync.results.value.unexpectedError,
        same(failure),
      );
      expect(logger.calls, hasLength(1));
      expect(logger.calls.single.error, same(failure));
    });

    testOwnerUI(
      'S3 fatal first sync retries on the same router owner and returns',
      (tester) async {
        var outcome = Result<List<CityDto>>.error(TestException('offline'));
        final harness = SyncHarness(
          autoSync: true,
          prepareCity: () async => outcome,
        );
        final fixture = buildSyncRouterApp(harness);
        await tester.pumpWidget(fixture.app);
        await pumpSyncRedirects(tester);
        harness.release();
        await pumpSyncRedirects(tester);
        expect(fixture.router.state.matchedLocation, RoutePaths.sync);
        expect(find.text('Riprova'), findsOneWidget);
        outcome = const Result.success([]);
        await tester.tap(find.text('Riprova'));
        expect(harness.viewModel.sync.isRunningSync.value, isTrue);
        expect(harness.viewModel.fatalError, isFalse);
        await pumpSyncRedirects(tester);
        await tester.pumpAndSettle();
        expect(fixture.router.state.matchedLocation, RoutePaths.home);
        expect(harness.prepareCalls, 2);
      },
    );

    testOwnerUI('cold start enters Sync after a settled fatal failure', (
      tester,
    ) async {
      final harness = SyncHarness(
        autoSync: true,
        gated: false,
        cityResult: Result.error(TestException('offline at startup')),
      );
      await tester.pumpAndSettle();
      expect(harness.viewModel.sync.isRunningSync.value, isFalse);
      expect(harness.viewModel.sync.results.value.hasFailure, isTrue);
      expect(harness.viewModel.fatalError, isTrue);

      final fixture = buildSyncRouterApp(harness);
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();

      final uri = fixture.router.state.uri;
      expect(uri.path, RoutePaths.sync);
      expect(uri.queryParameters['from'], RoutePaths.home);
      expect(find.text('Riprova'), findsOneWidget);
      expect(find.byType(ExploreScreen), findsNothing);
    });

    testOwnerUI('unknown route renders the route error screen', (tester) async {
      final harness = SyncHarness();
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      router.router.go('/home/does-not-exist');
      await tester.pumpAndSettle();

      expect(find.byType(RouteErrorScreen), findsOneWidget);
      expect(
        router.router.routeInformationProvider.value.uri.path,
        '/home/does-not-exist',
      );
    });

    testOwnerUI('cold start without a due sync stays on /home', (tester) async {
      final harness = SyncHarness();
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      expect(router.router.routeInformationProvider.value.uri.path, '/home');
      expect(find.byType(SyncScreen), findsNothing);
    });

    testOwnerUI('automatic sync from /home preserves /home and returns', (
      tester,
    ) async {
      final harness = SyncHarness(autoSync: true);
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      final uri = router.router.routeInformationProvider.value.uri;
      expect(uri.path, RoutePaths.sync);
      expect(uri.queryParameters['from'], RoutePaths.home);

      harness.release();
      await tester.pumpAndSettle();

      expect(
        router.router.routeInformationProvider.value.uri.path,
        RoutePaths.home,
      );
      expect(find.byType(SyncScreen), findsNothing);
    });

    testOwnerUI('manual sync from /home preserves /home and returns', (
      tester,
    ) async {
      final harness = SyncHarness();
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);
      expect(router.router.routeInformationProvider.value.uri.path, '/home');

      harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);

      final uri = router.router.routeInformationProvider.value.uri;
      expect(uri.path, RoutePaths.sync);
      expect(uri.queryParameters['from'], RoutePaths.home);

      harness.release();
      await tester.pumpAndSettle();

      expect(
        router.router.routeInformationProvider.value.uri.path,
        RoutePaths.home,
      );
    });

    testOwnerUI('sync from a detail URI preserves and restores it', (
      tester,
    ) async {
      final event = makeEvent();
      final eventRepository = FakeEventRepository(
        getByIdResults: <int, Result<Event>>{1: Result.success(event)},
      );
      final harness = SyncHarness();
      final router = buildSyncRouterApp(
        harness,
        eventRepository: eventRepository,
      );

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      router.router.goNamed(
        RouteNames.homePost,
        pathParameters: <String, String>{'id': '1'},
        queryParameters: <String, String>{'type': 'event'},
      );
      await pumpSyncRedirects(tester);

      var uri = router.router.routeInformationProvider.value.uri;
      expect(uri.path, '/home/posts/1');
      expect(uri.queryParameters['type'], 'event');

      harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);

      uri = router.router.routeInformationProvider.value.uri;
      expect(uri.path, RoutePaths.sync);
      expect(uri.queryParameters['from'], '/home/posts/1?type=event');

      harness.release();
      await tester.pumpAndSettle();

      uri = router.router.routeInformationProvider.value.uri;
      expect(uri.path, '/home/posts/1');
      expect(uri.queryParameters['type'], 'event');
    });

    testOwnerUI('non-fatal error returns to the preserved URI', (tester) async {
      final harness = SyncHarness(
        cityResult: Result.error(TestException('sync failed')),
      );
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);
      expect(router.router.routeInformationProvider.value.uri.path, '/sync');

      harness.release();
      await pumpSyncRedirects(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        router.router.routeInformationProvider.value.uri.path,
        RoutePaths.home,
      );
      expect(
        find.text(
          "Si è verificato un errore durante l'aggiornamento dei contenuti",
        ),
        findsOneWidget,
      );
    });

    testOwnerUI(
      'upgraded cursor-less cache bootstraps and offline failure returns home',
      (tester) async {
        final settings = FakeSettingsRepository(lastSyncedAt: DateTime.now());
        final harness = SyncHarness(
          settings: settings,
          cityResult: Result.error(TestException('offline bootstrap')),
        );
        final fixture = buildSyncRouterApp(harness);
        await tester.pumpWidget(fixture.app);
        await pumpSyncRedirects(tester);
        expect(fixture.router.state.matchedLocation, RoutePaths.sync);
        harness.release();
        await pumpSyncRedirects(tester);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        expect(harness.viewModel.fatalError, isFalse);
        expect(settings.contentSyncCursorAt, isNull);
        expect(fixture.router.state.matchedLocation, RoutePaths.home);
        expect(find.byType(ExploreScreen), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testOwnerUI('fatal first-sync error remains on /sync', (tester) async {
      final harness = SyncHarness(
        autoSync: true,
        cityResult: Result.error(TestException('sync failed')),
      );
      final router = buildSyncRouterApp(harness);

      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);
      expect(router.router.routeInformationProvider.value.uri.path, '/sync');

      harness.release();
      await tester.pumpAndSettle();

      expect(
        router.router.routeInformationProvider.value.uri.path,
        RoutePaths.sync,
      );
      expect(
        find.textContaining(
          'Molise Is necessita di una connessione ad internet',
        ),
        findsOneWidget,
      );
    });

    for (final from in _invalidFromValues) {
      testOwnerUI(
        'rejects invalid from value "$from" and falls back to /home',
        (tester) async {
          final harness = SyncHarness();
          final router = buildSyncRouterApp(harness);

          await tester.pumpWidget(router.app);
          await pumpSyncRedirects(tester);

          // Keep the command running while substituting the crafted value.
          harness.viewModel.sync.run(true);
          await pumpSyncRedirects(tester);

          router.router.go(
            '${RoutePaths.sync}?from=${Uri.encodeComponent(from)}',
          );
          await pumpSyncRedirects(tester);
          expect(
            router.router.routeInformationProvider.value.uri.path,
            '/sync',
          );

          harness.release();
          await tester.pumpAndSettle();

          expect(
            router.router.routeInformationProvider.value.uri.path,
            RoutePaths.home,
          );
        },
      );
    }

    testOwnerUI('sync restores an admin user to /admin after completing', (
      tester,
    ) async {
      final auth = ControllableAdminAuth(
        initialUser: makeAuthUser(isAdmin: true),
      );
      final harness = SyncHarness();
      final router = buildSyncRouterApp(harness, auth: auth);

      router.router.go(RoutePaths.admin);
      harness.viewModel.sync.run(true);
      await tester.pumpWidget(router.app);
      await pumpSyncRedirects(tester);

      final syncUri = router.router.routeInformationProvider.value.uri;
      expect(syncUri.path, RoutePaths.sync);
      expect(syncUri.queryParameters['from'], RoutePaths.admin);

      harness.release();
      await pumpSyncRedirects(tester);

      expect(
        router.router.routeInformationProvider.value.uri.path,
        RoutePaths.admin,
      );
    });

    testOwnerUI(
      'sync restores an anonymous user to /admin/login after completing',
      (tester) async {
        final auth = ControllableAdminAuth();
        final harness = SyncHarness();
        final router = buildSyncRouterApp(harness, auth: auth);

        router.router.go(RoutePaths.admin);
        harness.viewModel.sync.run(true);
        await tester.pumpWidget(router.app);
        await pumpSyncRedirects(tester);

        final syncUri = router.router.routeInformationProvider.value.uri;
        expect(syncUri.path, RoutePaths.sync);
        expect(syncUri.queryParameters['from'], RoutePaths.admin);

        harness.release();
        await pumpSyncRedirects(tester);

        // The validated return reaches the sole Workspace entry.
        expect(
          router.router.routeInformationProvider.value.uri.path,
          RoutePaths.admin,
        );
      },
    );
  });

  group('Home temporal discovery after sync', () {
    for (final trigger in ['menu', 'pull-to-refresh']) {
      testOwnerUI(
        '$trigger refreshes both collections after the cache commit',
        (tester) async {
          if (trigger == 'pull-to-refresh') {
            debugDefaultTargetPlatformOverride = TargetPlatform.android;
            addTearDown(() => debugDefaultTargetPlatformOverride = null);
          }
          await tester.binding.setSurfaceSize(
            trigger == 'menu' ? const Size(1000, 1800) : const Size(400, 600),
          );
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final repository = FakeEventRepository();
          final active = makeEvent(remoteId: 51);
          final future = makeEvent(remoteId: 52);
          var committed = false;
          final harness = SyncHarness(
            onCommit: () {
              committed = true;
              repository
                ..getOngoingEventsResult = Result.success([active])
                ..getNextEventsResult = Result.success([future]);
            },
          );
          final fixture = buildSyncRouterApp(
            harness,
            eventRepository: repository,
          );
          await tester.pumpWidget(fixture.app);
          await tester.pumpAndSettle();
          expect(repository.getOngoingEventsCallCount, 1);
          expect(repository.getNextEventsCallCount, 1);
          if (trigger == 'menu') {
            await tester.tap(find.byTooltip('Aggiorna i contenuti'));
          } else {
            final scroll = find.byType(CustomScrollView).first;
            await tester.dragFrom(
              tester.getTopLeft(scroll) + const Offset(150, 180),
              const Offset(0, 1000),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
          }
          await pumpSyncRedirects(tester);
          expect(fixture.router.state.matchedLocation, RoutePaths.sync);
          expect(committed, isFalse);
          expect(repository.getOngoingEventsCallCount, 1);
          harness.release();
          await tester.pumpAndSettle();
          expect(committed, isTrue);
          expect(fixture.router.state.matchedLocation, RoutePaths.home);
          final vm = tester
              .widget<ExploreScreen>(find.byType(ExploreScreen))
              .eventViewModel;
          expect(vm.ongoing, [active]);
          expect(vm.next, [future]);
          expect(repository.getOngoingEventsCallCount, 2);
          expect(repository.getNextEventsCallCount, 2);
          expect(
            repository.receivedOngoingSnapshots,
            repository.receivedNextSnapshots,
          );
          expect(tester.takeException(), isNull);
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }

    testOwnerUI('non-fatal sync error reloads valid cached discovery', (
      tester,
    ) async {
      final active = makeEvent(remoteId: 61);
      final future = makeEvent(remoteId: 62);
      final repository = FakeEventRepository()
        ..getOngoingEventsResult = Result.success([active])
        ..getNextEventsResult = Result.success([future]);
      final harness = SyncHarness(
        cityResult: Result.error(TestException('offline')),
      );
      final fixture = buildSyncRouterApp(harness, eventRepository: repository);
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);
      harness.release();
      await pumpSyncRedirects(tester);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      final vm = tester
          .widget<ExploreScreen>(find.byType(ExploreScreen))
          .eventViewModel;
      expect(fixture.router.state.matchedLocation, RoutePaths.home);
      expect(vm.ongoing, [active]);
      expect(vm.next, [future]);
      expect(repository.getOngoingEventsCallCount, 2);
      expect(repository.getNextEventsCallCount, 2);
      expect(
        find.text(
          "Si è verificato un errore durante l'aggiornamento dei contenuti",
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('buildAppRouter sync restoration', () {
    testOwnerUI('restored idle /sync returns to the preserved settings URI', (
      tester,
    ) async {
      // Persist a recent timestamp so the fresh view model skips auto-sync.
      final settings = FakeSettingsRepository(
        lastSyncedAt: DateTime.now(),
        contentSyncCursorAt: DateTime.utc(2026, 10, 12),
      );
      final holder = SyncRestorationHolder(settingsFactory: () => settings);

      await tester.pumpWidget(RestorableSyncHarness(holder: holder));
      await pumpSyncRedirects(tester);
      final before = holder.fixture!;

      before.router.go(RoutePaths.settings);
      await pumpSyncRedirects(tester);
      expect(
        before.router.routeInformationProvider.value.uri.path,
        RoutePaths.settings,
      );

      before.harness.viewModel.sync.run(true);
      await pumpSyncRedirects(tester);
      expect(
        before.router.routeInformationProvider.value.uri.path,
        RoutePaths.sync,
      );
      expect(
        before
            .router
            .routeInformationProvider
            .value
            .uri
            .queryParameters['from'],
        RoutePaths.settings,
      );

      await tester.restartAndRestore();
      await pumpSyncRedirects(tester);

      final after = holder.fixture!;
      expect(after, isNot(same(before)));
      expect(after.harness.viewModel, isNot(same(before.harness.viewModel)));
      expect(after.harness.viewModel.sync.results.value.idle, isTrue);
      expect(
        after.router.routeInformationProvider.value.uri.path,
        RoutePaths.settings,
      );
      expect(find.byType(SyncScreen), findsNothing);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testOwnerUI('restored due sync remains on /sync until it completes', (
      tester,
    ) async {
      final holder = SyncRestorationHolder(
        // Each fixture needs its own settings so completing the old gated
        // sync cannot make the fresh view model think it is up to date.
        settingsFactory: FakeSettingsRepository.new,
      );

      await tester.pumpWidget(RestorableSyncHarness(holder: holder));
      await pumpSyncRedirects(tester);
      final before = holder.fixture!;
      expect(before.harness.viewModel.sync.isRunningSync.value, isTrue);
      expect(
        before.router.routeInformationProvider.value.uri.path,
        RoutePaths.sync,
      );
      expect(
        before
            .router
            .routeInformationProvider
            .value
            .uri
            .queryParameters['from'],
        RoutePaths.home,
      );

      await tester.restartAndRestore();
      await pumpSyncRedirects(tester);

      final after = holder.fixture!;
      expect(after, isNot(same(before)));
      expect(after.harness.viewModel.sync.isRunningSync.value, isTrue);
      expect(
        after.router.routeInformationProvider.value.uri.path,
        RoutePaths.sync,
      );
      expect(
        after.router.routeInformationProvider.value.uri.queryParameters['from'],
        RoutePaths.home,
      );
      expect(find.byType(SyncScreen), findsOneWidget);

      after.harness.release();
      await tester.pumpAndSettle();

      expect(
        after.router.routeInformationProvider.value.uri.path,
        RoutePaths.home,
      );
      expect(find.byType(SyncScreen), findsNothing);
    });
  });

  group('MoliseIsApp router lifecycle', () {
    testOwnerUI('theme rebuild keeps the same router and URI', (tester) async {
      final harness = SyncHarness();
      await tester.pumpWidget(buildRealSyncApp(harness));
      await tester.pumpAndSettle();

      final exploreContext = tester.element(find.byType(ExploreScreen));
      final routerBefore = GoRouter.of(exploreContext);

      exploreContext.goNamed(RouteNames.settings);
      await tester.pumpAndSettle();

      final settingsContext = tester.element(find.byType(SettingsScreen));
      expect(
        routerBefore.routeInformationProvider.value.uri.path,
        RoutePaths.settings,
      );

      final execution = settingsContext
          .read<ThemeViewModel>()
          .setThemeType
          .runAsync(ThemeType.app);
      await pumpCommandTurns(tester);
      expect(await execution, isA<Success<void>>());
      await tester.pumpAndSettle();

      expect(GoRouter.of(settingsContext), same(routerBefore));
      expect(
        routerBefore.routeInformationProvider.value.uri.path,
        RoutePaths.settings,
      );
    });
  });
}

/// Values that must never be honored as a sync `from` target.
const List<String> _invalidFromValues = <String>[
  'https://evil.example/private',
  '//evil.example/private',
  'javascript:alert(1)',
  'posts/1?type=event',
  '/sync',
  '/sync?from=%2Fhome',
  '/home/does-not-exist',
];
