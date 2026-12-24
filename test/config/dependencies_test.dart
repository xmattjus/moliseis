import 'dart:io';

import 'package:cached_network_image_ce/cached_network_image.dart'
    show CacheManager;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/repositories/admin_content_submission_repository_impl.dart';
import 'package:moliseis/data/repositories/city_repository_impl.dart';
import 'package:moliseis/data/repositories/content_submission_repository_impl.dart';
import 'package:moliseis/data/repositories/event_repository_impl.dart';
import 'package:moliseis/data/repositories/guest_identity_repository_impl.dart';
import 'package:moliseis/data/repositories/media_repository_impl.dart';
import 'package:moliseis/data/repositories/place_repository_impl.dart';
import 'package:moliseis/data/repositories/search_repository_impl.dart';
import 'package:moliseis/data/services/api/weather/cached_weather_api_client.dart';
import 'package:moliseis/data/services/services.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/content_submission.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/city_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/event_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/domain/repositories/media_repository.dart';
import 'package:moliseis/domain/repositories/place_repository.dart';
import 'package:moliseis/domain/repositories/search_repository.dart';
import 'package:moliseis/domain/repositories/settings_repository.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/settings/view_models/settings_view_model.dart';
import 'package:moliseis/ui/settings/view_models/theme_view_model.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/admin_native_transport.dart';
import '../support/command_test_support.dart';
import '../support/crash_reporting_support.dart';
import '../support/fake_cache_manager.dart';
import '../support/fake_repositories.dart';
import '../support/lazy_guest_native_transport.dart';
import '../support/mock_logger.dart';
import '../support/mock_supabase.dart';
import '../support/objectbox_test_store.dart';
import '../support/test_image_files.dart';

/// An [http.Client] that never makes a real request.
///
/// Provider construction never calls the HTTP client, so this only exists to
/// satisfy the `httpClient` parameter of [providers] without engaging the
/// test binding's fake HTTP implementation.
final class _NoopHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      throw UnsupportedError('_NoopHttpClient does not make requests');
}

