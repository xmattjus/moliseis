import 'dart:async' show Completer, StreamController;
import 'dart:io' show Directory, File;

import 'package:http/http.dart' as http;
import 'package:moliseis/data/dtos/city_dto.dart';
import 'package:moliseis/data/dtos/event_dto.dart';
import 'package:moliseis/data/dtos/media_dto.dart';
import 'package:moliseis/data/dtos/place_dto.dart';
import 'package:moliseis/data/services/api/weather/model/combined_weather_forecast_response.dart';
import 'package:moliseis/data/services/api/weather/weather_api_client.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/core/sync_cursor_source.dart';
import 'package:moliseis/domain/core/sync_transaction_coordinator.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_sort.dart';
import 'package:moliseis/domain/models/content_submission.dart';
import 'package:moliseis/domain/models/content_submission_draft.dart';
import 'package:moliseis/domain/models/content_submission_staged_asset.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/media.dart';
import 'package:moliseis/domain/models/place.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/models/theme_brightness.dart';
import 'package:moliseis/domain/models/theme_type.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/city_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_staged_asset_repository.dart';
import 'package:moliseis/domain/repositories/event_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/domain/repositories/media_repository.dart';
import 'package:moliseis/domain/repositories/place_repository.dart';
import 'package:moliseis/domain/repositories/search_repository.dart';
import 'package:moliseis/domain/repositories/settings_repository.dart';
import 'package:moliseis/utils/result.dart';

import 'mock_logger.dart';

// ---------------------------------------------------------------------------
// _NoopHttpClient
// ---------------------------------------------------------------------------

/// A minimal [http.BaseClient] that throws on any real request.
///
/// Avoids the socket-pool overhead of a real [http.Client] since all
/// [WeatherApiClient] methods are overridden by [FakeWeatherApiClient].
final class _NoopHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async =>
      throw UnsupportedError(
        'FakeWeatherApiClient should not make real HTTP requests',
      );
}

// ---------------------------------------------------------------------------
// TestException
// ---------------------------------------------------------------------------

/// Shared test exception used across the entire test suite.
///
/// Prefer this over defining a private `_TestException` per test file.
final class TestException implements Exception {
  TestException(this.message);

  final String message;

  @override
  String toString() => message;
}

// ---------------------------------------------------------------------------
// FakeTransactionCoordinator
// ---------------------------------------------------------------------------

/// A pass-through transaction coordinator that simply executes the function.
final class FakeTransactionCoordinator implements SyncTransactionCoordinator {
  /// Optional failure without invoking the content callback.
  Result<void>? result;

  /// Counts commits so tests can assert preparation never commits early.
  int calls = 0;

  @override
  Result<void> runInWriteTransaction(Result<void> Function() fn) {
    calls++;
    return result ?? fn();
  }
}

// ---------------------------------------------------------------------------
// Admin submission support
// ---------------------------------------------------------------------------

/// Creates a deterministic admin submission for dashboard and editor tests.
AdminSubmission sampleAdminSubmission({
  int id = 1,
  String city = 'Campobasso',
  String name = 'Contributo di prova',
  String? description = 'Descrizione di prova',
  List<Map<String, dynamic>>? descriptionDelta,
  bool allDay = false,
  DateTime? startDate,
  DateTime? endDate,
  ContentCategory category = ContentCategory.history,
  String userName = 'Mario Rossi',
  String userEmail = 'mario@example.com',
  AdminSubmissionStatus status = AdminSubmissionStatus.pending,
  DateTime? createdAt,
  DateTime? modifiedAt,
  String? modifiedAtToken,
  double? latitude,
  double? longitude,
  AdminSubmissionPromotion? promotion,
  AdminExternalEvent? externalEvent,
  int? targetEventId,
  List<AdminSubmissionAsset> assets = const [],
}) {
  final timestamp = DateTime.utc(2026, 8, 20);
  return AdminSubmission(
    id: id,
    city: city,
    name: name,
    description: description,
    descriptionDelta: descriptionDelta,
    allDay: allDay,
    startDate: startDate,
    endDate: endDate,
    category: category,
    userName: userName,
    userEmail: userEmail,
    status: status,
    createdAt: createdAt ?? timestamp,
    modifiedAt: modifiedAt ?? timestamp,
    modifiedAtToken: modifiedAtToken,
    latitude: latitude,
    longitude: longitude,
    promotion: promotion,
    externalEvent: externalEvent,
    targetEventId: targetEventId,
    assets: assets,
  );
}

// ---------------------------------------------------------------------------
// FakeAdminContentSubmissionRepository
// ---------------------------------------------------------------------------

