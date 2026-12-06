import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/config/bootstrap.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/data/services/objectbox.dart';
import 'package:moliseis/domain/models/theme_brightness.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory documents;
  late String database;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('objectbox_bootstrap_');
    database = p.join(documents.path, 'db_v2-3-0');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => documents.path,
    );
    addTearDown(() async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProvider,
        null,
      );
      await documents.delete(recursive: true);
    });
  });

  test(
    'cold startup opens the documents database and retains settings',
    () async {
      expect(Store.isOpen(database), isFalse);
      final box = await ObjectBox.create();
      addTearDown(box.store.close);
      expect(Store.isOpen(database), isTrue);
      expect(File(p.join(database, 'data.mdb')).existsSync(), isTrue);
      final settings = SettingsRepositoryImpl(
        SettingsLocalDataSource(box.store),
      );
      expect((await settings.initialize()).isSuccess, isTrue);
      expect(
        (await settings.setThemeBrightness(ThemeBrightness.dark)).isSuccess,
        isTrue,
      );

      box.store.close();
      final reopened = await ObjectBox.create();
      addTearDown(reopened.store.close);
      expect(
        reopened.store
            .box<AppSettings>()
            .get(AppSettings.singletonId)
            ?.brightness,
        ThemeBrightness.dark,
      );
    },
  );

  test(
    'startup attaches to another isolate’s store with its own lifetime',
    () async {
      final ready = ReceivePort();
      final original = _startOriginal(database, ready.sendPort);
      final release = await Future.any<SendPort>([
        ready.first.then((message) => message as SendPort),
        original.then<SendPort>(
          (_) => throw StateError(
            'Original Store isolate exited before readiness',
          ),
        ),
      ]).timeout(const Duration(seconds: 5)).whenComplete(ready.close);
      var released = false;
      addTearDown(() async {
        if (!released) release.send(null);
        await original;
      });

      final successor = await ObjectBox.create();
      addTearDown(successor.store.close);
      final settings = SettingsRepositoryImpl(
        SettingsLocalDataSource(successor.store),
      );
      expect((await settings.initialize()).isSuccess, isTrue);
      expect(settings.themeBrightness, ThemeBrightness.dark);
      expect(await ObjectBox.create(), same(successor));

      release.send(null);
      released = true;
      await original;
      expect(
        (await settings.setThemeBrightness(ThemeBrightness.light)).isSuccess,
        isTrue,
      );
      expect(settings.themeBrightness, ThemeBrightness.light);
      successor.store.close();
      expect(Store.isOpen(database), isFalse);
    },
  );

  test(
    'a Store closed after the open check reports a missing attachment',
    () async {
      final original = await openStore(directory: database);
      addTearDown(original.close);
      expect(Store.isOpen(database), isTrue);
      original.close();
      expect(Store.isOpen(database), isFalse);

      expect(
        () => Store.attach(getObjectBoxModel(), database).close(),
        throwsA(
          isA<ObjectBoxException>()
              .having((error) => error.runtimeType, 'type', ObjectBoxException)
              .having(
                (error) => error.message,
                'message',
                'could not attach to the store at given path - '
                    'please ensure it was opened before',
              ),
        ),
      );
    },
  );

  test(
    'unrelated Store opening failure reaches the bootstrap error path',
    () async {
      await File(database).writeAsString('A file occupies the database path.');
      Object? failure;
      await bootstrapApplication(
        createSettings: () async {
          final box = await ObjectBox.create();
          addTearDown(box.store.close);
          return SettingsRepositoryImpl(SettingsLocalDataSource(box.store));
        },
        onLocalFailure: (error, _) => failure = error,
        onSettingsInitialized: (_) =>
            fail('Settings initialized after the storage failure'),
        initializeTelemetry: (_) async =>
            fail('Telemetry started after the storage failure'),
        runApplication: (_, {required reportingEnabled}) async =>
            fail('The app started after the storage failure'),
      );
      expect(failure, isA<ObjectBoxException>());
      expect(Store.isOpen(database), isFalse);
    },
  );
}

Future<void> _startOriginal(String directory, SendPort ready) =>
    Isolate.run(() => _openOriginal(directory, ready));

/// Holds the first Store open until the test explicitly releases it.
Future<void> _openOriginal(String directory, SendPort ready) async {
  final store = await openStore(directory: directory);
  final release = ReceivePort();
  try {
    store.box<AppSettings>().put(AppSettings(brightness: ThemeBrightness.dark));
    ready.send(release.sendPort);
    await release.first;
  } finally {
    release.close();
    store.close();
  }
}
