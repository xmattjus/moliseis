import 'dart:async';

import 'package:cached_network_image_ce/cached_network_image.dart'
    show CacheManager;
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/env/env.dart';
import 'package:moliseis/data/core/objectbox_sync_transaction_coordinator.dart';
import 'package:moliseis/data/core/supabase_sync_cursor_source.dart';
import 'package:moliseis/data/repositories/admin_content_submission_repository_impl.dart';
import 'package:moliseis/data/repositories/admin_submission_draft_repository_impl.dart';
import 'package:moliseis/data/repositories/admin_submission_staged_asset_repository_impl.dart';
import 'package:moliseis/data/repositories/city_repository_impl.dart';
import 'package:moliseis/data/repositories/content_submission_draft_repository_impl.dart';
import 'package:moliseis/data/repositories/content_submission_repository_impl.dart';
import 'package:moliseis/data/repositories/content_submission_staged_asset_repository_impl.dart';
import 'package:moliseis/data/repositories/event_repository_impl.dart';
import 'package:moliseis/data/repositories/guest_identity_repository_impl.dart';
import 'package:moliseis/data/repositories/media_repository_impl.dart';
import 'package:moliseis/data/repositories/place_repository_impl.dart';
import 'package:moliseis/data/repositories/search_repository_impl.dart';
import 'package:moliseis/data/services/api/cloudinary/cloudinary_upload_client_impl.dart';
import 'package:moliseis/data/services/api/cloudinary/supabase_cloudinary_upload_preparation_client.dart';
import 'package:moliseis/data/services/api/weather/cached_weather_api_client.dart';
import 'package:moliseis/data/services/api/weather/model/current_forecast/current_weather_forecast_data.dart';
import 'package:moliseis/data/services/api/weather/model/daily_forecast/daily_weather_forecast_data.dart';
import 'package:moliseis/data/services/api/weather/model/hourly_forecast/hourly_weather_forecast_data.dart';
import 'package:moliseis/data/services/api/weather/weather_api_client.dart';
import 'package:moliseis/data/services/objectbox.dart';
import 'package:moliseis/data/services/services.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/admin_submission_staged_asset_repository.dart';
import 'package:moliseis/domain/repositories/city_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_staged_asset_repository.dart';
import 'package:moliseis/domain/repositories/event_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/domain/repositories/media_repository.dart';
import 'package:moliseis/domain/repositories/place_repository.dart';
import 'package:moliseis/domain/repositories/search_repository.dart';
import 'package:moliseis/domain/repositories/settings_repository.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/domain/use-cases/sync_use_case.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/settings/view_models/settings_view_model.dart';
import 'package:moliseis/ui/settings/view_models/theme_view_model.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:talker_flutter/talker_flutter.dart';

/// The Debug-only global [Talker] instance; absent in Profile and Release.
///
/// The Dependency Injection pattern is intentionally not used here because
/// go_router route observers do not have access to the build context.
///
/// The `$` character in the name is used to clearly indicate that this
/// instance is intentionally global/static.
final Talker? $talker = kDebugMode ? TalkerFlutter.init() : null;