/// Configurable admin repository fake that fails closed for unknown IDs.
final class FakeAdminContentSubmissionRepository
    implements AdminContentSubmissionRepository {
  FakeAdminContentSubmissionRepository({
    this.listResult = const Result.success([]),
    Map<int, Result<AdminSubmission>>? getByIdResults,
    Result<AdminSubmission>? createResult,
    Result<AdminSubmission>? updateResult,
    this.rejectResult = const Result.success(null),
    List<Result<AdminSubmissionPromotion>>? promoteResults,
    Result<AdminSubmissionAsset>? addAssetResult,
    this.deleteAssetResult = const Result.success(null),
  }) : getByIdResults = getByIdResults ?? {},
       createResult = createResult ?? Result.success(sampleAdminSubmission()),
       updateResult = updateResult ?? Result.success(sampleAdminSubmission()),
       promoteResults =
           promoteResults ??
           <Result<AdminSubmissionPromotion>>[
             const Result.success(
               AdminSubmissionPromotion(
                 target: AdminPromotionTarget.place,
                 entityId: 1,
               ),
             ),
           ],
       addAssetResult =
           addAssetResult ??
           const Result.success(
             AdminSubmissionAsset(
               id: 1,
               url: 'https://example.com/asset.jpg',
               width: 1200,
               height: 800,
             ),
           );

  Result<List<AdminSubmission>> listResult;
  Map<int, Result<AdminSubmission>> getByIdResults;
  Result<AdminSubmission> createResult;
  Result<AdminSubmission> updateResult;
  Result<void> rejectResult;
  final List<Result<AdminSubmissionPromotion>> promoteResults;
  Result<AdminSubmissionAsset> addAssetResult;
  Result<void> deleteAssetResult;

  int listCallCount = 0;

  /// Remote dashboard phase order, including reads following a mutation.
  final dashboardCalls = <String>[];

  /// Optional entry barriers; invoked only after the call has been counted.
  void Function()? onListEntry;
  void Function()? onIgnoredListEntry;
  void Function(int recordId)? onUnIgnoreEntry;

  /// Per-call async overrides preserve the ordinary configured-result defaults.
  Future<Result<AdminSubmission>> Function(int id)? onGetById;
  Future<Result<AdminEventCandidates>> Function(
    int id,
    String? searchName,
    int? targetEventId,
  )?
  onEventCandidates;
  Future<Result<AdminEventResolution>> Function(
    int id,
    int targetEventId, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  })?
  onLink;

  final getByIdIds = <int>[];
  final createInputs = <AdminSubmissionInput>[];
  final createClientSubmissionIds = <String?>[];
  final updateExpectedModifiedAt = <String?>[];
  final updateIds = <int>[];
  final updateInputs = <AdminSubmissionInput>[];
  final rejectIds = <int>[];
  final promoteCalls = <(int, AdminPromotionTarget)>[];
  final addAssetCalls = <(int, SubmissionAsset)>[];
  final deleteAssetCalls = <(int, int)>[];

  /// When non-null, holds list requests open until the test completes it.
  Completer<Result<List<AdminSubmission>>>? pendingList;

  /// When non-null, holds create requests open until the test completes it.
  Completer<Result<AdminSubmission>>? pendingCreate;

  /// When non-null, holds update requests open until the test completes it.
  Completer<Result<AdminSubmission>>? pendingUpdate;

  /// When non-null, holds rejection requests open until the test completes it.
  Completer<Result<void>>? pendingReject;

  /// When non-null, holds promotion requests open until the test completes it.
  Completer<Result<AdminSubmissionPromotion>>? pendingPromote;

  /// When non-null, holds asset-add requests open until the test completes it.
  Completer<Result<AdminSubmissionAsset>>? pendingAddAsset;

  /// When non-null, holds asset-delete requests open until the test completes
  /// it.
  Completer<Result<void>>? pendingDeleteAsset;

  @override
  Future<Result<List<AdminSubmission>>> list() async {
    listCallCount++;
    dashboardCalls.add('list');
    onListEntry?.call();
    final pending = pendingList;
    if (pending != null) return await pending.future;
    return listResult;
  }

  @override
  Future<Result<AdminSubmission>> getById(int id) async {
    getByIdIds.add(id);
    if (onGetById case final handler?) return await handler(id);
    return getByIdResults[id] ??
        Result.error(TestException('Admin submission $id not configured'));
  }

  @override
  Future<Result<AdminSubmissionCreateResult>> create(
    AdminSubmissionInput input, {
    String? clientSubmissionId,
  }) async {
    createInputs.add(input);
    createClientSubmissionIds.add(clientSubmissionId);
    final pending = pendingCreate;
    final result = pending != null ? await pending.future : createResult;
    return result.map(
      (submission) =>
          AdminSubmissionCreateResult(submission: submission, replayed: false),
    );
  }

  @override
  Future<Result<AdminSubmission>> update(
    int id,
    AdminSubmissionInput input, {
    String? expectedModifiedAt,
  }) async {
    updateIds.add(id);
    updateExpectedModifiedAt.add(expectedModifiedAt);
    updateInputs.add(input);
    final pending = pendingUpdate;
    if (pending != null) return await pending.future;
    return updateResult;
  }

  @override
  Future<Result<AdminEventResolution>> reject(
    int id, {
    bool? ignoreSource,
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) async {
    rejectIds.add(id);
    sourceOptions.add((
      'reject',
      ignoreSource,
      acknowledgeCurrentSource,
      expectedSourceHash,
    ));
    final pending = pendingReject;
    final result = pending == null ? rejectResult : await pending.future;
    return result.map(
      (_) =>
          AdminEventResolution(outcome: 'rejected', pendingId: rejectPendingId),
    );
  }

  @override
  Future<Result<AdminSubmissionPromotion>> promote(
    int id,
    AdminPromotionTarget target, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) async {
    promoteCalls.add((id, target));
    sourceOptions.add((
      'promote',
      null,
      acknowledgeCurrentSource,
      expectedSourceHash,
    ));
    final pending = pendingPromote;
    if (pending != null) return await pending.future;
    if (promoteResults.isEmpty) {
      return Result.error(TestException('No queued promote result'));
    }
    return promoteResults.removeAt(0);
  }

  int? rejectPendingId;
  final sourceOptions = <(String, bool?, bool?, String?)>[];
  Result<List<AdminIgnoredSource>> ignoredSourcesResult = const Result.success(
    [],
  );
  Result<AdminEventResolution>? unIgnoreResult;
  Completer<Result<AdminEventResolution>>? pendingUnIgnore;

  /// Holds ignored-source reads independently from submissions reads.
  Completer<Result<List<AdminIgnoredSource>>>? pendingIgnoredList;
  int ignoredListCalls = 0;
  final unIgnoreCalls = <int>[];
  @override
  Future<Result<List<AdminIgnoredSource>>> listIgnoredSources() async {
    ignoredListCalls++;
    dashboardCalls.add('listIgnoredSources');
    onIgnoredListEntry?.call();
    if (pendingIgnoredList case final pending?) return await pending.future;
    return ignoredSourcesResult;
  }

  @override
  Future<Result<AdminEventResolution>> unIgnoreSource(int recordId) async {
    unIgnoreCalls.add(recordId);
    dashboardCalls.add('unIgnoreSource:$recordId');
    onUnIgnoreEntry?.call(recordId);
    if (pendingUnIgnore case final pending?) return await pending.future;
    return unIgnoreResult ??
        Result.error(TestException('No un-ignore configured'));
  }

  Result<AdminEventCandidates>? candidatesResult;
  Result<AdminEventMergePreview>? previewResult;
  Completer<Result<AdminEventMergePreview>>? pendingPreview;
  Result<AdminEventResolution>? linkResult;
  Result<AdminEventResolution>? applyResult;
  Completer<Result<AdminEventResolution>>? pendingApply;
  final candidateCalls = <(int, String?, int?)>[];
  final previewCalls = <(int, int)>[];
  final linkCalls = <(int, int)>[];
  final applyCalls = <(int, AdminEventMergePreview)>[];

  @override
  Future<Result<AdminEventCandidates>> eventCandidates(
    int id, {
    String? searchName,
    int? targetEventId,
  }) async {
    candidateCalls.add((id, searchName, targetEventId));
    if (onEventCandidates case final handler?) {
      return await handler(id, searchName, targetEventId);
    }
    return candidatesResult ??
        Result.error(TestException('No candidates configured'));
  }

  @override
  Future<Result<AdminEventMergePreview>> mergePreview(
    int id,
    int targetEventId,
  ) async {
    previewCalls.add((id, targetEventId));
    if (pendingPreview case final pending?) return await pending.future;
    return previewResult ??
        Result.error(TestException('No preview configured'));
  }

  @override
  Future<Result<AdminEventResolution>> link(
    int id,
    int targetEventId, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) async {
    linkCalls.add((id, targetEventId));
    sourceOptions.add((
      'link',
      null,
      acknowledgeCurrentSource,
      expectedSourceHash,
    ));
    if (onLink case final handler?) {
      return await handler(
        id,
        targetEventId,
        acknowledgeCurrentSource: acknowledgeCurrentSource,
        expectedSourceHash: expectedSourceHash,
      );
    }
    return linkResult ?? Result.error(TestException('No link configured'));
  }

  @override
  Future<Result<AdminEventResolution>> apply(
    int id,
    AdminEventMergePreview preview, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) async {
    applyCalls.add((id, preview));
    sourceOptions.add((
      'apply',
      null,
      acknowledgeCurrentSource,
      expectedSourceHash,
    ));
    if (pendingApply case final pending?) return await pending.future;
    return applyResult ?? Result.error(TestException('No apply configured'));
  }

  @override
  Future<Result<AdminSubmissionAsset>> addAsset(
    int submissionId,
    SubmissionAsset asset,
  ) async {
    addAssetCalls.add((submissionId, asset));
    final pending = pendingAddAsset;
    if (pending != null) return await pending.future;
    return addAssetResult;
  }

  @override
  Future<Result<AdminSubmissionAsset>> associateStagedAsset(
    int submissionId,
    SubmissionAsset asset,
  ) async {
    return await addAsset(submissionId, asset);
  }

  @override
  Future<Result<void>> deleteAsset(int submissionId, int assetId) async {
    deleteAssetCalls.add((submissionId, assetId));
    final pending = pendingDeleteAsset;
    if (pending != null) return await pending.future;
    return deleteAssetResult;
  }
}

