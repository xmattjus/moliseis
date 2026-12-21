import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image_ce/cached_network_image.dart'
    show FileInfo;
import 'package:cached_network_image_ce/src/cache/default_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/android_diagnostics_consent.dart';
import 'package:moliseis/config/bootstrap.dart';
import 'package:moliseis/config/sentry_configuration.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/data/services/api/weather/weather_api_client.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/utils/http_client.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:sentry_supabase/sentry_supabase.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/support/fake_repositories.dart';
import '../test/support/loopback_http_client.dart';
import '../test/support/mock_logger.dart';
import '../test/support/test_image_files.dart';
import '../test/support/weather_http_fixture.dart';

/// Runs isolated consent phases without importing production credentials.
///
/// Run prepare, active and disabled in separate processes on one installation.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const crashProbe = String.fromEnvironment('NATIVE_CRASH_PROBE');
  const phase = String.fromEnvironment(
    'CONSENT_PHASE',
    defaultValue: 'prepare',
  );

  testWidgets('native consent process $phase', (tester) async {
    expect(['prepare', 'active', 'disabled'], contains(phase));
    final documents = await getApplicationSupportDirectory();
    final directory = Directory('${documents.path}/consent-native-acceptance');
    if (phase == 'prepare' && directory.existsSync()) {
      await directory.delete(recursive: true);
    }
    if (phase != 'prepare') {
      expect(
        directory.existsSync(),
        isTrue,
        reason: 'keep the same installation and force-stop between phases',
      );
      final previous = File('${directory.path}/previous-process');
      expect(await previous.readAsString(), isNot('$pid'));
    }
    final store = await openStore(directory: directory.path);
    await File('${directory.path}/previous-process').writeAsString('$pid');
    addTearDown(() {
      if (!store.isClosed()) store.close();
    });
    if (phase == 'prepare') {
      store.box<AppSettings>().put(AppSettings(crashReporting: false));
    }
    final repository = SettingsRepositoryImpl(SettingsLocalDataSource(store));
    // Keep the DSN stable so native cached crashes survive process restarts.
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 48127);
    addTearDown(() => server.close(force: true));
    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final images = TestImageFiles.create();
    addTearDown(images.dispose);
    final png = await images.createPng().readAsBytes();
    final envelopes = <String>[];
    final telemetryRequests = <String>[];
    final pendingArrived = Completer<void>();
    final releasePending = Completer<void>();
    addTearDown(() {
      if (!releasePending.isCompleted) releasePending.complete();
    });
    server.listen((request) async {
      if (request.uri.path.startsWith('/api/')) {
        // Recorded before the body is read: with consent OFF, any delivery
        // attempt fails, whatever its content.
        telemetryRequests.add(request.uri.path);
        var bytes = await request.fold<List<int>>([], (a, b) => a..addAll(b));
        if (bytes.length > 2 && bytes[0] == 31 && bytes[1] == 139) {
          bytes = gzip.decode(bytes);
        }
        envelopes.add(utf8.decode(bytes, allowMalformed: true));
        request.response.write('{}');
      } else if (request.uri.path.endsWith('.png')) {
        request.response
          ..headers.contentType = ContentType('image', 'png')
          ..add(png);
      } else if (request.uri.path == '/v1/forecast') {
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(weatherHttpResponse));
      } else {
        if (request.uri.path == '/pending') {
          pendingArrived.complete();
          await releasePending.future;
        }
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          request.uri.path.endsWith('/user')
              ? jsonEncode({
                  'id': 'synthetic-user',
                  'aud': 'authenticated',
                  'created_at': '2026-10-30T00:00:00Z',
                  'app_metadata': <String, dynamic>{},
                  'user_metadata': <String, dynamic>{},
                })
              : '[]',
        );
      }
      await request.response.close();
    });
    final appClient = httpClientFactory();
    addTearDown(appClient.close);
    final originalHandler = FlutterError.onError;
    try {
      // Exercise the installed handler without failing the test runner.
      FlutterError.onError = (details) {
        final error = details.exception;
        if ((error is ConcurrentModificationError &&
                error.modifiedObject == _private) ||
            (error is UnsupportedError && error.message == _private)) {
          return;
        }
        originalHandler?.call(details);
      };
      var starts = 0;
      late SetCrashReportingUseCase consent;
      var taps = 0;
      await bootstrapApplication(
        createSettings: () async => repository,
        onLocalFailure: (error, stack) => fail('local setup failed: $error'),
        onSettingsInitialized: (result) => expect(result.isSuccess, isTrue),
        initializeTelemetry: (runner) async {
          starts++;
          // Production privacy; only technical values differ.
          await SentryFlutter.init(
            (options) => configureSentryOptions(
              options,
              dsn: 'http://synthetic@127.0.0.1:${server.port}/1',
              environment: 'isolated-native-acceptance',
              httpClient: httpClientFactory(),
            ),
            appRunner: runner,
          );
        },
        runApplication: (settings, {required reportingEnabled}) async {
          expect(reportingEnabled, phase == 'active');
          consent = SetCrashReportingUseCase(
            settingsRepository: settings,
            sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
            initiallyEnabled: reportingEnabled,
            retireDiagnosticsConsent: retireAndroidDiagnosticsConsent,
            closeSentry: () async {
              // Inspect disk, not only the committed repository cache.
              expect(store.box<AppSettings>().get(1)!.crashReporting, isFalse);
              await Sentry.close();
            },
          );
          final root = MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const Text('Tourism title and date 31 October'),
                  AdminSubmissionListItem(
                    summary: sampleAdminSubmission(
                      name: 'Tourism editorial title',
                      userName: 'Synthetic contributor',
                      userEmail: 'synthetic@example.invalid',
                      createdAt: DateTime.utc(2026, 10, 31),
                    ),
                    onTap: () {},
                  ),
                  TextButton(onPressed: () => taps++, child: const Text('Tap')),
                ],
              ),
            ),
          );
          await tester.pumpWidget(
            reportingEnabled ? SentryWidget(child: root) : root,
          );
        },
      );
      expect(starts, phase == 'active' ? 1 : 0);
      expect(Sentry.isEnabled, phase == 'active');
      if (phase == 'prepare') {
        expect((await consent(enable: true)).isSuccess, isTrue);
        expect(Sentry.isEnabled, isFalse);
        expect(consent.state, CrashReportingState.inactive);
      } else if (phase == 'active') {
        for (var frame = 0; frame < 60; frame++) {
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        // beforeSend strips messages, so correlate by surviving fields.
        final automaticAt = _millis(DateTime.now());
        FlutterError.onError!(
          FlutterErrorDetails(
            exception: ConcurrentModificationError(_private),
            stack: StackTrace.current,
          ),
        );
        final explicit = await Sentry.captureException(
          StateError(_private),
          stackTrace: StackTrace.current,
        );
        expect(explicit, isNot(const SentryId.empty()));
        final explicitId = '$explicit';
        bool automatic(Map<String, dynamic> event, DateTime until) {
          final at = _timestamp(event);
          return at != null &&
              !at.isBefore(automaticAt) &&
              at.isBefore(until) &&
              _exceptions(event).any(
                (e) =>
                    e['type'] == 'ConcurrentModificationError' &&
                    (e['mechanism'] as Map?)?['type'] == 'FlutterError',
              );
        }

        bool delivered() {
          final events = _events(envelopes);
          final now = DateTime.now().toUtc();
          return events.any((e) => automatic(e, now)) &&
              events.any((e) => e['event_id'] == explicitId);
        }

        final deadline = DateTime.now().add(const Duration(seconds: 25));
        while (!delivered() && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 200));
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        expect(
          delivered(),
          isTrue,
          reason: 'automatic and explicit positive controls must arrive',
        );
        if (crashProbe == 'before') {
          await Sentry.configureScope((scope) async {
            await scope.setTag('native_probe', 'before');
            await scope.setTag('native_probe_pid', '$pid');
          });
          debugPrint('NATIVE_ACCEPTANCE invoking native crash before close');
          await SentryFlutter.nativeCrash();
          fail('native crash probe unexpectedly returned');
        }
        if (crashProbe == 'after') {
          await Sentry.configureScope((scope) async {
            await scope.setTag('native_probe', 'after');
            await scope.setTag('native_probe_pid', '$pid');
          });
        }
        final supabase = SupabaseClient(
          base.toString(),
          'synthetic-key',
          httpClient: SentrySupabaseClient(client: appClient),
          authOptions: const AuthClientOptions(autoRefreshToken: false),
        );
        addTearDown(supabase.dispose);
        final weather = WeatherApiClient(
          logger: MockLogger(),
          httpClient: LoopbackHttpClient(appClient, base),
        );
        final imageDirectory = await Directory(
          '${directory.path}/images',
        ).create();
        final cache = DefaultCacheManager(
          httpClientFactory: httpClientFactory,
          cacheDirectoryProvider: () async => imageDirectory,
          metadataDirectoryProvider: () async => imageDirectory,
        );
        addTearDown(cache.dispose);
        expect(
          (await weather.getCombinedWeatherForecast(41.5, 14.5)).isSuccess,
          isTrue,
        );
        final beforeImage =
            await cache
                    .getFileStream(base.resolve('/before.png').toString())
                    .firstWhere((event) => event is FileInfo)
                as FileInfo;
        expect(await beforeImage.file.readAsBytes(), png);
        final pending = appClient.get(base.resolve('/pending'));
        await pendingArrived.future.timeout(const Duration(seconds: 10));
        final revocationAt = DateTime.now().toUtc();
        final result = await consent(enable: false);
        // A disabled outcome means the public close settled.
        final closedAt = DateTime.now().toUtc();
        expect(result, isA<Success<CrashReportingUpdate>>());
        expect(
          (result as Success<CrashReportingUpdate>).value.outcome,
          CrashReportingOutcome.disabled,
        );
        releasePending.complete();
        expect((await pending).statusCode, 200);
        expect(await supabase.from('places').select(), isEmpty);
        expect(
          (await supabase.auth.getUser('synthetic-session')).user!.id,
          'synthetic-user',
        );
        expect((await appClient.get(base.resolve('/after'))).statusCode, 200);
        expect(
          (await weather.getCombinedWeatherForecast(41.5, 14.5)).isSuccess,
          isTrue,
        );
        final afterImage =
            await cache
                    .getFileStream(base.resolve('/after.png').toString())
                    .firstWhere((event) => event is FileInfo)
                as FileInfo;
        expect(await afterImage.file.readAsBytes(), png);
        FlutterError.onError!(
          FlutterErrorDetails(exception: UnsupportedError(_private)),
        );
        expect(
          await Sentry.captureMessage(_private),
          const SentryId.empty(),
          reason: 'the explicit post-revocation probe must not be accepted',
        );
        await tester.tap(find.text('Tap'));
        await tester.pump();
        expect(taps, 1);
        // Observe only; the app's revocation already closed the SDK.
        await Future<void>.delayed(_window);
        expect(
          envelopes,
          hasLength(telemetryRequests.length),
          reason: 'every Sentry request must be read before judging events',
        );
        final events = _events(envelopes);
        expect(
          events.any((e) => automatic(e, revocationAt)),
          isTrue,
          reason: 'automatic control must predate the revocation request',
        );
        // Events between revocation and close settlement are not judged; an
        // event without a readable timestamp cannot prove it came earlier.
        expect(
          events.where((e) => _timestamp(e)?.isAfter(closedAt) ?? true),
          isEmpty,
          reason: 'nothing may be acquired after close settled',
        );
        expect(
          envelopes.where((e) => e.contains(_private)),
          isEmpty,
          reason: 'production beforeSend must drop private synthetic text',
        );
        // A saved opt-in must still not initialize again in this OS process.
        expect((await consent(enable: true)).isSuccess, isTrue);
        expect(Sentry.isEnabled, isFalse);
        expect(starts, 1);
        if (crashProbe == 'after') {
          debugPrint('NATIVE_ACCEPTANCE invoking native crash after close');
          await SentryFlutter.nativeCrash();
          fail('native crash probe unexpectedly returned');
        }
        // Leave false for the final, independently launched disabled phase.
        expect((await consent(enable: false)).isSuccess, isTrue);
        expect(
          envelopes.where(
            (envelope) => RegExp(
              r'"type"\s*:\s*"replay_(?:event|recording|video)"',
            ).hasMatch(envelope),
          ),
          isEmpty,
          reason: 'release sampling must produce no new Replay items',
        );
      } else {
        expect(repository.crashReporting, isFalse);
        expect(
          (await appClient.get(base.resolve('/disabled'))).statusCode,
          200,
        );
      }
      if (phase != 'active') {
        // Launched with persisted consent OFF: reporting reaches no transport.
        FlutterError.onError!(
          FlutterErrorDetails(exception: UnsupportedError(_private)),
        );
        expect(
          await Sentry.captureException(StateError(_private)),
          const SentryId.empty(),
        );
        await Future<void>.delayed(_window);
        expect(
          telemetryRequests,
          isEmpty,
          reason: 'consent OFF must send nothing',
        );
      }
      debugPrint(
        'NATIVE_ACCEPTANCE phase=$phase pid=$pid '
        'platform=${Platform.operatingSystem} client=${appClient.runtimeType} '
        'starts=$starts requests=${telemetryRequests.length} '
        'envelopes=${envelopes.length}',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      if (phase == 'disabled') {
        store.close();
        await directory.delete(recursive: true);
      }
    } finally {
      await Sentry.close();
      FlutterError.onError = originalHandler;
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

const _private = 'synthetic-private-acceptance-text';

/// Bounded observation after synthetic emissions that must not be delivered.
const _window = Duration(seconds: 5);

DateTime _millis(DateTime time) => DateTime.fromMillisecondsSinceEpoch(
  time.millisecondsSinceEpoch,
  isUtc: true,
);

/// Decodes `event` items, reading an item header and its payload line by line.
///
/// An event payload that is not a JSON object, or an unreadable envelope or
/// item header, yields an empty event, which has no timestamp and so fails the
/// post-revocation check instead of leaving later items unexamined.
List<Map<String, dynamic>> _events(List<String> envelopes) => [
  for (final envelope in envelopes) ..._envelopeEvents(envelope),
];

List<Map<String, dynamic>> _envelopeEvents(String envelope) {
  final lines = const LineSplitter().convert(envelope);
  if (lines.isEmpty || _json(lines.first) is! Map) return [{}];
  final events = <Map<String, dynamic>>[];
  for (var i = 1; i < lines.length; i += 2) {
    final header = _json(lines[i]);
    if (header is! Map || header['type'] is! String) return [...events, {}];
    if (header['type'] == 'event') {
      final payload = i + 1 < lines.length ? _json(lines[i + 1]) : null;
      events.add(payload is Map<String, dynamic> ? payload : {});
    }
  }
  return events;
}

Object? _json(String line) {
  try {
    return jsonDecode(line);
  } on FormatException {
    return null;
  }
}

DateTime? _timestamp(Map<String, dynamic> event) =>
    switch (event['timestamp']) {
      final String value => DateTime.tryParse(value)?.toUtc(),
      final num seconds => DateTime.fromMicrosecondsSinceEpoch(
        (seconds * 1000000).round(),
        isUtc: true,
      ),
      _ => null,
    };

List<Map<String, dynamic>> _exceptions(Map<String, dynamic> event) => [
  for (final value in (event['exception'] as Map?)?['values'] as List? ?? [])
    if (value is Map<String, dynamic>) value,
];
