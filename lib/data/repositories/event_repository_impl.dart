import 'package:moliseis/data/core/base_sync_repository.dart';
import 'package:moliseis/data/core/fetch_paginated_sync_dtos.dart';
import 'package:moliseis/data/core/object_box_conditions.dart';
import 'package:moliseis/data/data-sources/event_entity.dart';
import 'package:moliseis/data/dtos/event_dto.dart';
import 'package:moliseis/data/mappers/mappers.dart';
import 'package:moliseis/data/services/objectbox.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_sort.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/repositories/event_repository.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class EventRepositoryImpl extends BaseSyncRepository<EventDto, EventEntity>
    implements EventRepository {
  EventRepositoryImpl({
    required Logger logger,
    required Supabase supabaseI,
    required ObjectBox objectBoxI,
    DateTime Function()? nowUtc,
  }) : _supabase = supabaseI,
       _box = objectBoxI.store.box<EventEntity>(),
       _nowUtc = nowUtc ?? DateTime.now,
       super(logger);

  final Supabase _supabase;
  final Box<EventEntity> _box;
  final DateTime Function() _nowUtc;
  final EventTimePolicy _eventTimePolicy = EventTimePolicy();

  DateTime get _currentUtc => _nowUtc().toUtc();

  @override
  String get tableName => 'events';

  @override
  String get entityName => 'event';

  @override
  Future<List<EventDto>> fetchRemote({DateTime? modifiedAtOrAfter}) =>
      fetchPaginatedSyncDtos(
        _supabase.client,
        tableName,
        EventDtoMapper.fromMap,
        modifiedAtOrAfter: modifiedAtOrAfter,
      );

  @override
  EventEntity? getLocalById(int id) => _box.get(id);

  @override
  void put(EventEntity entity) => _box.put(entity);

  @override
  void putMany(List<EventEntity> entities) => _box.putMany(entities);

  @override
  EventEntity createEntity(EventDto dto) => dto.toEntity();

  @override
  EventEntity mergeEntity(EventDto dto, EventEntity existing) =>
      dto.mergeInto(existing);

  Condition<EventEntity> get _isNotDeleted =>
      EventEntity_.isDeleted.equals(false);

  @override
  Future<Result<List<Event>>> getByCurrentYear() async {
    Query<EventEntity>? query;

    try {
      final condition = ObjectBoxConditions.visibleEventInCurrentYear(
        _currentUtc,
      );

      final builder = _box
          .query(condition)
          .order(EventEntity_.startDate, flags: Order.unsigned)
          .order(EventEntity_.remoteId, flags: Order.unsigned);

      query = builder.build();

      final results = await query.findAsync();

      final mappedResults = results
          .map<Event>((entity) => entity.toModel())
          .toList();

      return Result.success(mappedResults);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getByCurrentYear'),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<List<Event>>> getByCategories(
    Set<ContentCategory> categories, {
    ContentSort sort = ContentSort.byName,
  }) async {
    Query<EventEntity>? query;

    try {
      final condition = EventEntity_.contentCategoryIndex
          .oneOf(categories.map((e) => e.index).toList())
          .and(ObjectBoxConditions.visibleEventInCurrentYear(_currentUtc));

      query = _box.query(condition).build();

      final results = await query.findAsync();

      final mappedResults = results
          .map<Event>((entity) => entity.toModel())
          .toList();

      // Code readability benefits from separate statements over cascades.
      // ignore: cascade_invocations
      mappedResults.sort(
        (a, b) => switch (sort) {
          ContentSort.byName => a.name.compareTo(b.name),
          ContentSort.byDate => b.modifiedAt.compareTo(a.modifiedAt),
        },
      );

      return Result.success(mappedResults);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getByCategories'),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<List<Event>>> getByCoordinates(List<double> coordinates) async {
    Query<EventEntity>? query;

    try {
      final condition = EventEntity_.coordinates
          .nearestNeighborsF32(coordinates, 200)
          .and(ObjectBoxConditions.visibleEventInCurrentYear(_currentUtc));

      query = _box.query(condition).build()..limit = 2;

      final resultsWithScores = await query.findWithScoresAsync();
      final results = resultsWithScores
          .map<EventEntity>((element) => element.object)
          .where(
            (event) =>
                event.coordinates.first != coordinates.first ||
                event.coordinates.last != coordinates.last,
          )
          .toList();

      final mappedResults = results
          .map<Event>((entity) => entity.toModel())
          .toList();

      return Result.success(mappedResults);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getByCoordinates'),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  // TODO(xmattjus): remove the try / catch block here since callers also wrap
  //  this function in a try / catch block.
  Future<Result<List<Event>>> _getByDateRange({
    required EventCalendarDate start,
    EventCalendarDate? end,
  }) async {
    Query<EventEntity>? query;

    final startDate = _eventTimePolicy.utcRangeForCalendarDate(start).startUtc;
    final endDate = _eventTimePolicy
        .utcRangeForCalendarDate(end ?? start)
        .endUtc;

    try {
      // Uses overlap semantics (event overlaps [startDate, endDate]).
      final multiDayCondition = EventEntity_.startDate
          .lessOrEqualDate(endDate)
          .and(EventEntity_.endDate.greaterOrEqualDate(startDate));

      final singleDayCondition = EventEntity_.endDate.isNull().and(
        EventEntity_.startDate.betweenDate(startDate, endDate),
      );

      final builder = _box
          .query(multiDayCondition.or(singleDayCondition).and(_isNotDeleted))
          .order(EventEntity_.startDate, flags: Order.unsigned)
          .order(EventEntity_.remoteId, flags: Order.unsigned);

      query = builder.build();

      final results = await query.findAsync();

      final mappedResults = results
          .map<Event>((entity) => entity.toModel())
          .toList();

      return Result.success(mappedResults);
    } on Exception catch (_) {
      // Allow Result pattern violation here because the callers also wrap
      // this function in a try / catch block.
      // See getByDate, getByDateRange.
      rethrow;
    } finally {
      query?.close();
    }
  }

  /// Loads events that overlap a specific calendar day.
  @override
  Future<Result<List<Event>>> getByDate(EventCalendarDate date) async {
    try {
      return await _getByDateRange(start: date);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        EntityLoadFailed(
          'event',
          method: 'getByDate',
          extra: {'startDate': date.toString()},
        ),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    }
  }

  /// Loads events that overlap the inclusive [start]-[end] date range.
  @override
  Future<Result<List<Event>>> getByDateRange(
    EventCalendarDate start,
    EventCalendarDate end,
  ) async {
    try {
      return await _getByDateRange(start: start, end: end);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        EntityLoadFailed(
          'event',
          method: 'getByDateRange',
          extra: {'startDate': start.toString(), 'endDate': end.toString()},
        ),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    }
  }

  @override
  Future<Result<Event>> getById(int id) async {
    Query<EventEntity>? query;

    try {
      final condition = EventEntity_.remoteId.equals(id).and(_isNotDeleted);

      final builder = _box
          .query(condition)
          .order(EventEntity_.startDate, flags: Order.unsigned);

      query = builder.build();

      final result = await query.findUniqueAsync();

      if (result != null) {
        return Result.success(result.toModel());
      } else {
        return Result.error(Exception('Event with id: $id not found'));
      }
    } on Exception catch (exception, stackTrace) {
      logger.log(
        EntityLoadFailed('event', method: 'getById', extra: {'id': id}),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<List<Event>>> getOngoingEvents(DateTime snapshotUtc) async {
    Query<EventEntity>? query;

    try {
      final nowUtc = snapshotUtc.toUtc();
      final today = _eventTimePolicy.currentCalendarDate(nowUtc);
      final day = _eventTimePolicy.utcRangeForCalendarDate(today);
      final ranged = EventEntity_.endDate.greaterOrEqualDate(nowUtc);
      final singleDay = EventEntity_.endDate.isNull().and(
        EventEntity_.startDate.betweenDate(day.startUtc, day.endUtc),
      );
      final condition = _isNotDeleted
          .and(EventEntity_.startDate.lessOrEqualDate(nowUtc))
          .and(ranged.or(singleDay));
      final builder = _box
          .query(condition)
          .order(EventEntity_.startDate)
          .order(EventEntity_.remoteId, flags: Order.unsigned);
      query = builder.build();

      final results = await query.findAsync();

      return Result.success(results.map((entity) => entity.toModel()).toList());
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getOngoingEvents'),
        error: exception,
        stackTrace: stackTrace,
      );
      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<List<Event>>> getNextEvents(DateTime snapshotUtc) async {
    Query<EventEntity>? query;

    try {
      final nowUtc = snapshotUtc.toUtc();
      final today = _eventTimePolicy.currentCalendarDate(nowUtc);
      final endCarrier = DateTime.utc(today.year, today.month, today.day + 30);
      final endDate = EventCalendarDate(
        endCarrier.year,
        endCarrier.month,
        endCarrier.day,
      );
      final endRange = _eventTimePolicy.utcRangeForCalendarDate(endDate);
      final condition = EventEntity_.startDate
          .greaterThanDate(nowUtc)
          .and(EventEntity_.startDate.lessOrEqualDate(endRange.endUtc))
          .and(_isNotDeleted);

      final builder = _box
          .query(condition)
          .order(EventEntity_.startDate, flags: Order.unsigned);

      query = builder.build()..limit = 6;

      final results = await query.findAsync();

      return Result.success(results.map((entity) => entity.toModel()).toList());
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getNextEvents'),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<List<int>>> getFavouriteEventIds() async {
    Query<EventEntity>? query;

    try {
      final condition = EventEntity_.isSaved.equals(true).and(_isNotDeleted);

      query = _box.query(condition).build();

      final events = query.findIds().toList();

      return Result.success(events);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        const EntityLoadFailed('event', method: 'getFavouriteEventIds'),
        error: exception,
        stackTrace: stackTrace,
      );

      return Result.error(exception);
    } finally {
      query?.close();
    }
  }

  @override
  Future<Result<void>> setFavouriteEvent(
    int remoteId, {
    required bool save,
  }) async {
    try {
      final condition = EventEntity_.remoteId
          .equals(remoteId)
          .and(_isNotDeleted);

      final builder = _box.query(condition);

      final query = builder.build();

      final result = await query.findUniqueAsync();

      query.close();

      if (result == null) {
        throw Exception('Event with remote ID: $remoteId not found.');
      }

      final copy = result.copyWith(isSaved: save);

      _box.put(copy);

      return const Result.success(null);
    } on Exception catch (exception, stackTrace) {
      logger.log(
        EntityUpdateFailed('event', remoteId, method: 'setFavouriteEvent'),
        error: exception,
        stackTrace: stackTrace,
      );
      return Result.error(exception);
    }
  }
}