// ---------------------------------------------------------------------------
// FakeCityRepository
// ---------------------------------------------------------------------------

/// Create a fresh instance per test to avoid state bleed between tests.
final class FakeCityRepository extends CityRepository {
  FakeCityRepository({this.prepareResult = const Result.success([])});

  Result<List<CityDto>> prepareResult;

  /// Records the lower bound supplied by each preparation.
  final prepareCalls = <DateTime?>[];

  /// Optional deterministic gate for sync concurrency tests.
  Completer<Result<List<CityDto>>>? pendingPrepare;

  /// Signals that preparation has started, before waiting on its gate.
  Completer<void>? prepareStarted;

  bool commitCalled = false;
  List<CityDto>? committedDtos;

  @override
  Future<Result<List<CityDto>>> prepareSync({DateTime? modifiedAtOrAfter}) {
    prepareCalls.add(modifiedAtOrAfter);
    final started = prepareStarted;
    if (started != null && !started.isCompleted) started.complete();
    return pendingPrepare?.future ?? Future.value(prepareResult);
  }

  @override
  Result<void> commitSync(List<CityDto> dtos) {
    commitCalled = true;
    committedDtos = dtos;
    return const Result.success(null);
  }
}

// ---------------------------------------------------------------------------
// FakeEventRepository
// ---------------------------------------------------------------------------

/// Create a fresh instance per test to avoid state bleed between tests.
final class FakeEventRepository extends EventRepository {
  FakeEventRepository({
    this.prepareResult = const Result.success([]),
    this.getByCurrentYearResult = const Result.success([]),
    this.getByDateResult = const Result.success([]),
    this.getByDateRangeResult = const Result.success([]),
    this.getByCategoriesResult = const Result.success([]),
    this.getByCoordinatesResult = const Result.success([]),
    this.getNextEventsResult = const Result.success([]),
    this.getOngoingEventsResult = const Result.success([]),
    this.getFavouriteEventIdsResult = const Result.success([]),
    this.getFavouritesResult = const Result.success([]),
    this.setFavouriteEventResult = const Result.success(null),
    this.setFavouriteEventHandler,
    Map<int, Result<Event>>? getByIdResults,
  }) : getByIdResults = getByIdResults ?? {};

  // Configurable results (non-final for mid-test reconfiguration)
  Result<List<EventDto>> prepareResult;

  /// Records the lower bound supplied by each preparation.
  final prepareCalls = <DateTime?>[];

  /// Optional deterministic gate for sync concurrency tests.
  Completer<Result<List<EventDto>>>? pendingPrepare;

  /// Signals that preparation has started, before waiting on its gate.
  Completer<void>? prepareStarted;

  Result<List<Event>> getByCurrentYearResult;
  Result<List<Event>> getByDateResult;
  Result<List<Event>> getByDateRangeResult;
  Result<List<Event>> getByCategoriesResult;
  Result<List<Event>> getByCoordinatesResult;
  Completer<Result<List<Event>>>? pendingGetByCoordinates;
  Completer<void>? getByCoordinatesCalled;
  Result<List<Event>> getOngoingEventsResult;
  Completer<Result<List<Event>>>? pendingGetOngoingEvents;
  int getOngoingEventsCallCount = 0;
  final receivedOngoingSnapshots = <DateTime>[];
  final receivedNextSnapshots = <DateTime>[];
  Future<Result<List<Event>>> Function(DateTime snapshotUtc)?
  getOngoingEventsHandler;
  Future<Result<List<Event>>> Function(DateTime snapshotUtc)?
  getNextEventsHandler;
  Result<List<Event>> getNextEventsResult;
  Completer<Result<List<Event>>>? pendingGetNextEvents;
  int getNextEventsCallCount = 0;
  int getByIdCallCount = 0;
  Result<List<int>> getFavouriteEventIdsResult;
  int getFavouriteEventIdsCallCount = 0;
  Future<Result<List<int>>> Function()? getFavouriteEventIdsHandler;
  Result<Iterable<Event>> getFavouritesResult;
  Result<void> setFavouriteEventResult;
  Completer<Result<List<Event>>>? pendingGetByCurrentYear;
  Future<Result<List<Event>>> Function()? getByCurrentYearHandler;
  Completer<Result<List<Event>>>? pendingGetByDate;
  Future<Result<void>> Function(int id, {required bool save})?
  setFavouriteEventHandler;
  Map<int, Result<Event>> getByIdResults;
  final pendingGetById = <int, Completer<Result<Event>>>{};

  // Sync tracking
  bool commitCalled = false;
  List<EventDto>? committedDtos;

  // Call counters (only where existing tests query them)
  int getByDateCallCount = 0;
  int getByCurrentYearCallCount = 0;
  int getByCategoriesCallCount = 0;
  Future<Result<List<Event>>> Function(Set<ContentCategory>)?
  getByCategoriesHandler;
  int getByCoordinatesCallCount = 0;

  // Argument captures (only where existing tests inspect them)
  List<double>? lastCoordinates;
  EventCalendarDate? lastGetByDate;
  final setFavouriteEventCalls = <({int id, bool save})>[];

  @override
  Future<Result<List<EventDto>>> prepareSync({DateTime? modifiedAtOrAfter}) {
    prepareCalls.add(modifiedAtOrAfter);
    final started = prepareStarted;
    if (started != null && !started.isCompleted) started.complete();
    return pendingPrepare?.future ?? Future.value(prepareResult);
  }

  @override
  Result<void> commitSync(List<EventDto> dtos) {
    commitCalled = true;
    committedDtos = dtos;
    return const Result.success(null);
  }

  @override
  Future<Result<List<Event>>> getByCurrentYear() async {
    getByCurrentYearCallCount++;
    final handler = getByCurrentYearHandler;
    if (handler != null) return await handler();
    final pending = pendingGetByCurrentYear;
    if (pending != null) return await pending.future;
    return getByCurrentYearResult;
  }

  @override
  Future<Result<List<Event>>> getByDate(EventCalendarDate date) async {
    getByDateCallCount++;
    lastGetByDate = date;
    final pending = pendingGetByDate;
    if (pending != null) return await pending.future;
    return getByDateResult;
  }

