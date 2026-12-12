import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/data-sources/app_settings.dart';
import 'package:moliseis/data/data-sources/city_entity.dart';
import 'package:moliseis/data/data-sources/event_entity.dart';
import 'package:moliseis/data/data-sources/place_entity.dart';

import '../support/objectbox_test_store.dart';

void main() {
  test('Admin addition preserved UIDs except old diagnostics consent', () {
    final before =
        jsonDecode(
              File(
                'test/fixtures/objectbox/pre_admin_draft/objectbox-model.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final after =
        jsonDecode(
              File(
                'test/fixtures/objectbox/pre_remove_local_drafts/objectbox-model.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final oldEntities = (before['entities'] as List)
        .cast<Map<String, dynamic>>();
    final newEntities = (after['entities'] as List)
        .cast<Map<String, dynamic>>();
    for (final (index, oldEntity) in oldEntities.indexed) {
      final newEntity = newEntities[index];
      if (oldEntity['name'] == 'ContentSubmissionDraftEntity') {
        // Lazy guest identity adds only the nullable draft binding.
        final newProperties = (newEntity['properties'] as List)
            .cast<Map<String, dynamic>>();
        final binding = newProperties.last;
        expect(binding['name'], 'boundIdentity');
        expect(newEntity, {
          ...oldEntity,
          'lastPropertyId': binding['id'],
          'properties': [...oldEntity['properties'] as List, binding],
        });
        continue;
      }
      if (oldEntity['name'] != 'AppSettings') {
        expect(newEntity, oldEntity);
        continue;
      }
      final oldProperties = (oldEntity['properties'] as List)
          .cast<Map<String, dynamic>>();
      final newProperties = (newEntity['properties'] as List)
          .cast<Map<String, dynamic>>();
      final oldConsent = oldProperties.singleWhere(
        (property) => property['name'] == 'crashReporting',
      );
      final newConsent = newProperties.singleWhere(
        (property) => property['name'] == 'diagnosticsConsent',
      );
      expect(newConsent['id'], newEntity['lastPropertyId']);
      expect(newConsent['id'], isNot(oldConsent['id']));
      expect(newEntity, {
        ...oldEntity,
        'lastPropertyId': newConsent['id'],
        'properties': [
          ...oldProperties.where((property) => property != oldConsent),
          newConsent,
        ],
      });
      expect(
        (after['retiredPropertyUids'] as List).map((uid) => uid.toString()),
        [
          ...(before['retiredPropertyUids'] as List).map(
            (uid) => uid.toString(),
          ),
          (oldConsent['id'] as String).split(':').last,
        ],
      );
    }
    expect(
      newEntities.skip(oldEntities.length).map((entity) => entity['name']),
      ['AdminSubmissionDraftEntity', 'AdminSubmissionStagedAssetEntity'],
    );
    for (final key in [
      'retiredEntityUids',
      'retiredIndexUids',
      'retiredRelationUids',
      'lastRelationId',
      'lastSequenceId',
      'modelVersion',
      'modelVersionParserMinimum',
    ]) {
      expect(after[key], before[key], reason: key);
    }
  });
  test(
    'populated pre-Admin store preserves existing settings and content',
    () async {
      final env = await TestObjectBoxEnvironment.create(
        previousStoreGzipPath:
            'test/fixtures/objectbox/pre_admin_draft/data.mdb.gz',
      );
      addTearDown(env.dispose);
      final settings = env.store.box<AppSettings>().get(1)!;
      expect(settings.crashReporting, isFalse);
      expect(settings.contentSyncCursorAt?.toUtc(), DateTime.utc(2026, 10, 20));
      expect(settings.lastSyncedAt?.toUtc(), DateTime.utc(2026, 10, 21));
      final city = env.store.box<CityEntity>().getAll().single;
      expect(city.remoteId, 71);
      expect(city.name, 'Fixture city');
      final event = env.store.box<EventEntity>().getAll().single;
      expect(event.remoteId, 72);
      expect(event.name, 'Fixture event');
      expect(event.allDay, isTrue);
      expect(event.city.targetId, city.remoteId);
      final place = env.store.box<PlaceEntity>().getAll().single;
      expect(place.remoteId, 73);
      expect(place.name, 'Fixture place');
      expect(place.city.targetId, city.remoteId);
    },
  );
}
