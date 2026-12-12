import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/data-sources/event_entity.dart';
import 'package:moliseis/data/mappers/event_entity_mapper.dart';

import '../support/objectbox_test_store.dart';

void main() {
  test(
    'preserves the saved event when writing all-day mode on an old store',
    () async {
      final env = await TestObjectBoxEnvironment.create(
        previousStoreGzipPath:
            'test/fixtures/objectbox/pre_all_day/data.mdb.gz',
      );
      addTearDown(env.dispose);
      final eventBox = env.store.box<EventEntity>();
      final previous = eventBox.get(71)!;
      expect(previous.allDay, isFalse);
      expect(previous.isSaved, isTrue);
      expect(previous.startDate?.toUtc(), DateTime.utc(2026, 10, 11, 22));
      expect(previous.toModel().allDay, isFalse);
      eventBox.put(previous.copyWith(allDay: true));
      expect(eventBox.get(71)!.allDay, isTrue);
      expect(eventBox.get(71)!.isSaved, isTrue);
    },
  );
}
