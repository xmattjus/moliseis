// Test readability benefits from redundant argument values.
// ignore_for_file: avoid_redundant_argument_values

import 'dart:core' as core;
import 'dart:core';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/domain/models/content_sort.dart';
import 'package:moliseis/domain/models/theme_brightness.dart';
import 'package:moliseis/domain/models/theme_type.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';

import '../../support/mock_logger.dart';
import '../../support/objectbox_test_store.dart';

void main() {
  group('SettingsLocalDataSource', () {
    late TestObjectBoxEnvironment objectBoxEnvironment;
    late SettingsLocalDataSource dataSource;
    late Box<AppSettings> settingsBox;
    late MockLogger logger;

    setUp(() async {
      objectBoxEnvironment = await TestObjectBoxEnvironment.create();
      settingsBox = objectBoxEnvironment.store.box<AppSettings>();
      logger = MockLogger();
      dataSource = SettingsLocalDataSource(
        objectBoxEnvironment.store,
        logger: logger,
      );
    });

    tearDown(() async {
      await objectBoxEnvironment.dispose();
    });

    test('load returns default settings when no entity is stored', () async {
      final result = await dataSource.load();

      expect(result, isA<Success<AppSettings>>());
      final settings = (result as Success<AppSettings>).value;
      expect(settings.id, AppSettings.singletonId);
      expect(settings.type, ThemeType.system);
      expect(settings.brightness, ThemeBrightness.system);
      expect(settings.contentSort, ContentSort.byName);
      expect(settings.crashReporting, isFalse);
      expect(objectBoxEnvironment.store.box<AppSettings>().get(1), isNull);
      expect(settings.contentSyncCursorAt, isNull);
    });

    test('load always reads the singleton id record', () async {
      final nonSingletonSettings = AppSettings(
        type: ThemeType.app,
        brightness: ThemeBrightness.dark,
        contentSort: ContentSort.byDate,
        crashReporting: false,
      )..id = 999;

      final singletonSettings = AppSettings(
        type: ThemeType.system,
        brightness: ThemeBrightness.light,
        contentSort: ContentSort.byName,
        crashReporting: true,
      );

      settingsBox
        ..put(nonSingletonSettings)
        ..put(singletonSettings);

      final result = await dataSource.load();

      expect(result, isA<Success<AppSettings>>());
      final loadedSettings = (result as Success<AppSettings>).value;
      expect(loadedSettings.id, AppSettings.singletonId);
      expect(loadedSettings.type, ThemeType.system);
      expect(loadedSettings.brightness, ThemeBrightness.light);
      expect(loadedSettings.contentSort, ContentSort.byName);
      expect(loadedSettings.crashReporting, isTrue);
    });

    test('failed atomic update preserves the stored singleton', () async {
      await dataSource.save(AppSettings(crashReporting: false));
      final result = await dataSource.update(
        (_) => throw const FormatException('Rejected change'),
      );
      expect(result, isA<Error<void>>());
      final loaded = (await dataSource.load()).getOrNull()!;
      expect(loaded.crashReporting, isFalse);
      expect(loaded.type, ThemeType.system);
      expect(logger.eventsOfType<SyncFailure>(), isEmpty);
    });

    test(
      'update catch retains original exception and stack, cursor and consent',
      () async {
        final cursor = DateTime.utc(2026, 10, 1);
        await dataSource.save(
          AppSettings(crashReporting: false, contentSyncCursorAt: cursor),
        );
        const error = FormatException('private settings payload');
        final stack = StackTrace.fromString('original settings stack');
        final result = await dataSource.update((_) {
          core.Error.throwWithStackTrace(error, stack);
        }, reportSyncFailure: true);
        expect((result as Error<void>).error, same(error));
        final stored = (await dataSource.load()).getOrNull()!;
        expect(stored.contentSyncCursorAt?.toUtc(), cursor);
        expect(stored.crashReporting, isFalse);
        final call = logger.firstCallOfType<SyncFailure>()!;
        expect(call.error, same(error));
        expect(call.stackTrace.toString(), stack.toString());
        expect(logger.eventsOfType<SyncFailure>(), hasLength(1));
      },
    );

    test('save persists settings in the singleton slot', () async {
      final updatedSettings = AppSettings(
        type: ThemeType.app,
        brightness: ThemeBrightness.dark,
        contentSort: ContentSort.byDate,
        crashReporting: false,
      );

      final saveResult = await dataSource.save(updatedSettings);
      final loadResult = await dataSource.load();

      expect(saveResult, isA<Success<void>>());
      expect(loadResult, isA<Success<AppSettings>>());

      final loadedSettings = (loadResult as Success<AppSettings>).value;
      expect(loadedSettings.id, AppSettings.singletonId);
      expect(loadedSettings.type, ThemeType.app);
      expect(loadedSettings.brightness, ThemeBrightness.dark);
      expect(loadedSettings.contentSort, ContentSort.byDate);
      expect(loadedSettings.crashReporting, isFalse);
    });
  });
}
