import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/config/android_diagnostics_consent.dart';
import 'package:moliseis/config/bootstrap.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';

import '../support/fake_repositories.dart';
import '../support/settings_local_data_source.dart';

const _channel = MethodChannel(
  'it.benitomatteobercini.moliseis/diagnostics_consent',
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_channel, null);
  });
  for (final consent in [true, false, null]) {
    test(
      'bootstrap resolves consent=$consent before telemetry or normal work',
      () async {
        final source = FakeSettingsLocalDataSource(
          loadResult: consent == null
              ? null
              : Result.success(AppSettings(crashReporting: consent)),
        );
        final repository = SettingsRepositoryImpl(source);
        final order = <String>[];
        await bootstrapApplication(
          createSettings: () async {
            order.add('local-store');
            return repository;
          },
          onLocalFailure: (_, _) => fail('unexpected local failure'),
          onSettingsInitialized: (result) {
            expect(result.isSuccess, isTrue);
            order.add('settings');
          },
          initializeTelemetry: (runner) async {
            order.add('telemetry');
            await runner();
          },
          runApplication: (settings, {required reportingEnabled}) async {
            expect(settings, same(repository));
            expect(reportingEnabled, consent ?? false);
            order.add('application');
          },
        );
        expect(order, [
          'local-store',
          'settings',
          if (consent ?? false) 'telemetry',
          'application',
        ]);
      },
    );
  }

  test(
    'unreadable settings preserve defaults but fail closed for telemetry',
    () async {
      final error = TestException('unreadable');
      final repository = SettingsRepositoryImpl(
        FakeSettingsLocalDataSource(loadResult: Result.error(error)),
      );
      var runs = 0;
      await bootstrapApplication(
        createSettings: () async => repository,
        onLocalFailure: (_, _) => fail('unexpected local failure'),
        onSettingsInitialized: (result) => expect(
          result,
          isA<Error<void>>().having(
            (value) => value.error,
            'original failure',
            same(error),
          ),
        ),
        initializeTelemetry: (_) async => fail('must not initialize telemetry'),
        runApplication: (settings, {required reportingEnabled}) async {
          runs++;
          expect(settings.crashReporting, isFalse);
          expect(reportingEnabled, isFalse);
        },
      );
      expect(runs, 1);
    },
  );

  test(
    'ObjectBox creation failure takes only the existing local-error branch',
    () async {
      final error = StateError('store cannot open');
      final failures = <Object>[];
      final latch = _FakeProcessLatch();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(_channel, latch.handle);
      await bootstrapApplication(
        createSettings: () async => throw error,
        onLocalFailure: (failure, stack) {
          failures.add(failure);
          expect(stack, isNotNull);
        },
        onSettingsInitialized: (_) => fail('no settings were created'),
        initializeTelemetry: (_) async => fail('must not initialize telemetry'),
        runApplication: (_, {required reportingEnabled}) async =>
            fail('must not run normal startup'),
      );
      expect(failures, [same(error)]);
      expect(latch.decisions, isEmpty);
    },
  );

  test('saved enable activates only when a new bootstrap reads it', () async {
    final source = FakeSettingsLocalDataSource(
      loadResult: Result.success(AppSettings(crashReporting: false)),
    );
    var telemetryStarts = 0;
    final reportingStates = <bool>[];
    late SettingsRepositoryImpl first;
    await bootstrapApplication(
      createSettings: () async => first = SettingsRepositoryImpl(source),
      onLocalFailure: (_, _) => fail('unexpected local failure'),
      onSettingsInitialized: (_) {},
      initializeTelemetry: (runner) async {
        telemetryStarts++;
        await runner();
      },
      runApplication: (_, {required reportingEnabled}) async =>
          reportingStates.add(reportingEnabled),
    );
    expect(telemetryStarts, 0);
    await first.setCrashReporting(enable: true);
    expect(telemetryStarts, 0);
    await bootstrapApplication(
      createSettings: () async => SettingsRepositoryImpl(source),
      onLocalFailure: (_, _) => fail('unexpected local failure'),
      onSettingsInitialized: (_) {},
      initializeTelemetry: (runner) async {
        telemetryStarts++;
        await runner();
      },
      runApplication: (_, {required reportingEnabled}) async =>
          reportingStates.add(reportingEnabled),
    );
    expect(telemetryStarts, 1);
    expect(reportingStates, [false, true]);
  });

  test(
    'normal startup failures do not become local-store failures or reruns',
    () async {
      final error = StateError('normal startup failed');
      var runs = 0;
      await expectLater(
        bootstrapApplication(
          createSettings: () async =>
              FakeSettingsRepository(crashReporting: true),
          onLocalFailure: (_, _) =>
              fail('normal failure must not be reclassified'),
          onSettingsInitialized: (_) {},
          initializeTelemetry: (runner) async => await runner(),
          runApplication: (_, {required reportingEnabled}) async {
            runs++;
            throw error;
          },
        ),
        throwsA(same(error)),
      );
      expect(runs, 1);
    },
  );

  group('Android process latch', () {
    late _FakeProcessLatch latch;

    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      latch = _FakeProcessLatch();
      messenger.setMockMethodCallHandler(_channel, latch.handle);
    });

    test('OFF denies runtime opt-in and same-process replacement', () async {
      final source = FakeSettingsLocalDataSource();
      final first = await _boot(source, expectedEnabled: false);
      expect((await first(enable: true)).isSuccess, isTrue);
      expect(first.state, CrashReportingState.inactive);
      await _boot(source, expectedEnabled: false);
      expect(latch.decisions, [false, true]);
    });

    test('trusted ON authorizes a fresh process and replacement', () async {
      final source = FakeSettingsLocalDataSource(
        loadResult: Result.success(AppSettings(crashReporting: true)),
      );
      await _boot(source, expectedEnabled: true);
      await _boot(source, expectedEnabled: true);
      expect(latch.decisions, [true, true]);
    });

    for (final (retireFails, saveOn, expectedEnabled) in [
      (true, false, false),
      (false, true, false),
      (true, true, true),
    ]) {
      test('after OFF, retire failure=$retireFails and ON saved=$saveOn '
          'gives replacement eligibility=$expectedEnabled', () async {
        latch.retireFails = retireFails;
        final source = FakeSettingsLocalDataSource(
          loadResult: Result.success(AppSettings(crashReporting: true)),
        );
        final first = await _boot(source, expectedEnabled: true);
        expect(
          (await first(enable: false)).getOrNull()?.outcome,
          CrashReportingOutcome.disabled,
        );
        expect(latch.retireCalls, 1);
        expect(source.loadResult.getOrNull()?.crashReporting, isFalse);
        if (saveOn) expect((await first(enable: true)).isSuccess, isTrue);
        await _boot(source, expectedEnabled: expectedEnabled);
        expect(latch.decisions, [true, saveOn]);
        expect(latch.allowed, expectedEnabled);
      });
    }

    for (final delivered in [true, false]) {
      test('failed settings read sends false, delivered=$delivered', () async {
        var replyAttempts = 0;
        messenger.setMockMethodCallHandler(_channel, (call) async {
          replyAttempts++;
          expect(call.method, 'decide');
          expect(call.arguments, isFalse);
          if (!delivered) throw MissingPluginException();
          return await latch.handle(call);
        });
        final source = FakeSettingsLocalDataSource(
          loadResult: Result.error(TestException('read failed')),
        );
        final first = await _boot(source, expectedEnabled: false);
        expect(replyAttempts, 1);
        expect(latch.allowed, delivered ? isFalse : isNull);
        expect((await first(enable: true)).isSuccess, isTrue);
        messenger.setMockMethodCallHandler(_channel, latch.handle);
        await _boot(source, expectedEnabled: !delivered);
        expect(latch.decisions, [if (delivered) false, true]);
      });
    }

    for (final failure in [
      'missing',
      'throws',
      'null',
      'wrong type',
      'timeout',
    ]) {
      testWidgets('$failure decision fails closed and starts the app', (
        tester,
      ) async {
        final lateReply = Completer<Object?>();
        final handler = failure == 'missing'
            ? null
            : (_) async => switch (failure) {
                'throws' => throw PlatformException(code: 'unavailable'),
                'wrong type' => 'true',
                'timeout' => lateReply.future,
                _ => null,
              };
        messenger.setMockMethodCallHandler(_channel, handler);
        final boot = _boot(
          FakeSettingsLocalDataSource(
            loadResult: Result.success(AppSettings(crashReporting: true)),
          ),
          expectedEnabled: false,
        );
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        final operation = await boot;
        expect(operation.preference, isTrue);
        if (failure == 'timeout') {
          lateReply.complete(true);
          await tester.pump();
          expect(operation.state, CrashReportingState.inactive);
        }
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });

  test('non-Android uses persisted consent without channel calls', () async {
    final latch = _FakeProcessLatch();
    messenger.setMockMethodCallHandler(_channel, latch.handle);
    for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
      debugDefaultTargetPlatformOverride = platform;
      final operation = await _boot(
        FakeSettingsLocalDataSource(
          loadResult: Result.success(AppSettings(crashReporting: true)),
        ),
        expectedEnabled: true,
      );
      await operation(enable: false);
    }
    expect(latch.decisions, isEmpty);
    expect(latch.retireCalls, 0);
  });
}