  @override
  Future<Result<List<Event>>> getByDateRange(
    EventCalendarDate start,
    EventCalendarDate end,
  ) async => getByDateRangeResult;

  @override
  Future<Result<List<Event>>> getByCategories(
    Set<ContentCategory> categories, {
    ContentSort sort = ContentSort.byName,
  }) async {
    getByCategoriesCallCount++;
    final handler = getByCategoriesHandler;
    if (handler != null) return await handler(categories);
    return getByCategoriesResult;
  }

  @override
  Future<Result<List<Event>>> getByCoordinates(List<double> coordinates) {
    getByCoordinatesCallCount++;
    lastCoordinates = coordinates;
    final called = getByCoordinatesCalled;
    if (called != null && !called.isCompleted) called.complete();
    return pendingGetByCoordinates?.future ??
        Future.value(getByCoordinatesResult);
  }

  @override
  Future<Result<Event>> getById(int id) {
    getByIdCallCount++;
    return pendingGetById[id]?.future ??
        Future.value(
          getByIdResults[id] ??
              Result.error(TestException('Event $id not configured')),
        );
  }

  @override
  Future<Result<List<Event>>> getOngoingEvents(DateTime snapshotUtc) {
    getOngoingEventsCallCount++;
    receivedOngoingSnapshots.add(snapshotUtc);
    return getOngoingEventsHandler?.call(snapshotUtc) ??
        pendingGetOngoingEvents?.future ??
        Future.value(getOngoingEventsResult);
  }

  @override
  Future<Result<List<Event>>> getNextEvents(DateTime snapshotUtc) {
    getNextEventsCallCount++;
    receivedNextSnapshots.add(snapshotUtc);
    return getNextEventsHandler?.call(snapshotUtc) ??
        pendingGetNextEvents?.future ??
        Future.value(getNextEventsResult);
  }

  @override
  Future<Result<List<int>>> getFavouriteEventIds() async {
    getFavouriteEventIdsCallCount++;
    final handler = getFavouriteEventIdsHandler;
    if (handler != null) return await handler();
    return getFavouriteEventIdsResult;
  }

  @override
  Future<Result<void>> setFavouriteEvent(int id, {required bool save}) async {
    setFavouriteEventCalls.add((id: id, save: save));
    final handler = setFavouriteEventHandler;
    if (handler != null) return await handler(id, save: save);
    return setFavouriteEventResult;
  }
}

// ---------------------------------------------------------------------------
// ControllableEventRepository
// ---------------------------------------------------------------------------

/// An [EventRepository] fake whose [getById] result is gated by a fresh
/// [Completer] per call. Used by widget tests that need to hold the
/// resolution command in the running state and complete the repository
/// calls in a controlled order (e.g. rapid-navigation races).
///
/// Every non-`getById` method mirrors the successful no-op defaults of
/// [FakeEventRepository].
final class ControllableEventRepository extends EventRepository {
  final Map<int, Completer<Result<Event>>> _pendingGetById = {};

  /// Number of times [getById] has been invoked.
  int getByIdCallCount = 0;

  /// Returns the completers still awaiting completion, keyed by id.
  ///
  /// Exposed for assertions that a specific request is in flight.
  Map<int, Completer<Result<Event>>> get pendingGetById => _pendingGetById;

  @override
  Future<Result<Event>> getById(int id) {
    getByIdCallCount++;
    final completer = Completer<Result<Event>>();
    _pendingGetById[id] = completer;
    return completer.future;
  }

  /// Resolves the in-flight [getById] call for [id] with [result]. Safe to
  /// call when no call for [id] is pending: it is a no-op in that case.
  void completeGetById(int id, Result<Event> result) {
    _pendingGetById.remove(id)?.complete(result);
  }

  @override
  Future<Result<List<EventDto>>> prepareSync({DateTime? modifiedAtOrAfter}) =>
      Future.value(const Result.success([]));

  @override
  Result<void> commitSync(List<EventDto> dtos) => const Result.success(null);

  @override
  Future<Result<List<Event>>> getByCurrentYear() async =>
      const Result.success([]);

  @override
  Future<Result<List<Event>>> getByDate(EventCalendarDate date) async =>
      const Result.success([]);

  @override
  Future<Result<List<Event>>> getByDateRange(
    EventCalendarDate start,
    EventCalendarDate end,
  ) async => const Result.success([]);

  @override
  Future<Result<List<Event>>> getByCategories(
    Set<ContentCategory> categories, {
    ContentSort sort = ContentSort.byName,
  }) async => const Result.success([]);

  @override
  Future<Result<List<Event>>> getByCoordinates(
    List<double> coordinates,
  ) async => const Result.success([]);

  @override
  Future<Result<List<Event>>> getNextEvents(DateTime snapshotUtc) async =>
      const Result.success([]);

  @override
  Future<Result<List<Event>>> getOngoingEvents(DateTime snapshotUtc) async =>
      const Result.success([]);

  @override
  Future<Result<List<int>>> getFavouriteEventIds() async =>
      const Result.success([]);

  @override
  Future<Result<void>> setFavouriteEvent(int id, {required bool save}) async =>
      const Result.success(null);
}

// ---------------------------------------------------------------------------
// FakeMediaRepository
// ---------------------------------------------------------------------------

final class FakeMediaRepository extends MediaRepository {
  FakeMediaRepository({
    this.prepareResult = const Result.success([]),
    this.getByEventIdResult = const Result.success([]),
    this.getByPlaceIdResult = const Result.success([]),
  });

  Result<List<MediaDto>> prepareResult;

  /// Records the lower bound supplied by each preparation.
  final prepareCalls = <DateTime?>[];

  /// Optional deterministic gate for sync concurrency tests.
  Completer<Result<List<MediaDto>>>? pendingPrepare;

  /// Signals that preparation has started, before waiting on its gate.
  Completer<void>? prepareStarted;

  Result<List<Media>> getByEventIdResult;
  Result<List<Media>> getByPlaceIdResult;

  bool commitCalled = false;
  List<MediaDto>? committedDtos;

  @override
  Future<Result<List<MediaDto>>> prepareSync({DateTime? modifiedAtOrAfter}) {
    prepareCalls.add(modifiedAtOrAfter);
    final started = prepareStarted;
    if (started != null && !started.isCompleted) started.complete();
    return pendingPrepare?.future ?? Future.value(prepareResult);
  }

  @override
  Result<void> commitSync(List<MediaDto> dtos) {
    commitCalled = true;
    committedDtos = dtos;
    return const Result.success(null);
  }

  @override
  Future<Result<List<Media>>> getByEventId(int id) async => getByEventIdResult;

  @override
  Future<Result<List<Media>>> getByPlaceId(int id) async => getByPlaceIdResult;
}

// ---------------------------------------------------------------------------
// FakePlaceRepository
// ---------------------------------------------------------------------------

