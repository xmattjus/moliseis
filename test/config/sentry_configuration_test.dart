import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/config/sentry_configuration.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

// Expectations are literals from the canonical specs, never production
// constants: change them only with an intentional, reviewed spec change.
void main() {
  // Start from weakened values so each assignment is proven explicit.
  SentryFlutterOptions weakened() => SentryFlutterOptions()
    ..traceLifecycle = SentryTraceLifecycle.static
    ..tracesSampleRate = 1
    ..tracesSampler = ((_) => 1)
    ..replay.sessionSampleRate = 1
    ..replay.onErrorSampleRate = 1
    ..sendDefaultPii = true
    ..enablePrintBreadcrumbs = true
    ..attachScreenshot = true
    ..attachViewHierarchy = true
    ..beforeSend = ((event, hint) => event)
    ..beforeSendTransaction = ((transaction, hint) => transaction);

  /// Runs the production callback with each build mode. Tests run in Debug, so
  /// this checks the non-Debug configuration logic, not a Release/AOT build.
  SentryFlutterOptions configured({required bool debug}) {
    final options = weakened();
    configureProductionSentry(options, debug: debug);
    addTearDown(options.httpClient.close);
    return options;
  }

  for (final debug in [true, false]) {
    test('protected options satisfy the privacy contract, debug=$debug', () {
      final options = configured(debug: debug);

      expect(options.replay.sessionSampleRate, 0);
      expect(options.replay.onErrorSampleRate, 0);
      expect(options.sendDefaultPii, isFalse);
      expect(options.enablePrintBreadcrumbs, isFalse);
      expect(options.attachScreenshot, isFalse);
      expect(options.attachViewHierarchy, isFalse);
      expect(options.beforeSendTransaction, isNull);
      expect(options.traceLifecycle, SentryTraceLifecycle.stream);
      expect(options.tracesSampler, isNull);
      expect(options.tracesSampleRate, debug ? 0 : 0.4);
      expect(options.beforeSend, same(AppLogger.beforeSend));
    });
  }

  // The SDK calls the callback without `debug`. Tests run in Debug, so this
  // catches a non-Debug default; the source check rejects any other default.
  test('production callback defaults to the real build mode', () {
    final options = weakened();
    configureProductionSentry(options);
    addTearDown(options.httpClient.close);

    expect(options.tracesSampleRate, 0);
    expect(options.environment, 'debug');
  });

  test('installed beforeSend keeps safe identity and drops private text', () {
    const private = 'private-contract-text';
    final options = configured(debug: false);
    final event = SentryEvent(
      exceptions: [SentryException(type: 'StateError', value: private)],
    );

    final result = options.beforeSend!(event, Hint()) as SentryEvent?;

    expect(result, isNotNull);
    expect(result!.exceptions!.single.type, 'StateError');
    expect(result.toJson().toString(), isNot(contains(private)));
  });
}
