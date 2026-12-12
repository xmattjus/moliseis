import 'dart:async';

import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    as flutter_localizations;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/android_diagnostics_consent.dart';
import 'package:moliseis/config/bootstrap.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/config/env/env.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/data/services/legacy_submission_staging_cleanup.dart';
import 'package:moliseis/data/services/objectbox.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/routing/public_submission_restoration.dart';
import 'package:moliseis/routing/router.dart';
import 'package:moliseis/ui/core/app_scroll_behavior.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/settings/view_models/theme_view_model.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/utils/command_configuration.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/http_client.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_supabase/sentry_supabase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _sentryLoggingFlag = SentryLoggingFlag(initialValue: false);

final AppLogger _logger = AppLogger($talker, sentryFlag: _sentryLoggingFlag);

/// Logs settings initialization failures while preserving startup fallback.
@visibleForTesting
void handleSettingsRepositoryInitialization(Result<void> result) {
  if (result is Error<void>) {
    _logger.log(
      const LocalPersistenceSettingsInitFailed(),
      error: result.error,
    );
  }
}

void main() async => await http.runWithClient(_main, httpClientFactory);

Future<void> _main() async {
  // Ensures the disk can be accessed before continuing app start-up.
  WidgetsFlutterBinding.ensureInitialized();

  configureCommandReporting(_logger);
  final httpClient = http.Client();
  late final ObjectBox objectBox;

  await bootstrapApplication(
    createSettings: () async {
      objectBox = await ObjectBox.create();
      return SettingsRepositoryImpl(
        SettingsLocalDataSource(objectBox.store, logger: _logger),
      );
    },
    cleanupLegacyStaging: () => cleanupLegacySubmissionStaging(logger: _logger),
    onLocalFailure: (error, stackTrace) {
      _logger.log(
        const LocalPersistenceInitFailed(),
        error: error,
        stackTrace: stackTrace,
      );
      runApp(const SetupErrorApp());
    },
    onSettingsInitialized: handleSettingsRepositoryInitialization,
    initializeTelemetry: (runner) async {
      SentryWidgetsFlutterBinding.ensureInitialized();
      await SentryFlutter.init(
        (options) => options
          ..dsn = Env.sentryUrl
          ..environment = kDebugMode ? 'debug' : 'production'
          ..traceLifecycle = SentryTraceLifecycle.stream
          ..tracesSampleRate = kDebugMode ? 0 : 0.4
          ..replay.sessionSampleRate = 0
          ..replay.onErrorSampleRate = 0
          ..sendDefaultPii = false
          ..enablePrintBreadcrumbs = false
          ..beforeSend = AppLogger.beforeSend
          ..httpClient = httpClientFactory(),
        appRunner: runner,
      );
    },
    runApplication: (settingsRepository, {required reportingEnabled}) async {
      final consent = SetCrashReportingUseCase(
        settingsRepository: settingsRepository,
        sentryLoggingFlag: _sentryLoggingFlag,
        initiallyEnabled: reportingEnabled,
        closeSentry: Sentry.close,
        retireDiagnosticsConsent: retireAndroidDiagnosticsConsent,
        logger: _logger,
      );
      final supabase = await Supabase.initialize(
        url: Env.supabaseProdUrl,
        publishableKey: Env.supabaseProdApiKey,
        httpClient: SentrySupabaseClient(
          client: httpClient,
          enableErrors: false,
        ),
      );
      final cacheManager = DefaultCacheManager(
        connectionParameters: ConnectionParameters(
          connectionTimeout: const Duration(
            seconds: kDefaultNetworkTimeoutSeconds,
          ),
          requestTimeout: const Duration(
            seconds: kDefaultNetworkTimeoutSeconds,
          ),
        ),
      );
      final app = MultiProvider(
        providers: providers(
          _logger,
          supabase,
          objectBox,
          httpClient,
          settingsRepository,
          cacheManager,
          consent,
        ),
        child: const MoliseIsApp(),
      );
      if (reportingEnabled) {
        _logger.log(
          const SentryLoggingEnabled(
            environment: kDebugMode ? 'debug' : 'production',
          ),
        );
        runApp(SentryWidget(child: app));
      } else {
        _logger.log(const SentryLoggingDisabled());
        runApp(app);
      }
    },
  );
}

class MoliseIsApp extends StatefulWidget {
  const MoliseIsApp({super.key});

  @override
  State<MoliseIsApp> createState() => _MoliseIsAppState();
}

class _MoliseIsAppState extends State<MoliseIsApp> {
  GoRouter? _router;
  RouterConfig<RouteMatchList>? _routerConfig;
  PublicSubmissionRestoration? _submissionRestoration;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_router != null) return;
    final sync = context.read<SyncViewModel>();
    final identity = context.read<GuestIdentityRepository?>();
    final restoration =
        !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android &&
            identity != null
        ? PublicSubmissionRestoration(identity, sync)
        : null;
    final router = buildAppRouter(
      syncViewModel: sync,
      publicRestoration: restoration,
    );
    _submissionRestoration = restoration;
    _router = router;
    _routerConfig = restoration?.configFor(router) ?? router;
  }

  @override
  void dispose() {
    _submissionRestoration?.dispose();
    _router?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final restoration = _submissionRestoration;
    return Consumer<ThemeViewModel>(
      builder: (_, viewModel, _) {
        return MaterialApp.router(
          scrollBehavior: const AppScrollBehavior(),
          scaffoldMessengerKey: $scaffoldMessengerKey,
          restorationScopeId: 'app',
          routerConfig: _routerConfig,
          builder: (_, child) => restoration == null
              ? child!
              : PublicSubmissionRestorationScope(
                  restoration: restoration,
                  child: child!,
                ),
          title: 'Molise Is',
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
            // Quill uses Flutter's selection toolbar, whose localization type
            // differs from the Cupertino type provided by material_ui.
            flutter_localizations.GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale.fromSubtags(languageCode: 'en'),
            Locale.fromSubtags(languageCode: 'it'),
          ],
          theme: AppThemeData.light(context: context),
          darkTheme: AppThemeData.dark(context: context),
          themeMode: viewModel.themeMode,
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

/// Minimal fallback UI displayed when app bootstrap cannot complete.
class SetupErrorApp extends StatelessWidget {
  const SetupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text(
            'An error occurred during app setup. Please restart the app.',
          ),
        ),
      ),
    );
  }
}