/// Create a fresh instance per test to avoid state bleed between tests.
final class FakePlaceRepository extends PlaceRepository {
  FakePlaceRepository({
    this.prepareResult = const Result.success([]),
    this.getAllResult = const Result.success([]),
    this.getByCategoriesResult = const Result.success([]),
    this.getByCoordinatesResult = const Result.success([]),
    this.getFavouritePlaceIdsResult = const Result.success([]),
    this.getFavouritePlaceIdsHandler,
    this.getFavouritesResult = const Result.success([]),
    this.getLatestResult = const Result.success([]),
    this.getSuggestedPlaceIdsResult = const Result.success([]),
    this.setFavouritePlaceResult = const Result.success(null),
    this.setFavouritePlaceHandler,
    this.getSuggestedPlacesResult = const Result.success([]),
    this.getSuggestionsHandler,
    Map<int, Result<Place>>? getByIdResults,
  }) : getByIdResults = getByIdResults ?? {};

  Result<List<PlaceDto>> prepareResult;

  /// Records the lower bound supplied by each preparation.
  final prepareCalls = <DateTime?>[];

  /// Optional deterministic gate for sync concurrency tests.
  Completer<Result<List<PlaceDto>>>? pendingPrepare;

  /// Signals that preparation has started, before waiting on its gate.
  Completer<void>? prepareStarted;

  Result<List<Place>> getAllResult;
  Completer<Result<List<Place>>>? pendingGetAll;
  Future<Result<List<Place>>> Function(ContentSort)? getAllHandler;
  Result<List<Place>> getByCategoriesResult;
  int getByCategoriesCallCount = 0;
  Future<Result<List<Place>>> Function(Set<ContentCategory>)?
  getByCategoriesHandler;
  Result<List<Place>> getByCoordinatesResult;
  Completer<Result<List<Place>>>? pendingGetByCoordinates;
  Completer<void>? getByCoordinatesCalled;
  int getByCoordinatesCallCount = 0;
  Result<List<int>> getFavouritePlaceIdsResult;
  Future<Result<List<int>>> Function()? getFavouritePlaceIdsHandler;
  int getFavouritePlaceIdsCallCount = 0;
  Result<Iterable<Place>> getFavouritesResult;
  Result<List<Place>> getLatestResult;
  Completer<Result<List<Place>>>? pendingGetLatest;
  int getLatestCallCount = 0;
  int getByIdCallCount = 0;
  Result<List<int>> getSuggestedPlaceIdsResult;
  Result<List<Place>> getSuggestedPlacesResult;
  Future<Result<List<Place>>> Function()? getSuggestionsHandler;
  Result<void> setFavouritePlaceResult;
  Future<Result<void>> Function(int id, {required bool save})?
  setFavouritePlaceHandler;
  Map<int, Result<Place>> getByIdResults;
  final pendingGetById = <int, Completer<Result<Place>>>{};

  bool commitCalled = false;
  List<PlaceDto>? committedDtos;

  // Argument captures (only where existing tests inspect them)
  ContentSort? lastGetAllSort;
  List<double>? lastCoordinates;
  final setFavouritePlaceCalls = <({int id, bool save})>[];

  int getSuggestionsCallCount = 0;
  int getAllCallCount = 0;

  @override
  Future<Result<List<PlaceDto>>> prepareSync({DateTime? modifiedAtOrAfter}) {
    prepareCalls.add(modifiedAtOrAfter);
    final started = prepareStarted;
    if (started != null && !started.isCompleted) started.complete();
    return pendingPrepare?.future ?? Future.value(prepareResult);
  }

  @override
  Result<void> commitSync(List<PlaceDto> dtos) {
    commitCalled = true;
    committedDtos = dtos;
    return const Result.success(null);
  }

  @override
  Future<Result<List<Place>>> getAll({
    ContentSort sort = ContentSort.byName,
  }) async {
    getAllCallCount++;
    lastGetAllSort = sort;
    final handler = getAllHandler;
    if (handler != null) return await handler(sort);
    final pending = pendingGetAll;
    if (pending != null) return await pending.future;
    return getAllResult;
  }

  @override
  Future<Result<List<Place>>> getByCategories(
    Set<ContentCategory> categories, {
    ContentSort sort = ContentSort.byName,
  }) async {
    getByCategoriesCallCount++;
    final handler = getByCategoriesHandler;
    if (handler != null) return await handler(categories);
    return getByCategoriesResult;
  }

  @override
  Future<Result<List<Place>>> getByCoordinates(List<double> coordinates) {
    getByCoordinatesCallCount++;
    lastCoordinates = coordinates;
    final called = getByCoordinatesCalled;
    if (called != null && !called.isCompleted) called.complete();
    return pendingGetByCoordinates?.future ??
        Future.value(getByCoordinatesResult);
  }

  @override
  Future<Result<Place>> getById(int id) {
    getByIdCallCount++;
    return pendingGetById[id]?.future ??
        Future.value(
          getByIdResults[id] ??
              Result.error(TestException('Place $id not configured')),
        );
  }

  @override
  Future<Result<List<int>>> getFavouritePlaceIds() async {
    getFavouritePlaceIdsCallCount++;
    final handler = getFavouritePlaceIdsHandler;
    if (handler != null) return await handler();
    return getFavouritePlaceIdsResult;
  }

  @override
  Future<Result<List<Place>>> getLatest() {
    getLatestCallCount++;
    return pendingGetLatest?.future ?? Future.value(getLatestResult);
  }

  @override
  Future<Result<List<Place>>> getSuggestions() {
    getSuggestionsCallCount++;
    return getSuggestionsHandler?.call() ??
        Future.value(getSuggestedPlacesResult);
  }

  @override
  Future<Result<void>> setFavouritePlace(int id, {required bool save}) async {
    setFavouritePlaceCalls.add((id: id, save: save));
    final handler = setFavouritePlaceHandler;
    if (handler != null) return await handler(id, save: save);
    return setFavouritePlaceResult;
  }
}

// ---------------------------------------------------------------------------
// FakeSettingsRepository
// ---------------------------------------------------------------------------

/// Create a fresh instance per test to avoid state bleed between tests.
final class FakeSettingsRepository implements SettingsRepository {
  FakeSettingsRepository({
    this.crashReporting = false,
    this.contentSort = ContentSort.byName,
    this.lastSyncedAt,
    this.contentSyncCursorAt,
    this.themeBrightness = ThemeBrightness.system,
    this.themeType = ThemeType.system,
    this.initializeResult = const Result.success(null),
    this.setCrashReportingResult = const Result.success(null),
    this.setContentSortResult = const Result.success(null),
    this.setSyncStateResult = const Result.success(null),
    this.setThemeBrightnessResult = const Result.success(null),
    this.setThemeTypeResult = const Result.success(null),
  });

  // Getters (non-final for mid-test mutation)
  @override
  bool crashReporting;
  @override
  ContentSort contentSort;
  @override
  DateTime? lastSyncedAt;
  @override
  DateTime? contentSyncCursorAt;
  @override
  ThemeBrightness themeBrightness;
  @override
  ThemeType themeType;

  // Write results
  Result<void> initializeResult;
  Result<void> setCrashReportingResult;
  Result<void> setContentSortResult;
  Result<void> setSyncStateResult;
  Result<void> setThemeBrightnessResult;
  Result<void> setThemeTypeResult;

