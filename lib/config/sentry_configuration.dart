import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:moliseis/config/env/env.dart';
import 'package:moliseis/utils/http_client.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

/// Initializes Sentry for production; the only SDK initialization in `lib/`.
///
/// `main.dart` passes this as `bootstrapApplication(initializeTelemetry:)`,
/// which runs it only after consent is resolved ON.
Future<void> initializeSentry(Future<void> Function() runner) async {
  SentryWidgetsFlutterBinding.ensureInitialized();
  await SentryFlutter.init(configureProductionSentry, appRunner: runner);
}

/// Production options, exercised by the contract test in both build modes.
///
/// The SDK calls this without [debug], so production uses the real build mode;
/// only the contract test passes it.
void configureProductionSentry(
  SentryFlutterOptions options, {
  bool debug = kDebugMode,
}) => configureSentryOptions(
  options,
  dsn: Env.sentryUrl,
  environment: debug ? 'debug' : 'production',
  httpClient: httpClientFactory(),
  debug: debug,
);

/// Applies the reviewed Sentry privacy configuration.
///
/// Production and native consent acceptance share this function; callers
/// choose only technical values. Protected options are set explicitly so an
/// SDK default change cannot weaken them. See the `application-observability`,
/// `session-replay-privacy` and `sentry-consent-lifecycle` specs.
void configureSentryOptions(
  SentryFlutterOptions options, {
  required String dsn,
  required String environment,
  required http.Client httpClient,
  // Native acceptance omits this and keeps the real build mode.
  bool debug = kDebugMode,
}) {
  options
    ..dsn = dsn
    ..environment = environment
    ..httpClient = httpClient
    ..traceLifecycle = SentryTraceLifecycle.stream
    ..tracesSampleRate = debug ? 0 : 0.4
    ..tracesSampler = null
    ..replay.sessionSampleRate = 0
    ..replay.onErrorSampleRate = 0
    ..sendDefaultPii = false
    ..enablePrintBreadcrumbs = false
    ..attachScreenshot = false
    ..attachViewHierarchy = false
    ..beforeSend = AppLogger.beforeSend
    ..beforeSendTransaction = null;
}
