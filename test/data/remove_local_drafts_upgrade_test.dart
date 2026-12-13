import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:moliseis/config/bootstrap.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/data-sources/city_entity.dart';
import 'package:moliseis/data/data-sources/event_entity.dart';
import 'package:moliseis/data/data-sources/place_entity.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/data/services/legacy_submission_staging_cleanup.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/generated/objectbox.g.dart' show Store, openStore;
import 'package:moliseis/main.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../support/command_test_support.dart';
import '../support/fake_repositories.dart';
import '../support/mock_gotrue_client.dart';
import '../support/mock_logger.dart';
import '../support/objectbox_test_store.dart';
import '../support/sync_harness.dart';

const _fixture = 'test/fixtures/objectbox/pre_remove_local_drafts';
const _removed = {
  'ContentSubmissionDraftEntity': '20:8436787422671765122',
  'ContentSubmissionStagedAssetEntity': '21:4363184663950376915',
  'AdminSubmissionDraftEntity': '22:3156647948473703965',
  'AdminSubmissionStagedAssetEntity': '23:9022804856010631971',
};

void main() {
  test('only the four legacy ObjectBox identities are retired', () {
    final before = _model('$_fixture/objectbox-model.json');
    final after = _model('lib/generated/objectbox-model.json');
    final entities = _entities(before);
    for (final entity in entities) {
      final name = entity['name'];
      if (_removed.containsKey(name)) expect(entity['id'], _removed[name]);
    }
    expect(_entities(after), [
      for (final entity in entities)
        if (!_removed.containsKey(entity['name'])) entity,
    ]);
    expect(
      after['retiredEntityUids'],
      unorderedEquals([
        ...(before['retiredEntityUids']! as List<Object?>),
        for (final id in _removed.values) _uid(id),
      ]),
    );
    final retiredProperties = <int>[];
    for (final entity in entities) {
      if (!_removed.containsKey(entity['name'])) continue;
      for (final property
          in (entity['properties']! as List<Object?>)
              .cast<Map<String, Object?>>()) {
        retiredProperties.add(_uid(property['id']! as String));
      }
    }
    expect(
      after['retiredPropertyUids'],
      unorderedEquals([
        ...(before['retiredPropertyUids']! as List<Object?>),
        ...retiredProperties,
      ]),
    );
    // ObjectBox 5.3.2 removeEntity retires entity and property UIDs.
    // The full survivor comparison above includes their index definitions.
    for (final name in [
      'lastEntityId',
      'lastIndexId',
      'lastRelationId',
      'lastSequenceId',
      'retiredIndexUids',
      'retiredRelationUids',
      'modelVersion',
      'modelVersionParserMinimum',
    ]) {
      expect(after[name], before[name], reason: name);
    }
  });

  testOwnerUI('startup upgrades the fixture and starts Home without sending', (
    tester,
  ) async {
    final logger = MockLogger();
    final support = Directory.systemTemp.createTempSync(
      'molise_upgrade_support_',
    );
    addTearDown(() => support.deleteSync(recursive: true));
    _copySupportFixture(support);
    final public = _stage(support, 'content_submission');
    final admin = _stage(support, 'admin_submission');
    final sibling = File(p.join(support.path, 'content_submission', 'keep.txt'))
      ..writeAsStringSync('keep');
    expect(public.listSync(recursive: true).whereType<File>(), hasLength(1));
    expect(admin.listSync(recursive: true).whereType<File>(), hasLength(1));

    final content = FakeContentSubmissionRepository();
    final adminSubmission = FakeAdminContentSubmissionRepository();
    final auth = ControllableAdminAuth();
    final sync = SyncHarness(gated: false);
    addTearDown(auth.dispose);
    addTearDown(sync.viewModel.dispose);
    var starts = 0;
    await tester.runAsync(() async {
      final env = await TestObjectBoxEnvironment.create(
        previousStoreGzipPath: '$_fixture/data.mdb.gz',
      );
      addTearDown(env.dispose);
      Future<void> start(Store store) => bootstrapApplication(
        createSettings: () async => SettingsRepositoryImpl(
          SettingsLocalDataSource(store, logger: logger),
        ),
        cleanupLegacyStaging: () => cleanupLegacySubmissionStaging(
          logger: logger,
          getSupportDirectory: () async => support,
        ),
        onLocalFailure: (error, _) => fail('The previous store could not open'),
        onSettingsInitialized: (result) => expect(result.isSuccess, isTrue),
        initializeTelemetry: (_) async => fail('The fixture has consent off'),
        runApplication: (_, {required reportingEnabled}) async {
          expect(reportingEnabled, isFalse);
          expect(public.existsSync(), isFalse);
          expect(admin.existsSync(), isFalse);
          starts++;
        },
      );
      await start(env.store);
      final settings = env.store.box<AppSettings>().get(1)!;
      expect(settings.lastSyncedAt?.toUtc(), DateTime.utc(2026, 10, 21));
      expect(settings.contentSyncCursorAt?.toUtc(), DateTime.utc(2026, 10, 20));
      final city = env.store.box<CityEntity>().getAll().single;
      final event = env.store.box<EventEntity>().getAll().single;
      final place = env.store.box<PlaceEntity>().getAll().single;
      expect((city.remoteId, city.name), (71, 'Fixture city'));
      expect(
        (event.remoteId, event.name, event.allDay),
        (72, 'Fixture event', true),
      );
      expect((place.remoteId, place.name), (73, 'Fixture place'));
      expect(event.city.targetId, city.remoteId);
      expect(place.city.targetId, city.remoteId);
      env.close();
      final reopened = await openStore(directory: env.directory.path);
      try {
        await start(reopened);
        expect(reopened.box<CityEntity>().getAll().single.remoteId, 71);
      } finally {
        reopened.close();
      }
    });
    expect(starts, 2);
    expect(sibling.readAsStringSync(), 'keep');
    expect(
      logger.eventsOfType<LegacySubmissionStagingCleanupFailed>(),
      isEmpty,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...buildSyncProviders(sync, auth: auth),
          Provider<AdminContentSubmissionRepository>.value(
            value: adminSubmission,
          ),
          Provider<ContentSubmissionRepository>.value(value: content),
          Provider<GuestIdentityRepository>.value(
            value: FakeGuestIdentityRepository(),
          ),
        ],
        child: const MoliseIsApp(),
      ),
    );
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(ExploreScreen)));
    unawaited(router.push<void>(RoutePaths.contentSubmission));
    await tester.pumpAndSettle();
    final vm = tester
        .widget<ContentSubmissionScreen>(find.byType(ContentSubmissionScreen))
        .viewModel;
    expect(vm.state.name, isNull);
    expect(vm.assets, isEmpty);
    expect(
      vm.state.clientSubmissionId,
      isNot('1fdbfe1e-a1b2-4b23-9b42-111111111111'),
    );
    expect(vm.state.boundIdentity, isNull);
    expect(content.uploadedImages, isEmpty);
    expect(content.submittedClientSubmissionIds, isEmpty);
    expect(adminSubmission.createInputs, isEmpty);
    expect(adminSubmission.updateInputs, isEmpty);
    expect(adminSubmission.addAssetCalls, isEmpty);
  });

  test('does not traverse parent, staged-root or nested links', () async {
    final support = Directory.systemTemp.createTempSync(
      'molise_cleanup_links_',
    );
    final outside = Directory.systemTemp.createTempSync('molise_outside_');
    addTearDown(() => support.deleteSync(recursive: true));
    addTearDown(() => outside.deleteSync(recursive: true));
    final outsideStage = _stage(outside, 'content_submission')
      ..createSync(recursive: true);
    final marker = File(p.join(outsideStage.path, 'untouched'))
      ..writeAsStringSync('outside');
    final parent = Link(p.join(support.path, 'content_submission'))
      ..createSync(outsideStage.parent.path);
    final rootLink = Link(_stage(support, 'admin_submission').path);
    Directory(p.dirname(rootLink.path)).createSync();
    rootLink.createSync(outsideStage.path);

    final logger = MockLogger();
    Future<void> clean() => cleanupLegacySubmissionStaging(
      logger: logger,
      getSupportDirectory: () async => support,
    );
    await clean();
    expect(parent.existsSync(), isTrue);
    expect(rootLink.existsSync(), isFalse);
    expect(marker.readAsStringSync(), 'outside');

    final admin = _stage(support, 'admin_submission')..createSync();
    Link(p.join(admin.path, 'nested')).createSync(outsideStage.path);
    File(p.join(admin.path, 'staged')).writeAsStringSync('staged');
    await clean();
    await clean();
    expect(admin.existsSync(), isFalse);
    expect(parent.existsSync(), isTrue);
    expect(marker.readAsStringSync(), 'outside');
  });

  test(
    'a partial delete leaves normal startup usable and retries later',
    () async {
      final support = Directory.systemTemp.createTempSync(
        'molise_cleanup_partial_',
      );
      addTearDown(() => support.deleteSync(recursive: true));
      final public = _stage(support, 'content_submission')
        ..createSync(recursive: true);
      final admin = _stage(support, 'admin_submission')
        ..createSync(recursive: true);
      final deleted = File(p.join(public.path, 'first'))
        ..writeAsStringSync('one');
      final remains = File(p.join(public.path, 'second'))
        ..writeAsStringSync('two');
      final logger = MockLogger();

      var starts = 0;
      Future<void> start({Future<void> Function(Directory)? deleteDirectory}) =>
          bootstrapApplication(
            createSettings: () async => FakeSettingsRepository(),
            cleanupLegacyStaging: () => cleanupLegacySubmissionStaging(
              logger: logger,
              getSupportDirectory: () async => support,
              deleteDirectory: deleteDirectory,
            ),
            onLocalFailure: (error, _) =>
                fail('Startup failed: ${error.runtimeType}'),
            onSettingsInitialized: (result) => expect(result.isSuccess, isTrue),
            initializeTelemetry: (_) async => fail('Test consent is off'),
            runApplication: (_, {required reportingEnabled}) async {
              starts++;
            },
          );

      await start(
        deleteDirectory: (directory) async {
          if (directory.path == public.path) {
            await deleted.delete();
            throw FileSystemException(
              'synthetic failure',
              directory.path,
              const OSError('denied', 13),
            );
          }
          await directory.delete(recursive: true);
        },
      );
      expect(starts, 1);
      expect(deleted.existsSync(), isFalse);
      expect(remains.existsSync(), isTrue);
      expect(admin.existsSync(), isFalse);
      final log = logger
          .firstCallOfType<LegacySubmissionStagingCleanupFailed>()!;
      expect(log.event.data.toString(), isNot(contains(support.path)));
      expect(log.error, isNull);

      await start();
      expect(starts, 2);
      expect(public.existsSync(), isFalse);
      expect(
        logger.eventsOfType<LegacySubmissionStagingCleanupFailed>(),
        hasLength(1),
      );
    },
  );
}

Map<String, Object?> _model(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, Object?>;

List<Map<String, Object?>> _entities(Map<String, Object?> model) =>
    (model['entities']! as List<Object?>).cast<Map<String, Object?>>();

int _uid(String id) => int.parse(id.split(':').last);

Directory _stage(Directory support, String name) =>
    Directory(p.join(support.path, name, 'staged'));

void _copySupportFixture(Directory destination) {
  final seed = Directory('$_fixture/application-support');
  for (final source in seed.listSync(recursive: true).whereType<File>()) {
    final output = File(
      p.join(destination.path, p.relative(source.path, from: seed.path)),
    );
    output.parent.createSync(recursive: true);
    source.copySync(output.path);
  }
}