  // Mirrors the positional command input for controlled preference writes.
  // ignore: avoid_positional_boolean_parameters
  Future<Result<void>> Function(bool)? onSetCrashReporting;
  Future<Result<void>> Function(ThemeBrightness)? onSetThemeBrightness;
  Future<Result<void>> Function(ThemeType)? onSetThemeType;
  Future<Result<void>> Function(ContentSort)? onSetContentSort;
  final contentSortCalls = <ContentSort>[];

  // Call tracking
  bool setSyncStateCalled = false;

  /// Optional gate for checking publication before durable sync-state save.
  Future<Result<void>> Function()? onSetSyncState;

  @override
  Future<Result<void>> initialize() async => initializeResult;

  @override
  Future<Result<void>> setCrashReporting({required bool enable}) async {
    final result =
        await (onSetCrashReporting?.call(enable) ??
            Future.value(setCrashReportingResult));
    if (result is Success<void>) crashReporting = enable;
    return result;
  }

  @override
  Future<Result<void>> setContentSort(ContentSort sort) async {
    contentSortCalls.add(sort);
    final result =
        await (onSetContentSort?.call(sort) ??
            Future.value(setContentSortResult));
    if (result is Success<void>) contentSort = sort;
    return result;
  }

  @override
  Future<Result<void>> setSyncState({
    required DateTime lastSyncedAt,
    required DateTime contentSyncCursorAt,
  }) async {
    setSyncStateCalled = true;
    final result =
        await (onSetSyncState?.call() ?? Future.value(setSyncStateResult));
    if (result is Success<void>) {
      this.lastSyncedAt = lastSyncedAt;
      this.contentSyncCursorAt = contentSyncCursorAt;
    }
    return result;
  }

  @override
  Future<Result<void>> setThemeBrightness(ThemeBrightness brightness) async {
    final result =
        await (onSetThemeBrightness?.call(brightness) ??
            Future.value(setThemeBrightnessResult));
    if (result is Success<void>) themeBrightness = brightness;
    return result;
  }

  @override
  Future<Result<void>> setThemeType(ThemeType type) async {
    final result =
        await (onSetThemeType?.call(type) ?? Future.value(setThemeTypeResult));
    if (result is Success<void>) themeType = type;
    return result;
  }
}

// ---------------------------------------------------------------------------
// FakeContentSubmissionRepository
// ---------------------------------------------------------------------------

final class FakeContentSubmissionRepository
    implements ContentSubmissionRepository {
  FakeContentSubmissionRepository({
    Result<void>? submitResult,
    this.submitThrownError,
    ImageUploadTask? uploadImageTaskResult,
    List<ImageUploadTask>? uploadImageTaskResults,
  }) : submitResult = submitResult ?? const Result.success(null),
       uploadImageTaskResult =
           uploadImageTaskResult ??
           FakeImageUploadTask.completed(
             const Result.success(
               SubmissionAsset(secureUrl: '', width: 2048, height: 2048),
             ),
           ),
       uploadImageTaskResults = uploadImageTaskResults ?? <ImageUploadTask>[];

  Result<void> submitResult;
  Object? submitThrownError;
  ImageUploadTask uploadImageTaskResult;
  final List<ImageUploadTask> uploadImageTaskResults;

  bool submitCalled = false;
  int submitCallCount = 0;
  final uploadedImages = <File>[];

  final submittedClientSubmissionIds = <String>[];
  final submittedContentSubmissions = <ContentSubmission>[];
  final submittedSubmissionAssets = <List<SubmissionAsset>>[];
  final submittedIdentities = <String>[];
  final uploadIdentities = <String?>[];

  @override
  Future<Result<void>> submit({
    required String clientSubmissionId,
    required ContentSubmission contentSubmission,
    required List<SubmissionAsset> submissionAssets,
    required String identity,
  }) async {
    submitCalled = true;
    submittedIdentities.add(identity);
    submitCallCount++;
    submittedClientSubmissionIds.add(clientSubmissionId);
    submittedContentSubmissions.add(contentSubmission);
    submittedSubmissionAssets.add(List.unmodifiable(submissionAssets));
    final thrownError = submitThrownError;
    // Intentionally exercises Command's non-Exception boundary.
    // ignore: only_throw_errors
    if (thrownError != null) throw thrownError;
    return submitResult;
  }

  @override
  ImageUploadTask uploadImageTask(File image, {required String? identity}) {
    uploadedImages.add(image);
    uploadIdentities.add(identity);
    return uploadImageTaskResults.isNotEmpty
        ? uploadImageTaskResults.removeAt(0)
        : uploadImageTaskResult;
  }

  @override
  void dispose() {}
}

/// A stub [ImageUploadTask] for tests that do not exercise the upload pipeline.
final class FakeImageUploadTask implements ImageUploadTask {
  FakeImageUploadTask.completed(Result<SubmissionAsset> result)
    : _result = Future.value(result),
      _pendingResult = null,
      _thrownError = null,
      _thrownStack = null;

  FakeImageUploadTask.pending()
    : _result = null,
      _pendingResult = Completer<Result<SubmissionAsset>>(),
      _thrownError = null,
      _thrownStack = null;

  FakeImageUploadTask.throwing(Object error, {StackTrace? stackTrace})
    : _result = null,
      _pendingResult = null,
      _thrownError = error,
      _thrownStack = stackTrace;

  final Future<Result<SubmissionAsset>>? _result;
  final Completer<Result<SubmissionAsset>>? _pendingResult;
  final Object? _thrownError;
  final StackTrace? _thrownStack;
  int cancelCallCount = 0;

  /// Completes a task created with [FakeImageUploadTask.pending].
  void complete(Result<SubmissionAsset> result) {
    _pendingResult?.complete(result);
  }

  @override
  Future<Result<SubmissionAsset>> get result => _thrownError == null
      ? _result ?? _pendingResult!.future
      : Future<Result<SubmissionAsset>>.error(_thrownError, _thrownStack);

  @override
  Stream<double> get progress => Stream<double>.value(1);

  @override
  void cancel() {
    cancelCallCount++;
  }
}

// ---------------------------------------------------------------------------
// FakeGuestIdentityRepository
// ---------------------------------------------------------------------------

/// A [GuestIdentityRepository] whose current session tests set directly.
///
/// Without a current identity, an unbound request signs in as
/// [signInIdentity], unless [signInResult] replaces that outcome.
final class FakeGuestIdentityRepository implements GuestIdentityRepository {
  FakeGuestIdentityRepository({
    String? currentIdentity,
    this.signInIdentity = 'test-guest',
    this.signInResult,
  }) : _currentIdentity = currentIdentity;

  final _changes = StreamController<void>.broadcast();
  String? _currentIdentity;

  @override
  String? get currentIdentity => _currentIdentity;

  /// Replaces the current session's account and announces the change.
  set currentIdentity(String? value) {
    _currentIdentity = value;
    _changes.add(null);
  }

  @override
  Stream<void> get identityChanges => _changes.stream;