Future<SetCrashReportingUseCase> _boot(
  FakeSettingsLocalDataSource source, {
  required bool expectedEnabled,
}) async {
  var starts = 0;
  late SetCrashReportingUseCase operation;
  await bootstrapApplication(
    createSettings: () async => SettingsRepositoryImpl(source),
    onLocalFailure: (_, _) => fail('unexpected local failure'),
    onSettingsInitialized: (_) {},
    initializeTelemetry: (runner) async {
      starts++;
      await runner();
    },
    runApplication: (settings, {required reportingEnabled}) async {
      expectSync(reportingEnabled, expectedEnabled);
      operation = SetCrashReportingUseCase(
        settingsRepository: settings,
        sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
        initiallyEnabled: reportingEnabled,
        closeSentry: () async {},
        retireDiagnosticsConsent: retireAndroidDiagnosticsConsent,
      );
    },
  );
  expectSync(starts, expectedEnabled ? 1 : 0);
  return operation;
}

class _FakeProcessLatch {
  bool? allowed;
  bool retireFails = false;
  int retireCalls = 0;
  final decisions = <bool>[];

  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'retire') {
      retireCalls++;
      if (retireFails) throw PlatformException(code: 'unavailable');
      allowed = false;
      return null;
    }
    expect(call.method, 'decide');
    final storedOn = call.arguments as bool;
    decisions.add(storedOn);
    return allowed = storedOn && allowed != false;
  }
}
