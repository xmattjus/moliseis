import 'dart:async';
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
      const timeout = Duration(seconds: 5);
      final ready = Completer<bool>();
      final exited = Completer<void>();
      Isolate? original;
      SendPort? release;
      RemoteError? workerFailure;
      // Use one port so the exit message follows any startup error.
      final events = RawReceivePort((Object? message) {
        switch (message) {
          case SendPort():
            release = message;
          case true:
            ready.complete(true);
          case [final String error, final String stack]:
            workerFailure = RemoteError(error, stack);
          case null:
            if (!ready.isCompleted) ready.complete(false);
            exited.complete();
        }
      });
      addTearDown(events.close);

      void checkWorkerFailure() {
        final failure = workerFailure;
        if (failure == null) return;
        workerFailure = null;
        Error.throwWithStackTrace(failure, failure.stackTrace);
      }

      Future<bool> stopWorker() async {
        final worker = original;
        original = null;
        if (worker == null) return true;
        final port = release;
        if (!exited.isCompleted && port != null) {
          port.send(null);
          await exited.future.timeout(timeout, onTimeout: () {});
        }
        final exitedGracefully = exited.isCompleted;
        if (!exitedGracefully) {
          worker.kill(priority: Isolate.immediate);
          await exited.future.timeout(timeout);
        }
        checkWorkerFailure();
        return exitedGracefully;
      }

      addTearDown(stopWorker);
      original = await Isolate.spawn(
        _openOriginal,
        (database, events.sendPort),
        onError: events.sendPort,
        onExit: events.sendPort,
      );
      if (!await ready.future.timeout(timeout)) {
        checkWorkerFailure();
        throw StateError('Original Store isolate exited before readiness');
      }

      expect(Store.isOpen(database), isTrue);
      final successor = await ObjectBox.create();
      addTearDown(successor.store.close);
      final settings = SettingsRepositoryImpl(
        SettingsLocalDataSource(successor.store),
      );
      expect((await settings.initialize()).isSuccess, isTrue);
      expect(settings.themeBrightness, ThemeBrightness.dark);
      expect(await ObjectBox.create(), same(successor));

      expect(await stopWorker(), isTrue, reason: 'Graceful Store release');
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

/// Holds the first Store open until the test explicitly releases it.
Future<void> _openOriginal((String, SendPort) request) async {
  final (directory, events) = request;
  final release = ReceivePort();
  Store? store;
  try {
    // Cleanup can queue a graceful release while the Store is opening.
    events.send(release.sendPort);
    store = await openStore(directory: directory);
    store.box<AppSettings>().put(AppSettings(brightness: ThemeBrightness.dark));
    events.send(true);
    await release.first;
  } finally {
    release.close();
    store?.close();
  }
}