  String signInIdentity;
  Result<String>? signInResult;
  int signInCalls = 0;

  /// When non-null, holds the next sign-in open until the test completes it.
  Completer<void>? pendingSignIn;

  /// The expected identity passed by each request, in order.
  final requestedBindings = <String?>[];

  @override
  Future<Result<String>> obtainIdentity({
    required String? expectedIdentity,
  }) async {
    requestedBindings.add(expectedIdentity);
    if (expectedIdentity != null) {
      return currentIdentity == expectedIdentity
          ? Result.success(expectedIdentity)
          : const Result.error(GuestIdentityUnavailableException());
    }
    if (currentIdentity != null) {
      return const Result.error(GuestIdentityUnavailableException());
    }
    signInCalls++;
    final pending = pendingSignIn;
    pendingSignIn = null;
    if (pending != null) await pending.future;
    final result = signInResult ?? Result.success(signInIdentity);
    if (result case Success<String>(:final value)) currentIdentity = value;
    return result;
  }
}

// ---------------------------------------------------------------------------
// ControllableSubmissionRepository
// ---------------------------------------------------------------------------

/// A [ContentSubmissionRepository] fake whose [submit] result is gated by a
/// fresh [Completer] per call. Used by widget tests that need to hold the
/// submit command in the running state until the test resolves it to
/// success or error.
///
/// [uploadImageTask] throws by default: the widget tests that consume this
/// fake run the submit pipeline with no assets, so any call to it indicates a
/// logic error. Pass a non-throwing [ImageUploadTask] via
/// [uploadImageTaskResult]
/// when a test actually needs the upload-image branch.
final class ControllableSubmissionRepository
    implements ContentSubmissionRepository {
  ControllableSubmissionRepository({
    this.uploadImageTaskResult,
    this.uploadImageTaskThrowMessage =
        'controllable repository tests run with no assets',
  });

  /// Optional task returned from [uploadImageTask]. When null, calling
  /// [uploadImageTask] throws with [uploadImageTaskThrowMessage].
  final ImageUploadTask? uploadImageTaskResult;

  /// Message used when [uploadImageTask] throws (i.e. when
  /// [uploadImageTaskResult] is null).
  final String uploadImageTaskThrowMessage;

  Completer<Result<void>>? _pending;
  int submitCallCount = 0;
  final submittedClientSubmissionIds = <String>[];
  final submittedContentSubmissions = <ContentSubmission>[];
  final submittedSubmissionAssets = <List<SubmissionAsset>>[];

  @override
  Future<Result<void>> submit({
    required String clientSubmissionId,
    required ContentSubmission contentSubmission,
    required List<SubmissionAsset> submissionAssets,
    required String identity,
  }) async {
    submitCallCount++;
    submittedClientSubmissionIds.add(clientSubmissionId);
    submittedContentSubmissions.add(contentSubmission);
    submittedSubmissionAssets.add(List.unmodifiable(submissionAssets));
    _pending = Completer<Result<void>>();
    return await _pending!.future;
  }

  /// Resolves the in-flight [submit] call (if any) with [result]. Safe to
  /// call when no submission is pending: it is a no-op in that case.
  void completeSubmission(Result<void> result) {
    final pending = _pending;
    _pending = null;
    pending?.complete(result);
  }

  @override
  ImageUploadTask uploadImageTask(File image, {required String? identity}) {
    final task = uploadImageTaskResult;
    if (task == null) {
      throw StateError(uploadImageTaskThrowMessage);
    }
    return task;
  }

  @override
  void dispose() {}
}

// ---------------------------------------------------------------------------
// FakeContentSubmissionDraftRepository
// ---------------------------------------------------------------------------

// ---------------------------------------------------------------------------
// FakeContentSubmissionStagedAssetRepository
// ---------------------------------------------------------------------------

/// Configurable local staged-asset repository fake for ViewModel tests.
final class FakeContentSubmissionStagedAssetRepository
    implements ContentSubmissionStagedAssetRepository {
  FakeContentSubmissionStagedAssetRepository({
    this.reconcileResult = const Result.success([]),
    this.removeResult = const Result.success(null),
    this.clearSessionResult = const Result.success(null),
    this.resolveResult,
    this.stagingDirectory,
  });

  Result<List<ContentSubmissionStagedAsset>> reconcileResult;
  Result<void> removeResult;
  Result<void> clearSessionResult;
  Result<File>? resolveResult;
  final Directory? stagingDirectory;
  Completer<Result<List<ContentSubmissionStagedAsset>>>? pendingReconcile;
  Completer<Result<ContentSubmissionStagedAsset>>? pendingAcquire;
  Completer<Result<void>>? pendingRemove;
  Completer<Result<void>>? pendingClearSession;
  Completer<Result<File>>? pendingResolve;
  int resolveCallCount = 0;
  final acquired =
      <({String clientSubmissionId, String digest, File source})>[];
  int reconcileCallCount = 0;
  final removed = <({String clientSubmissionId, String digest})>[];
  final clearedSessions = <String>[];

  @override
  Future<Result<ContentSubmissionStagedAsset>> acquire({
    required String clientSubmissionId,
    required String digest,
    required File source,
  }) async {
    acquired.add((
      clientSubmissionId: clientSubmissionId,
      digest: digest,
      source: source,
    ));
    final pending = pendingAcquire;
    pendingAcquire = null;
    if (pending != null) return await pending.future;
    final relativePath = '$clientSubmissionId/$digest';
    final root = stagingDirectory;
    if (root != null) {
      final staged = File('${root.path}/$relativePath');
      staged.parent.createSync(recursive: true);
      source.copySync(staged.path);
    }
    return Result.success(
      ContentSubmissionStagedAsset(
        clientSubmissionId: clientSubmissionId,
        digest: digest,
        relativePath: relativePath,
      ),
    );
  }

  @override
  Future<Result<void>> clearSession(String clientSubmissionId) async {
    clearedSessions.add(clientSubmissionId);
    final pending = pendingClearSession;
    pendingClearSession = null;
    if (pending != null) return await pending.future;
    return clearSessionResult;
  }

  @override
  Future<Result<List<ContentSubmissionStagedAsset>>> reconcileAndLoad(
    String? activeClientSubmissionId,
  ) async {
    reconcileCallCount++;
    final pending = pendingReconcile;
    pendingReconcile = null;
    if (pending != null) return await pending.future;
    return reconcileResult;
  }

  @override
  Future<Result<void>> remove({
    required String clientSubmissionId,
    required String digest,
  }) async {
    removed.add((clientSubmissionId: clientSubmissionId, digest: digest));
    final pending = pendingRemove;
    pendingRemove = null;
    if (pending != null) return await pending.future;
    return removeResult;
  }

  @override
  Future<Result<File>> resolveAbsolutePath(
    ContentSubmissionStagedAsset asset,
  ) async {
    resolveCallCount++;
    final pending = pendingResolve;
    pendingResolve = null;
    if (pending != null) return await pending.future;
    return resolveResult ??
        Result.success(
          File('${stagingDirectory?.path ?? '/staged'}/${asset.relativePath}'),
        );
  }
}