/// Tests that [providers] produces a fully resolvable provider tree.
///
/// Unlike a hand-rolled re-declaration, this exercises the real [providers]
/// function end-to-end: it feeds the same inputs the app passes in
/// `main.dart`, pumps the returned list through a [MultiProvider], and
/// resolves every advertised type from the build context. A dropped
/// provider, a wrong concrete type, or a dependency declared after its
/// consumer would fail here.
void main() {
  late MockLogger logger;
  late LazyGuestNativeTransport transport;
  late SupabaseClient supabaseClient;
  late TestObjectBoxEnvironment objectBoxEnv;
  late FakeSettingsRepository settingsRepository;
  late CacheManager cacheManager;
  late SentryLoggingFlag sentryLoggingFlag;
  late http.Client httpClient;

  setUp(() async {
    logger = MockLogger();
    transport = LazyGuestNativeTransport(allowGuestSignup: true);
    supabaseClient = createTestSupabaseClient(
      transport.client,
      url: 'https://${AdminNativeTransport.host}',
    );
    objectBoxEnv = await TestObjectBoxEnvironment.create();
    // A recent sync with a content cursor keeps SyncUseCase.isSyncRequired
    // false, so SyncViewModel does not auto-trigger a sync when the provider
    // tree is built.
    settingsRepository = FakeSettingsRepository(
      lastSyncedAt: DateTime.now(),
      contentSyncCursorAt: DateTime.now(),
    );
    cacheManager = FakeCacheManager();
    sentryLoggingFlag = SentryLoggingFlag(initialValue: false);
    httpClient = _NoopHttpClient();
  });

  tearDown(() async {
    await objectBoxEnv.dispose();
    await cacheManager.dispose();
  });

  List<SingleChildWidget> buildProviders() => providers(
    logger,
    supabaseClient,
    TestObjectBox(objectBoxEnv.store),
    httpClient,
    settingsRepository,
    cacheManager,
    testCrashReporting(repository: settingsRepository, flag: sentryLoggingFlag),
  );

  group('providers()', () {
    testOwnerUI('wires every advertised type into the provider tree', (
      tester,
    ) async {
      final resolved = <Type, Object?>{};

      await tester.pumpWidget(
        MultiProvider(
          providers: buildProviders(),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Builder(
              builder: (context) {
                resolved[CacheManager] = context.read<CacheManager>();
                resolved[http.Client] = context.read<http.Client>();
                resolved[Logger] = context.read<Logger>();
                resolved[UrlLaunchService] = context.read<UrlLaunchService>();
                resolved[CachedWeatherApiClient] = context
                    .read<CachedWeatherApiClient>();
                resolved[SupabaseAuthAdmission] = context
                    .read<SupabaseAuthAdmission>();
                resolved[GuestIdentityRepository] = context
                    .read<GuestIdentityRepository>();
                resolved[AdminContentSubmissionRepository] = context
                    .read<AdminContentSubmissionRepository>();
                resolved[PlaceRepository] = context.read<PlaceRepository>();
                resolved[EventRepository] = context.read<EventRepository>();
                resolved[MediaRepository] = context.read<MediaRepository>();
                resolved[CityRepository] = context.read<CityRepository>();
                resolved[SearchRepository] = context.read<SearchRepository>();
                resolved[SettingsRepository] = context
                    .read<SettingsRepository>();
                resolved[ContentSubmissionRepository] = context
                    .read<ContentSubmissionRepository>();
                resolved[AdminAuthViewModel] = context
                    .read<AdminAuthViewModel>();
                resolved[AdminSubmissionEditorViewModel] = context
                    .read<AdminSubmissionEditorViewModel>();
                resolved[ThemeViewModel] = context.read<ThemeViewModel>();
                resolved[SyncViewModel] = context.read<SyncViewModel>();
                resolved[SettingsViewModel] = context.read<SettingsViewModel>();
                resolved[FavouriteViewModel] = context
                    .read<FavouriteViewModel>();
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      );

      // Value-provided dependencies are forwarded by identity.
      expect(resolved[CacheManager], same(cacheManager));
      expect(resolved[http.Client], same(httpClient));
      expect(resolved[Logger], same(logger));
      expect(resolved[SettingsRepository], same(settingsRepository));

      // Shared services are constructed inside the tree.
      expect(resolved[UrlLaunchService], isA<UrlLaunchService>());
      expect(resolved[CachedWeatherApiClient], isA<CachedWeatherApiClient>());

      expect(resolved[SupabaseAuthAdmission], isA<SupabaseAuthAdmission>());

      // Repositories resolve to their concrete implementations.
      expect(
        resolved[GuestIdentityRepository],
        isA<GuestIdentityRepositoryImpl>(),
      );
      expect(
        resolved[AdminContentSubmissionRepository],
        isA<AdminContentSubmissionRepositoryImpl>(),
      );
      expect(resolved[PlaceRepository], isA<PlaceRepositoryImpl>());
      expect(resolved[EventRepository], isA<EventRepositoryImpl>());
      expect(resolved[MediaRepository], isA<MediaRepositoryImpl>());
      expect(resolved[CityRepository], isA<CityRepositoryImpl>());
      expect(resolved[SearchRepository], isA<SearchRepositoryImpl>());
      expect(
        resolved[ContentSubmissionRepository],
        isA<ContentSubmissionRepositoryImpl>(),
      );

      // View models are constructed and wired with their repositories.
      expect(resolved[AdminAuthViewModel], isA<AdminAuthViewModel>());
      expect(
        resolved[AdminSubmissionEditorViewModel],
        isA<AdminSubmissionEditorViewModel>(),
      );
      expect(resolved[ThemeViewModel], isA<ThemeViewModel>());
      expect(resolved[SyncViewModel], isA<SyncViewModel>());
      expect(resolved[SettingsViewModel], isA<SettingsViewModel>());
      expect(resolved[FavouriteViewModel], isA<FavouriteViewModel>());

      // Let the fire-and-forget FavouriteViewModel.load command settle
      // before tearDown disposes the ObjectBox store it queries.
      await tester.pumpAndSettle();

      // Building the tree neither syncs nor creates an anonymous account.
      expect(transport.anonymousSignups, 0);
      expect(transport.catalog.syncCalls, 0);
    });

    testOwnerUI('remote consumers share one client, Auth and admission', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        MultiProvider(
          providers: buildProviders(),
          child: Builder(
            builder: (builderContext) {
              context = builderContext;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      final admission = context.read<SupabaseAuthAdmission>();
      final guests = context.read<GuestIdentityRepository>();
      final adminAuth = context.read<AdminAuthViewModel>();
      final submissions = context.read<ContentSubmissionRepository>();
      final adminSubmissions = context.read<AdminContentSubmissionRepository>();
      final syncOwner = context.read<SyncViewModel>();
      const credentials = (
        email: 'editor@example.invalid',
        password: 'synthetic-password',
      );
      transport.releaseSignup.complete();
      transport.releaseLogin.complete();
      transport.releasePreparation.complete();

      // Every consumer exists by now, so only those holding this exact client
      // send the marker; an equivalent client on the same transport does not.
      const markerHeader = 'x-test-client';
      const marker = 'app-owned';
      supabaseClient.headers = {
        ...supabaseClient.headers,
        markerHeader: marker,
      };
      List<(String, String?)> takeRequests() {
        final requests = [
          for (final request in transport.received)
            (request.url.path, request.headers[markerHeader]),
        ];
        transport.received.clear();
        return requests;
      }

      // One reservation refuses both session-changing owners.
      final holder = Object();
      expect(admission.reserve(holder), isTrue);
      expect(adminAuth.requestLogin(credentials), isFalse);
      expect(
        (await guests.obtainIdentity(expectedIdentity: null) as Error<String>)
            .error,
        isA<AuthAdmissionBusyException>(),
      );
      admission.release(holder);

      // Sync reads the cursor and every content table without a session.
      final sync = syncOwner.sync..run(true);
      await settleRealAsync(tester, () => !sync.isRunningSync.value);
      expect(sync.results.value.data, isA<Success<void>>());
      expect(transport.catalog.syncCalls, 1);
      expect(
        takeRequests(),
        unorderedEquals([
          ('/rest/v1/rpc/get_content_sync_cursor', marker),
          ('/rest/v1/cities', marker),
          ('/rest/v1/places', marker),
          ('/rest/v1/events', marker),
          ('/rest/v1/media', marker),
        ]),
      );
      expect(supabaseClient.auth.currentSession, isNull);

      // A guest created by one owner is the session every other one uses.
      final guest = LazyGuestNativeTransport.guest.id;
      final identity = await tester.runAsync(
        () => guests.obtainIdentity(expectedIdentity: null),
      );
      expect((identity! as Success<String>).value, guest);
      expect(supabaseClient.auth.currentUser?.id, guest);
      await settleRealAsync(tester, () => adminAuth.currentUser?.id == guest);
      expect(takeRequests(), [('/auth/v1/signup', marker)]);

      final images = TestImageFiles.create();
      addTearDown(images.dispose);
      final image = File(images.createPng().path);
      final upload = await tester.runAsync(
        () => submissions.uploadImageTask(image, identity: guest).result,
      );
      expect(upload, isA<Success<SubmissionAsset>>());
      final submitted = await tester.runAsync(
        () => submissions.submit(
          clientSubmissionId: '00000000-0000-4000-8000-000000000001',
          contentSubmission: ContentSubmission(city: 'Isernia', name: 'Visita'),
          submissionAssets: const [],
          identity: guest,
        ),
      );
      expect(submitted, isA<Success<void>>());
      expect(transport.attempts, [('prepare', 'A'), ('submit', 'A')]);
      expect(takeRequests(), [
        ('/functions/v1/prepare-cloudinary-upload', marker),
        ('/functions/v1/submit-content', marker),
      ]);

      // Admin login replaces that shared session and authorizes dispatch.
      final admin = LazyGuestNativeTransport.admin.id;
      expect(adminAuth.requestLogin(credentials), isTrue);
      await settleRealAsync(
        tester,
        () => adminAuth.isAdmin && admission.isAvailable,
      );
      expect(guests.currentIdentity, admin);
      expect(takeRequests(), [('/auth/v1/token', marker)]);
      final listed = await tester.runAsync(adminSubmissions.list);
      expect(listed, isA<Success<List<AdminSubmission>>>());
      expect(transport.catalog.requests, [('list', admin)]);
      expect(takeRequests(), [
        ('/functions/v1/admin-content-submissions', marker),
      ]);

      // Unmounting the owners leaves the caller's client open. Sign-out needs
      // the Auth event stream, which a disposed client has closed.
      await tester.pumpWidget(const SizedBox.shrink());
      await pumpCommandTurns(tester);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(pumpEventQueue);
      await pumpCommandTurns(tester);
      expect(supabaseClient.auth.currentUser?.id, admin);
      final rows = await tester.runAsync(
        () => supabaseClient.from('cities').select(),
      );
      expect(rows, isEmpty);
      await tester.runAsync(supabaseClient.auth.signOut);
      expect(supabaseClient.auth.currentSession, isNull);
      expect(transport.logoutPrincipals, ['B']);
    }, timeout: const Timeout(Duration(seconds: 30)));
  });
}