/// The global [ScaffoldMessengerState] instance.
///
/// The Dependency Injection pattern is intentionally not used here because
/// this key must be eagerly available at the application root during the
/// initialization of MaterialApp, and its lifecycle is tied permanently
/// to the single global widget tree, making DI an unnecessary abstraction
/// layer that introduces boilerplate without providing flexibility or
/// mockability.
///
/// The `$` character in the name is used to clearly indicate that this
/// instance is intentionally global/static.
final GlobalKey<ScaffoldMessengerState> $scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// Builds the root provider list using fully initialized dependencies.
///
/// Call this only after startup services are ready in the app entrypoint.
List<SingleChildWidget> providers(
  Logger logger,
  Supabase supabase,
  ObjectBox objectBox,
  http.Client httpClient,
  SettingsRepository settingsRepository,
  CacheManager cacheManager,
  SetCrashReportingUseCase crashReporting,
) => <SingleChildWidget>[
  //#region Shared
  Provider<CacheManager>.value(value: cacheManager),
  Provider<http.Client>.value(value: httpClient),
  Provider<Logger>.value(value: logger),
  Provider<UrlLaunchService>(
    create: (context) => UrlLaunchService(logger: context.read()),
  ),
  Provider<CachedWeatherApiClient>(
    create: (context) => CachedWeatherApiClient(
      weatherApiClient: WeatherApiClient(
        logger: context.read(),
        httpClient: httpClient,
      ),
      currentWeatherCache: WeatherForecastDataCache<CurrentWeatherForecastData>(
        maxSize: 50,
      ),
      hourlyWeatherCache: WeatherForecastDataCache<HourlyWeatherForecastData>(
        maxSize: 50,
      ),
      dailyWeatherCache: WeatherForecastDataCache<DailyWeatherForecastData>(
        maxSize: 50,
      ),
      logger: context.read(),
    ),
  ),
  //#endregion

  // One reservation for every operation that changes the shared session.
  ChangeNotifierProvider<SupabaseAuthAdmission>(
    create: (_) => SupabaseAuthAdmission(),
  ),
  // The sole Admin authority owner precedes its privileged dispatch boundary.
  ChangeNotifierProvider<AdminAuthViewModel>(
    create: (context) => AdminAuthViewModel(
      authClient: supabase.client.auth,
      admission: context.read(),
      logger: context.read(),
    ),
  ),
  Provider<GuestIdentityRepository>(
    create: (context) =>
        GuestIdentityRepositoryImpl(
              authClient: supabase.client.auth,
              admission: context.read(),
              logger: context.read(),
            )
            as GuestIdentityRepository,
  ),

  //#region Repositories (sorted by name ascending)
  Provider<AdminContentSubmissionRepository>(
    create: (context) =>
        AdminContentSubmissionRepositoryImpl(
              logger: context.read(),
              supabaseClient: supabase.client,
              dispatchAuthority: context.read<AdminAuthViewModel>(),
            )
            as AdminContentSubmissionRepository,
  ),
  Provider<AdminSubmissionDraftRepository>(
    create: (context) => AdminSubmissionDraftRepositoryImpl(
      objectBoxI: objectBox,
      logger: context.read(),
    ),
  ),
  Provider<AdminSubmissionStagedAssetRepository>(
    create: (context) => AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: objectBox,
      logger: context.read(),
      draftRepository: context.read(),
    ),
  ),
  Provider<AdminDraftSession>(
    create: (context) => AdminDraftSession(
      draftRepository: context.read(),
      stagedAssetRepository: context.read(),
    ),
    dispose: (_, session) => session.revoke(),
  ),
  Provider<PlaceRepository>(
    create: (context) =>
        PlaceRepositoryImpl(
              logger: context.read(),
              supabaseI: supabase,
              objectBoxI: objectBox,
            )
            as PlaceRepository,
  ),
  Provider<EventRepository>(
    create: (context) =>
        EventRepositoryImpl(
              logger: context.read(),
              supabaseI: supabase,
              objectBoxI: objectBox,
            )
            as EventRepository,
  ),
  Provider<MediaRepository>(
    create: (context) =>
        MediaRepositoryImpl(
              logger: context.read(),
              supabaseI: supabase,
              objectBoxI: objectBox,
            )
            as MediaRepository,
  ),
  Provider<CityRepository>(
    create: (context) =>
        CityRepositoryImpl(
              logger: context.read(),
              supabaseI: supabase,
              objectBoxI: objectBox,
            )
            as CityRepository,
  ),
  Provider<SearchRepository>(
    create: (context) =>
        SearchRepositoryImpl(logger: context.read(), objectBoxI: objectBox)
            as SearchRepository,
  ),
  Provider<SettingsRepository>.value(value: settingsRepository),
  Provider<ContentSubmissionRepository>(
    create: (context) {
      final cloudinaryUploadClient = CloudinaryUploadClientImpl(
        logger: context.read(),
        cloudName: Env.cloudinaryProdCloudName,
        preparationClient: SupabaseCloudinaryUploadPreparationClient(
          client: supabase.client,
        ),
      );

      return ContentSubmissionRepositoryImpl(
            logger: context.read(),
            supabaseClient: supabase.client,
            cloudinaryUploadClient: cloudinaryUploadClient,
          )
          as ContentSubmissionRepository;
    },
    dispose: (_, repository) => repository.dispose(),
  ),
  Provider<ContentSubmissionDraftRepository>(
    create: (context) => ContentSubmissionDraftRepositoryImpl(
      logger: context.read(),
      objectBoxI: objectBox,
    ),
  ),
  Provider<ContentSubmissionStagedAssetRepository>(
    create: (context) => ContentSubmissionStagedAssetRepositoryImpl(
      logger: context.read(),
      objectBoxI: objectBox,
    ),
  ),
  //#endregion

  //#region ViewModels (sorted by use!)
  ChangeNotifierProvider<AdminSubmissionEditorViewModel>(
    create: (context) => AdminSubmissionEditorViewModel(
      repository: context.read(),
      contentSubmissionRepository: context.read(),
      draftSession: context.read(),
    )..bindAuth(context.read<AdminAuthViewModel>()),
  ),
  ChangeNotifierProvider<ThemeViewModel>(
    create: (context) {
      return ThemeViewModel(settingsRepository: context.read());
    },
  ),
  ChangeNotifierProvider<SyncViewModel>(
    create: (context) {
      final syncUseCase = SyncUseCase(
        logger: logger,
        cityRepository: context.read(),
        eventRepository: context.read(),
        mediaRepository: context.read(),
        placeRepository: context.read(),
        settingsRepository: context.read(),
        cursorSource: SupabaseSyncCursorSource(supabase.client, logger: logger),
        transactionCoordinator: ObjectBoxSyncTransactionCoordinator(
          objectBox.store,
          logger: logger,
        ),
      );

      return SyncViewModel(syncUseCase: syncUseCase);
    },
  ),
  ChangeNotifierProvider<SettingsViewModel>(
    create: (context) {
      return SettingsViewModel(crashReporting: crashReporting);
    },
  ),
  ChangeNotifierProvider<FavouriteViewModel>(
    create: (context) {
      return FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: context.read(),
          placeRepository: context.read(),
        ),
      );
    },
  ),
  ChangeNotifierProvider(
    create: (context) {
      final viewModel = ContentSubmissionViewModel(
        logger: context.read<Logger>(),
        contentSubmissionRepository: context
            .read<ContentSubmissionRepository>(),
        draftRepository: context.read<ContentSubmissionDraftRepository>(),
        stagedAssetRepository: context
            .read<ContentSubmissionStagedAssetRepository>(),
        guestIdentityRepository: context.read<GuestIdentityRepository>(),
      );
      unawaited(viewModel.initialize());
      return viewModel;
    },
  ),
  //#endregion
];