// ---------------------------------------------------------------------------
// FakeContentSubmissionDraftRepository
// ---------------------------------------------------------------------------

/// Create a fresh instance per test to avoid state bleed between tests.
final class FakeContentSubmissionDraftRepository
    implements ContentSubmissionDraftRepository {
  FakeContentSubmissionDraftRepository({
    this.loadDraftResult = const Result.success(null),
    this.saveDraftResult = const Result.success(null),
    this.clearDraftResult = const Result.success(null),
  });

  Result<ContentSubmissionDraft?> loadDraftResult;
  Result<void> saveDraftResult;
  Result<void> clearDraftResult;

  bool saveDraftCalled = false;
  int loadDraftCallCount = 0;
  int saveDraftCallCount = 0;
  bool clearDraftCalled = false;
  int clearDraftCallCount = 0;
  ContentSubmissionDraft? lastSavedState;

  /// When non-null, holds the next draft load open until the test completes it.
  Completer<Result<ContentSubmissionDraft?>>? pendingLoadDraft;

  /// When non-null, holds the next draft save open until the test completes it.
  Completer<Result<void>>? pendingSaveDraft;

  /// When non-null, holds the next draft clear open until the test completes
  /// it.
  Completer<Result<void>>? pendingClearDraft;

  @override
  Future<Result<ContentSubmissionDraft?>> loadDraft() async {
    loadDraftCallCount++;
    final pending = pendingLoadDraft;
    pendingLoadDraft = null;
    if (pending != null) return await pending.future;
    return loadDraftResult;
  }

  @override
  Future<Result<void>> saveDraft(ContentSubmissionDraft state) async {
    saveDraftCalled = true;
    saveDraftCallCount++;
    lastSavedState = state;
    final pending = pendingSaveDraft;
    pendingSaveDraft = null;
    if (pending != null) return await pending.future;
    return saveDraftResult;
  }

  @override
  Future<Result<void>> clearDraft() async {
    clearDraftCalled = true;
    clearDraftCallCount++;
    final pending = pendingClearDraft;
    pendingClearDraft = null;
    if (pending != null) return await pending.future;
    return clearDraftResult;
  }
}

// ---------------------------------------------------------------------------
// FakeSearchRepository
// ---------------------------------------------------------------------------

/// A [SearchRepository] fake that never exposes persisted search data.
final class FakeSearchRepository implements SearchRepository {
  FakeSearchRepository({
    this.pastSearchesResult = const Result.success([]),
    this.addToHistoryResult = const Result.success(null),
    this.removeFromHistoryResult = const Result.success(null),
    this.resultsByQueryResult = const Result.success([]),
    this.resultsByQueryHandler,
  });

  Result<List<String>> pastSearchesResult;
  Result<void> addToHistoryResult;
  Result<void> removeFromHistoryResult;
  Result<List<ContentBase>> resultsByQueryResult;

  /// Optional per-query execution control; defaults preserve existing behavior.
  Future<Result<List<ContentBase>>> Function(String)? resultsByQueryHandler;

  /// Optional history operations retain existing fake defaults when unset.
  Future<Result<List<String>>> Function()? historyReadHandler;
  Future<Result<void>> Function(String)? historyAddHandler;
  Future<Result<void>> Function(String)? historyRemoveHandler;
  final List<({String operation, String query})> historyWrites = [];
  final List<String> capturedQueries = [];
  int getPastSearchesCallCount = 0;
  int getResultsByQueryCallCount = 0;
  String? lastQuery;
  Completer<Result<List<String>>>? pendingGetPastSearches;
  Completer<Result<void>>? pendingAddToPastSearches;
  Completer<Result<void>>? pendingRemoveFromPastSearches;
  Completer<Result<List<ContentBase>>>? pendingGetResultsByQuery;

  @override
  Future<Result<void>> addToPastSearches(String text) {
    historyWrites.add((operation: 'add', query: text));
    return historyAddHandler?.call(text) ??
        pendingAddToPastSearches?.future ??
        Future.value(addToHistoryResult);
  }

  @override
  Future<Result<List<ContentBase>>> getResultsByQuery(String text) {
    getResultsByQueryCallCount++;
    lastQuery = text;
    capturedQueries.add(text);
    if (resultsByQueryHandler != null) return resultsByQueryHandler!(text);
    return pendingGetResultsByQuery?.future ??
        Future.value(resultsByQueryResult);
  }

  @override
  Future<Result<List<String>>> getPastSearches() async {
    getPastSearchesCallCount++;
    final result =
        await (historyReadHandler?.call() ??
            pendingGetPastSearches?.future ??
            Future.value(pastSearchesResult));
    return result.map(List.of);
  }

  @override
  Future<Result<void>> removeFromPastSearches(String text) {
    historyWrites.add((operation: 'remove', query: text));
    return historyRemoveHandler?.call(text) ??
        pendingRemoveFromPastSearches?.future ??
        Future.value(removeFromHistoryResult);
  }
}

// ---------------------------------------------------------------------------
// FakeWeatherApiClient
// ---------------------------------------------------------------------------

final class FakeWeatherApiClient extends WeatherApiClient {
  FakeWeatherApiClient({this.result})
    : super(logger: MockLogger(), httpClient: _NoopHttpClient());

  /// The result to return from [getCombinedWeatherForecast].
  ///
  /// When `null`, returns an error indicating the weather API is not needed
  /// in the current test — matching the `post_screen_test` variant.
  Result<CombinedWeatherForecastResponse>? result;
  Completer<Result<CombinedWeatherForecastResponse>>? pendingCombinedForecast;

  /// Optional per-coordinate response for deterministic forecast races.
  Future<Result<CombinedWeatherForecastResponse>> Function(double, double)?
  combinedForecastHandler;
  int getCombinedWeatherForecastCallCount = 0;
  final combinedForecastCoordinates = <(double, double)>[];

  @override
  Future<Result<CombinedWeatherForecastResponse>> getCombinedWeatherForecast(
    double latitude,
    double longitude, {
    String timezone = 'Europe/Rome',
  }) async {
    getCombinedWeatherForecastCallCount++;
    combinedForecastCoordinates.add((latitude, longitude));
    final handler = combinedForecastHandler;
    if (handler != null) return await handler(latitude, longitude);
    final pending = pendingCombinedForecast;
    if (pending != null) return await pending.future;
    return result ??
        Result.error(Exception('Weather not configured for this test'));
  }
}

/// Configurable server-time source shared by sync tests and UI harnesses.
final class FakeSyncCursorSource implements SyncCursorSource {
  FakeSyncCursorSource({Result<DateTime>? result})
    : result = result ?? Result.success(DateTime.utc(2026, 10, 12, 12));

  /// The response returned by the next cursor observation.
  Result<DateTime> result;

  /// Gates cursor settlement and raw failures before parallel preparation.
  Completer<Result<DateTime>>? pendingCursor;

  /// Number of cursor observations.
  int calls = 0;

  @override
  Future<Result<DateTime>> getCurrentCursor() {
    calls++;
    return pendingCursor?.future ?? Future.value(result);
  }
}
