import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:moliseis/utils/logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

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
  // Only the contract test passes this, to cover the non-Debug branch.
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
