import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:core' hide Error;
import 'dart:io' show File, FileSystemException;

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_submission.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:moliseis/utils/string_validator.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

/// Pairs a user selected [XFile] asset with its SHA-1 [String] digest for
/// deduplication.
typedef Asset = SubmissionImageCandidate;

/// A route-owned snapshot preparation and the originating handoff result.
typedef SubmissionExternalHandoff = ({
  Future<bool> ready,
  void Function({required bool accepted}) settle,
});

/// The fields, account and ordered image membership admitted for one send.
final class SubmitIntent {
  SubmitIntent._(this._form, this._account, this._issue, this._assets);

  final ContentSubmissionFormData _form;
  final String? _account;
  final EventTimeIssue? _issue;
  final Future<List<Asset>> _assets;
}

/// Outcome of an `addAsset` selection session.
///
/// [rejectedNames] lists file names that were skipped because they exceeded
/// [kCloudinaryMaxUploadBytes]. It is retained for logging and diagnostics;
/// UI messages must not expose those names. Under-limit files in the same
/// session are still added, while [rejectedForLimitCount] records files that
/// exceeded the total submission capacity.
final class AssetSelectionOutcome {
  /// Creates an outcome.
  const AssetSelectionOutcome({
    this.rejectedNames = const <String>[],
    this.rejectedForLimitCount = 0,
  }) : assert(
         rejectedForLimitCount >= 0,
         'rejectedForLimitCount cannot be negative',
       );

  /// Names of files skipped for being too large, in selection order.
  ///
  /// This diagnostic information must not be displayed in user-facing
  /// messages.
  final List<String> rejectedNames;

  /// Number of files skipped because the total asset limit was reached.
  final int rejectedForLimitCount;

  /// Whether any file in this session was rejected for being too large.
  bool get hasOversizedRejections => rejectedNames.isNotEmpty;

  /// Whether any file in this session was rejected for exceeding the asset
  /// limit.
  bool get hasAssetLimitRejections => rejectedForLimitCount > 0;

  /// Whether the selection had any soft rejection.
  bool get hasRejections => hasOversizedRejections || hasAssetLimitRejections;
}

class ContentSubmissionViewModel extends ChangeNotifier {
  ContentSubmissionViewModel({
    required Logger logger,
    required ContentSubmissionRepository contentSubmissionRepository,
    required GuestIdentityRepository guestIdentityRepository,
    ImagePicker? imagePicker,
    bool Function()? routeIsActive,
    SubmissionExternalHandoff? Function()? preparePicker,
    ContentSubmissionFormData? restoredFields,
    Iterable<Asset> restoredAssets = const [],
  }) : _logger = logger,
       _guestIdentityRepository = guestIdentityRepository,
       _contentSubmissionRepository = contentSubmissionRepository,
       _imagePicker = imagePicker ?? ImagePicker(),
       _routeIsActive = routeIsActive,
       _preparePicker = preparePicker,
       _state = restoredFields ?? ContentSubmissionFormData() {
    _assets.addAll(restoredAssets);
    _empty = ContentSubmissionFormData(
      clientSubmissionId: _state.clientSubmissionId,
    );
    _addAssetCommand = createResultCommandNoParam<AssetSelectionOutcome>(
      _addAsset,
      debugName: 'content_submission_add_asset',
    );
    _removeAssetAtCommand = createResultCommandNoParam<void>(
      () => _removeWork,
      debugName: 'content_submission_remove_asset',
    );
    _submitCommand = createResultCommandNoParam<void>(() async {
      final intent = _submitIntent!;
      try {
        return await _submit(intent);
      } finally {
        if (identical(_submitIntent, intent)) _submitIntent = null;
      }
    }, debugName: 'content_submission_submit');
    _cacheCommandSnapshots();
    for (final command in _commands) {
      command.results.addListener(_forwardCommandState);
      void forwardRunning() {
        if (_disposed) return;
        if (command.isRunningSync.value) {
          _forwardCommandState();
        } else {
          // command_it clears sync-running before its old run's finally.
          // Publish idle only after that stack, so a reentrant admission
          // cannot have its busy state cleared by the previous execution.
          scheduleMicrotask(_forwardCommandState);
        }
      }

      _runningForwarders[command] = forwardRunning;
      command.isRunningSync.addListener(forwardRunning);
    }
    _publishedIdentityUnavailable = boundIdentityUnavailable;
    _identitySubscription = guestIdentityRepository.identityChanges.listen(
      (_) => _publishIdentityAvailability(),
      // Auth stream failures are reported by the Auth owner; availability is
      // re-read on the next event.
      onError: (Object _) {},
    );
  }

  /// Maximum number of assets that a content submission can include.
  static const int maximumAssetCount = kMaximumSubmissionAssetCount;

  final SubmissionExternalHandoff? Function()? _preparePicker;

  bool _disposed = false;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_identitySubscription.cancel());
    for (final command in _commands) {
      command.results.removeListener(_forwardCommandState);
      command.isRunningSync.removeListener(_runningForwarders.remove(command)!);
      _disposeWhenSettled(command);
    }
    scheduleMicrotask(super.dispose);
  }

  final Logger _logger;
  final ContentSubmissionRepository _contentSubmissionRepository;
  final GuestIdentityRepository _guestIdentityRepository;
  late final StreamSubscription<void> _identitySubscription;
  bool _publishedIdentityUnavailable = false;
  final ImagePicker _imagePicker;
  final bool Function()? _routeIsActive;
  late String _pickerFormId;
  ContentSubmissionFormData _state;
  late ContentSubmissionFormData _empty;
  final _assets = <Asset>[];
  final EventTimePolicy _eventTimePolicy = EventTimePolicy();
  EventTimeIssue? _eventTimeIssue;
  late Future<void> _imageMutations = Future<void>.value();

  ContentSubmissionFormData get state => _state;
  bool get hasUnsavedChanges =>
      _assets.isNotEmpty ||
      _state != _empty.copyWith(boundIdentity: _state.boundIdentity);

  /// Whether the form is bound to an account whose session is no longer on
  /// this device. A session awaiting or failing a refresh is still available.
  bool get boundIdentityUnavailable {
    final bound = _state.boundIdentity;
    return bound != null && _guestIdentityRepository.currentIdentity != bound;
  }

  void _publishIdentityAvailability() {
    if (_disposed) return;
    if (boundIdentityUnavailable != _publishedIdentityUnavailable) _emit();
  }

  UnmodifiableListView<Asset> get assets => UnmodifiableListView(_assets);

  bool get isEvent => _state.eventDates.enabled;
  EventCalendarDate? get startCalendarDate =>
      _state.eventDates.startCalendarDate;

  /// Whether the event has no meaningful initial clock.
  bool get allDay => _state.eventDates.allDay;

  EventClockTime? get startClockTime {
    final start = _state.eventDates.startInstantUtc;
    return allDay || start == null
        ? null
        : _eventTimePolicy.clockTimeForUtc(start);
  }

  EventCalendarDate? get endCalendarDate => _state.eventDates.endCalendarDate;

  EventTimeIssue? get eventTimeIssue => _eventTimeIssue;

  int get _remainingAssetCapacity {
    final capacity = maximumAssetCount - _assets.length;
    return capacity > 0 ? capacity : 0;
  }

  late final ResultCommand<void, AssetSelectionOutcome> _addAssetCommand;
  late final ResultCommand<void, void> _removeAssetAtCommand;
  late final ResultCommand<void, void> _submitCommand;

  late Future<Result<void>> _removeWork;
  SubmitIntent? _submitIntent;
  bool _awaitingProgress = false;
  final _runningForwarders = <ResultCommand<void, dynamic>, VoidCallback>{};

  late commands.CommandResult<void, Result<AssetSelectionOutcome>?>
  _addAssetSnapshot;
  late commands.CommandResult<void, Result<void>?> _removeAssetAtSnapshot;
  late commands.CommandResult<void, Result<void>?> _submitSnapshot;

  commands.CommandResult<void, Result<AssetSelectionOutcome>?>
  get addAssetSnapshot => _addAssetSnapshot;
  commands.CommandResult<void, Result<void>?> get removeAssetAtSnapshot =>
      _removeAssetAtSnapshot;
  commands.CommandResult<void, Result<void>?> get submitSnapshot =>
      _submitSnapshot;

  bool get isAddingAsset => !_disposed && _addAssetCommand.isRunningSync.value;
  bool get isRemovingAsset =>
      !_disposed && _removeAssetAtCommand.isRunningSync.value;
  bool get isSubmitting =>
      !_disposed && (_awaitingProgress || _submitCommand.isRunningSync.value);

  List<ResultCommand<void, dynamic>> get _commands => [
    _addAssetCommand,
    _removeAssetAtCommand,
    _submitCommand,
  ];

  void _cacheCommandSnapshots() {
    _addAssetSnapshot = _addAssetCommand.results.value;
    _removeAssetAtSnapshot = _removeAssetAtCommand.results.value;
    _submitSnapshot = _submitCommand.results.value;
  }

  void _forwardCommandState() {
    if (_disposed) return;
    _cacheCommandSnapshots();
    notifyListeners();
  }

  Future<T> _queueImageMutation<T>(FutureOr<T> Function() action) {
    final work = _imageMutations.then((_) => action());
    // Each caller observes its own failure. Release the queue either way.
    _imageMutations = work.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return work;
  }

  bool _owns(String id) =>
      !_disposed &&
      _state.clientSubmissionId == id &&
      (_routeIsActive?.call() ?? true);

  bool requestAddAsset() {
    if (!_owns(_state.clientSubmissionId) || isAddingAsset) {
      return false;
    }
    _pickerFormId = _state.clientSubmissionId;
    _addAssetCommand.run();
    return true;
  }

  bool requestRemoveAssetAt(int index) {
    if (!_owns(_state.clientSubmissionId) || isRemovingAsset) return false;
    final id = _state.clientSubmissionId;
    if (index < 0 || index >= _assets.length) {
      _removeWork = Future.value(
        Result.error(Exception(RangeError.index(index, _assets))),
      );
    } else {
      final digest = _assets[index].digest;
      _removeWork = _queueImageMutation(() {
        if (_owns(id)) {
          _assets.removeWhere((asset) => asset.digest == digest);
          _emit();
        }
        return const Result.success(null);
      });
    }
    _removeAssetAtCommand.run();
    return true;
  }

  /// Takes the fields now and seals membership after earlier queued mutations.
  SubmitIntent? reserveSubmit() {
    if (!_owns(_state.clientSubmissionId) || isSubmitting) return null;
    final intent = SubmitIntent._(
      _state,
      _guestIdentityRepository.currentIdentity,
      _eventTimeIssue,
      _queueImageMutation(() => List<Asset>.unmodifiable(_assets)),
    );
    _submitIntent = intent;
    _awaitingProgress = true;
    _emit();
    return intent;
  }

  bool commitSubmit(SubmitIntent intent) {
    if (_disposed || !_awaitingProgress || !identical(intent, _submitIntent)) {
      return false;
    }
    _awaitingProgress = false;
    _submitCommand.run();
    return true;
  }

  void cancelSubmit(SubmitIntent intent) {
    if (!_awaitingProgress || !identical(intent, _submitIntent)) return;
    _awaitingProgress = false;
    _submitIntent = null;
    _emit();
  }

  bool requestSubmit() {
    final intent = reserveSubmit();
    if (intent == null) return false;
    commitSubmit(intent);
    return true;
  }

  void discardUnavailableForm() {
    if (_owns(_state.clientSubmissionId) &&
        !isSubmitting &&
        boundIdentityUnavailable) {
      _reset();
    }
  }

  void _reset() {
    _state = ContentSubmissionFormData();
    _empty = _state;
    _assets.clear();
    _eventTimeIssue = null;
    _emit();
  }

  void _disposeWhenSettled<T>(ResultCommand<void, T> command) {
    var queued = false;
    var invalidated = false;
    var released = false;
    late VoidCallback onRunningChanged;
    void requestCleanup() {
      if (queued || released) return;
      queued = true;
      invalidated = false;
      scheduleMicrotask(() {
        unawaited(
          Future<void>(() {
            queued = false;
            if (released || command.isRunningSync.value) return;
            if (invalidated) {
              requestCleanup();
              return;
            }
            command.isRunningSync.removeListener(onRunningChanged);
            released = true;
            command.dispose();
          }),
        );
      });
    }

    onRunningChanged = () {
      invalidated = true;
      if (!command.isRunningSync.value) requestCleanup();
    };
    command.isRunningSync.addListener(onRunningChanged);
    if (!command.isRunningSync.value) requestCleanup();
  }

  Future<Result<AssetSelectionOutcome>> _addAsset() async {
    const noSelection = Result.success(AssetSelectionOutcome());
    final id = _pickerFormId;
    if (!_owns(id) || _remainingAssetCapacity == 0) return noSelection;
    try {
      final handoff = _preparePicker?.call();
      late final List<XFile> selected;
      try {
        if (handoff != null && !await handoff.ready) return noSelection;
        if (!_owns(id)) return noSelection;
        // A duplicate must not hide a later eligible image in the same batch.
        selected = await _imagePicker.pickMultipleMedia(
          limit: maximumAssetCount,
        );
      } finally {
        handoff?.settle(accepted: true);
      }
      if (!_owns(id)) return noSelection;
      return await _queueImageMutation(() async {
        if (!_owns(id)) return noSelection;
        final intake = await intakeSubmissionImages(
          candidates: selected,
          existingDigests: _assets.map((asset) => asset.digest),
          availableCapacity: _remainingAssetCapacity,
          isCurrent: () => _owns(id),
          onFailure: (error, stackTrace) => _logger.log(
            const ContentSubmissionAssetAddFailed(),
            error: error,
            stackTrace: stackTrace,
          ),
        );
        if (intake == null || !_owns(id)) return noSelection;
        if (intake case Error<SubmissionImageIntakeResult>(:final error)) {
          return Result.error(error);
        }
        final outcome = (intake as Success<SubmissionImageIntakeResult>).value;
        _assets.addAll(outcome.accepted);
        if (outcome.oversizedNames.isNotEmpty) {
          _logger.log(
            ContentSubmissionAssetSkippedTooLarge(
              rejectedNames: outcome.oversizedNames,
            ),
          );
        }
        if (outcome.fileError case final error?) return Result.error(error);
        return Result.success(
          AssetSelectionOutcome(
            rejectedNames: outcome.oversizedNames,
            rejectedForLimitCount: outcome.rejectedForCapacityCount,
          ),
        );
      });
    } on PlatformException catch (error, stack) {
      _logger.log(
        const ContentSubmissionAssetAddFailed(),
        error: error,
        stackTrace: stack,
      );
      return Result.error(error);
    } on FileSystemException catch (error, stack) {
      _logger.log(
        const ContentSubmissionAssetAddFailed(),
        error: error,
        stackTrace: stack,
      );
      return Result.error(error);
    }
  }

  void _emit() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void notifyListeners() {
    // Every publication records the availability it shows.
    _publishedIdentityUnavailable = boundIdentityUnavailable;
    super.notifyListeners();
  }

  void setCategory(ContentCategory? category) {
    _state = _state.copyWith(category: category);
    _emit();
  }

  void setCity(String? city) {
    _state = _state.copyWith(city: city);
    _emit();
  }

  void setName(String? name) {
    _state = _state.copyWith(name: name);
    _emit();
  }

  /// Stores matching plain-text and Delta description projections in one
  /// update.
  ///
  /// A single emission ensures both projections appear together in the same
  /// live snapshot.
  void setDescription({
    required String? description,
    required List<Map<String, dynamic>>? descriptionDelta,
  }) {
    _state = _state.copyWith(
      description: description,
      descriptionDelta: descriptionDelta,
    );
    _emit();
  }

  /// Changes precision without restoring an old or technical clock.
  void setAllDay({required bool allDay}) {
    _applyEventEdit(
      _eventTimePolicy.changeAllDay(_state.eventDates, allDay: allDay),
    );
  }

  void setEventEnabled({required bool enabled}) {
    _state = _state.copyWith(
      eventDates: enabled
          ? _eventTimePolicy.enable(_state.eventDates)
          : _eventTimePolicy.disable(_state.eventDates),
    );
    _eventTimeIssue = null;
    _emit();
  }

  /// Updates the selected semantic start calendar day.
  void setStartCalendarDate(EventCalendarDate date) {
    final draft = _eventTimePolicy.enable(_state.eventDates);
    _applyEventEdit(_eventTimePolicy.changeStartCalendarDate(draft, date));
  }

  /// Updates the selected semantic inclusive end calendar day.
  void setEndCalendarDate(EventCalendarDate date) {
    _applyEventEdit(
      _eventTimePolicy.changeEndCalendarDate(
        _eventTimePolicy.enable(_state.eventDates),
        date,
      ),
    );
  }

  /// Updates the selected semantic start clock time.
  void setStartClockTime(EventClockTime time) {
    final draft = _eventTimePolicy.enable(_state.eventDates);
    _applyEventEdit(_eventTimePolicy.changeStartClockTime(draft, time));
  }

  void _applyEventEdit(EventTimeEditResult result) {
    _state = _state.copyWith(eventDates: result.draft);
    _eventTimeIssue = result.issue;
    _emit();
  }

  /// Publishes a persistence-blocking event-time issue for the controlled UI.
  ///
  /// Returns whether the current temporal draft is eligible for submission.
  /// The issue is transient and is cleared by the next valid temporal edit.
  bool validateEventTimeForSubmission() {
    final issue =
        _eventTimeIssue ??
        _eventTimePolicy.validateForPersistence(_state.eventDates);
    if (issue == null) return true;

    if (_eventTimeIssue != issue) {
      _eventTimeIssue = issue;
      if (!_disposed) {
        notifyListeners();
      }
    }
    return false;
  }

  void setUserEmail(String? userEmail) {
    _state = _state.copyWith(userEmail: userEmail);
    _emit();
  }

  void setUserName(String? userName) {
    _state = _state.copyWith(userName: userName);
    _emit();
  }

  void setAcceptedTerms({required bool? value}) {
    _state = _state.copyWith(acceptedTerms: value);
    _emit();
  }

  /// Uses the captured fields and membership for this attempt only.
  Future<Result<void>> _submit(SubmitIntent intent) async {
    final form = intent._form;
    final id = form.clientSubmissionId;
    final assets = await intent._assets;
    if (!_owns(id)) return const Result.success(null);
    final issue =
        intent._issue ??
        _eventTimePolicy.validateForPersistence(form.eventDates);
    if (issue != null) {
      if (_state == form && _eventTimeIssue != issue) {
        _eventTimeIssue = issue;
        _emit();
      }
      return Result.error(Exception('Cannot submit: invalid event time.'));
    }
    final city = form.city;
    final name = form.name;
    final email = form.userEmail;
    final author = form.userName;
    if (city == null || name == null || email == null || author == null) {
      final missing = <String>[
        if (city == null) 'city',
        if (name == null) 'name',
        if (email == null) 'userEmail',
        if (author == null) 'userName',
      ];
      return Result.error(
        Exception(
          'Cannot submit: required field${missing.length == 1 ? '' : 's'} '
          '${missing.join(', ')} '
          '${missing.length == 1 ? 'is' : 'are'} missing.',
        ),
      );
    }
    final obtained = await _guestIdentityRepository.obtainIdentity(
      expectedIdentity: form.boundIdentity ?? intent._account,
    );
    if (!_owns(id)) return const Result.success(null);
    if (obtained case Error<String>(:final error)) {
      if (error is GuestIdentityUnavailableException) _emit();
      return Result.error(error);
    }
    final identity = (obtained as Success<String>).value;
    if (form.boundIdentity == null) {
      _state = _state.copyWith(boundIdentity: identity);
      _emit();
    }
    final uploaded = <SubmissionAsset>[];
    for (final entry in assets) {
      if (!_owns(id)) return const Result.success(null);
      final result = await _contentSubmissionRepository
          .uploadImageTask(File(entry.file.path), identity: identity)
          .result;
      switch (result) {
        case Success<SubmissionAsset>(:final value):
          uploaded.add(value);
        case Error<SubmissionAsset>(:final error):
          return Result.error(error);
      }
    }
    if (!_owns(id)) return const Result.success(null);
    final result = await _contentSubmissionRepository.submit(
      clientSubmissionId: id,
      contentSubmission: ContentSubmission(
        category: form.category,
        city: city,
        name: name,
        description: form.description,
        descriptionDelta: form.descriptionDelta,
        allDay: form.eventDates.allDay,
        startDate: form.eventDates.startInstantUtc,
        endDate: form.eventDates.endInstantUtc,
        userEmail: email,
        userName: author,
      ),
      submissionAssets: List<SubmissionAsset>.unmodifiable(uploaded),
      identity: identity,
    );
    if (result is Success<void> && _owns(id)) _reset();
    return result;
  }

  bool validateEmail(String? text) => StringValidator.isValidEmail(text);
}
