import 'dart:async';
import 'dart:io' show File;

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_fields.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

typedef _SaveDraft = ({
  AdminSubmissionInput? input,
  Exception? error,
  AdminEditorSnapshot snapshot,
  List<AdminSelectedAsset> assets,
  AdminRemoteBaseline? baseline,
  int? remoteRevision,
  AdminEditorActivation? activation,
});

/// How far the last Save went. What blocks the editor is not repeated here.
enum AdminSaveProgress {
  notStarted,
  fields,
  adoption,
  upload,
  association,

  /// Everything was saved and read again.
  completed,

  /// The fields are saved, but not all photos or not the last read.
  partial,
  failed,
}

/// Remote and moderation evidence owned by one exact installed editing target.
final class _InstalledEditorContext {
  _InstalledEditorContext({this.activation, this.authority});

  final AdminEditorActivation? activation;
  final AdminAuthority? authority;

  /// Whether the last admitted Load started without any available detail.
  /// Fixed at admission: publication precedes the release of its reservation.
  bool firstRead = false;

  _SaveDraft? lastSaveAttempt;
}

/// Application-owned Admin editor, composed with the exact-owner local session.
class AdminSubmissionEditorViewModel extends ChangeNotifier {
  /// Creates an editor owned by [editorSession] under live [auth] authority.
  ///
  /// It opens nothing until [activate] installs a create or edit owner.
  AdminSubmissionEditorViewModel({
    required AdminContentSubmissionRepository repository,
    required ContentSubmissionRepository contentSubmissionRepository,
    required AdminEditorSession editorSession,
    required AdminAuthViewModel auth,
    ImagePicker? imagePicker,
  }) : _editorSession = editorSession,
       _auth = auth,
       _repository = repository,
       _contentSubmissionRepository = contentSubmissionRepository,
       _imagePicker = imagePicker ?? ImagePicker(),
       _context = _InstalledEditorContext() {
    operations = AdminEditorOperations(
      session: _editorSession,
      admissionOpen: () =>
          !_revoked && activation != null && _exitReview == null,
      notify: _notifyListeners,
    );
    fields = AdminEditorFields(
      session: _editorSession,
      operations: operations,
      isCurrent: _authority,
      notify: _notifyListeners,
    );
    // Subscribes directly so revocation precedes deferred Provider rebuilds.
    auth.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  final AdminContentSubmissionRepository _repository;
  final ContentSubmissionRepository _contentSubmissionRepository;
  final ImagePicker _imagePicker;

  /// The seven operations, one at a time.
  late final AdminEditorOperations operations;

  /// The editable fields and their rules.
  late final AdminEditorFields fields;

  final AdminEditorSession _editorSession;
  final AdminAuthViewModel _auth;
  int _generation = 0;
  bool _revoked = false;
  _InstalledEditorContext _context;
  AdminEditorExitReview? _exitReview;

  /// Current local activation, captured when establishing rendered callbacks.
  AdminEditorActivation? get activation {
    final installed = _context.activation;
    return _editorSession.isActivationCurrent(installed) ? installed : null;
  }

  /// Original authenticated owner, independently of contributor identity.
  String? get accountId => activation?.owner.accountId;

  /// Stable local UUID, retained after Create adoption.
  String? get sessionId => activation?.owner.sessionId;

  /// Current persisted target, including an adopted Create identity.
  int? get submissionId => activation?.owner.submissionId;

  /// Whether the supplied rendered callback still owns this exact activation.
  bool isActivationCurrent(AdminEditorActivation? token) {
    if (_disposed || _revoked) return false;
    return activation != null && _editorSession.isActivationCurrent(token);
  }

  bool _authority(AdminEditorActivation? token) =>
      _auth.ownsLiveAuthority(_context.authority) && isActivationCurrent(token);

  bool _obsolete(int generation) =>
      _disposed ||
      _revoked ||
      generation != _generation ||
      !_auth.ownsLiveAuthority(_context.authority);

  void _onAuthChanged() {
    final active = _context.authority;
    if (!_auth.isAdmin ||
        (active != null && !identical(_auth.authority, active))) {
      revoke();
    }
  }

  bool _authorityCurrent(AdminAuthority? authority, String accountId) =>
      authority != null &&
      _auth.ownsLiveAuthority(authority) &&
      authority.accountId == accountId;

  /// Synchronously removes every old continuation's publication authority.
  void revoke({bool notify = true}) {
    if (_disposed) return;
    _generation++;
    _revoked = true;
    _abandonPicker();
    _activeImageUploadTask?.cancel();
    _editorSession.revoke();
    _context = _InstalledEditorContext();
    _clearPresentation();
    if (notify) _notifyListeners();
  }

  /// Installs the owner of the newly opened editor.
  Result<void> activate({
    required String accountId,
    int? submissionId,
    bool Function()? ownerValid,
  }) {
    final authority = _auth.authority;
    final generation = _generation;
    bool valid() =>
        !_disposed &&
        generation == _generation &&
        _authorityCurrent(authority, accountId) &&
        (ownerValid?.call() ?? true);
    if (!valid()) return editorUnavailable();
    final previous = activation?.owner;
    if (previous?.accountId == accountId &&
        previous?.submissionId == submissionId &&
        !_revoked) {
      return const Result.success(null);
    }
    if (!_revoked && (!operations.isIdle || _exitReview != null)) {
      return Result.error(Exception('Attendi l’operazione corrente.'));
    }
    final result = _editorSession.activate(
      AdminEditorOwner(accountId: accountId, submissionId: submissionId),
    );
    if (result is Error<void>) return result;
    final installed = _editorSession.captureActivation();
    if (installed == null ||
        installed.owner.accountId != accountId ||
        installed.owner.submissionId != submissionId) {
      return editorUnavailable();
    }
    _generation++;
    _revoked = false;
    _context = _InstalledEditorContext(
      activation: installed,
      authority: authority,
    );
    _clearPresentation();
    _hydrationRevision++;
    _notifyListeners();
    return const Result.success(null);
  }

  void _clearPresentation() {
    _exitReview = null;
    fields.clearEventTimeIssue();
    _saveProgress = AdminSaveProgress.notStarted;
    operations.retire();
  }

  /// Whether closing would discard live work.
  bool get hasDiscardableWork =>
      _editorSession.state?.hasDiscardableWork ?? false;

  /// A selected photo can be removed only by its current editing context.
  bool get canRemoveSelectedPhoto => _canAdmit;

  bool get _localExitStable {
    if (pickerWaiting) return false;
    // A first read has nothing to lose, unless local work appeared meanwhile.
    if (operations.load.isOwned) {
      return _context.firstRead && !hasDiscardableWork;
    }
    return !_editorSession.hasPendingLocalWork;
  }

  /// Whether an ordinary exit can reserve the initialized, settled editor.
  bool get canRequestExit =>
      !_disposed &&
      !_revoked &&
      activation != null &&
      _localExitStable &&
      !operations.mutationOwned &&
      _exitReview == null;

  /// Whether one private exit decision currently owns action admission.
  bool get exitDecisionPending => _exitReview != null;

  /// Reserves one decision and captures its immutable local review context.
  AdminEditorExitReview? beginExitDecision(AdminEditorActivation? activation) {
    if (!_authority(activation) || activation == null || !canRequestExit) {
      return null;
    }
    final review = _editorSession.captureExitReview(activation);
    if (review == null) return null;
    _exitReview = review;
    _notifyListeners();
    return review;
  }

  /// Releases only the supplied decision, never a replacement reservation.
  ///
  /// A detaching router binding uses `notify: false` during Navigator rebuild;
  /// its replacement publishes independently after activation. Ordinary
  /// cancellation still notifies the retained editor immediately.
  void endExitDecision(AdminEditorExitReview review, {bool notify = true}) {
    if (!identical(_exitReview, review)) return;
    _exitReview = null;
    if (notify) _notifyListeners();
  }

  bool _ownsExitDecision(AdminEditorExitReview review) =>
      identical(_exitReview, review) && _authority(review.activation);

  /// Rechecks reviewed field and baseline facts before a local exit action.
  bool isExitReviewCurrent(AdminEditorExitReview review) =>
      _ownsExitDecision(review) && _editorSession.isExitReviewCurrent(review);

  /// Last reconciliation result still owned by its originating presentation.
  commands.CommandResult<void, Result<void>?> get reconcileSnapshot =>
      operations.reconcile.snapshot;

  /// Identity of the most recently admitted local reconciliation.
  int? get reconcileExecutionId => operations.reconcile.executionId;

  /// Why remote changes are not allowed, or null.
  AdminEditorBlock? get block => _editorSession.state?.block;

  /// Whether Save, photos and moderation would be refused.
  bool get changesBlocked => _editorSession.state?.changesBlocked ?? true;

  /// Whether an earlier field write still has no confirmed outcome.
  bool get hasPendingWrite => _editorSession.state?.fieldWriteIntent != null;

  /// Choices obey the existing mutation lane and unresolved-intent barrier.
  bool canReconcile(
    AdminRemoteComparison comparison, {
    required bool acceptRemote,
  }) =>
      _editorSession.isComparisonCurrent(comparison) &&
      _canAdmit &&
      !hasPendingWrite &&
      (acceptRemote ||
          comparison.remote.status == AdminSubmissionStatus.pending);

  /// Reserves one explicit local-only reconciliation; never navigates or Saves.
  bool requestReconcile(
    AdminRemoteComparison comparison, {
    required bool acceptRemote,
    required AdminEditorActivation? activation,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false ||
        !_authority(activation) ||
        !canReconcile(comparison, acceptRemote: acceptRemote)) {
      return false;
    }
    final generation = _generation;
    bool current() =>
        !_obsolete(generation) &&
        _authority(activation) &&
        ownerValid?.call() != false;
    return operations.admit(operations.reconcile, () async {
      if (!current()) return editorUnavailable<void>();
      final result = _editorSession.reconcile(
        comparison,
        acceptRemote: acceptRemote,
      );
      if (result is Success<void>) {
        if (acceptRemote) _hydrationRevision++;
        _notifyListeners();
      }
      return result;
    }, ownerValid: current);
  }

  /// Qualifies a known association against the current complete asset list.
  bool isSelectedAssociationUnavailable(AdminSelectedAsset asset) {
    final association = asset.progress?.association;
    if (association == null) return false;
    return !assets.contains(association);
  }

  AdminSaveProgress _saveProgress = AdminSaveProgress.notStarted;

  /// How far the last Save went, separate from command admission.
  AdminSaveProgress get saveProgress => _saveProgress;

  /// Live selected files awaiting remote acknowledgement.
  List<AdminSelectedAsset> get selectedAssets =>
      _editorSession.state?.assets ?? const [];
  ImageUploadTask? _activeImageUploadTask;
  ({Object? source, Completer<void> retired})? _nativePicker;

  /// Whether this Admin request is awaiting its original native callback.
  bool get pickerWaiting => _nativePicker != null;

  /// Ends the pending native result reservation from a departing presentation.
  void retirePickerPresentation(Object source) {
    if (identical(_nativePicker?.source, source)) _abandonPicker();
  }

  /// Settles only the local reservation. Native work may still finish.
  void _abandonPicker() {
    final request = _nativePicker;
    _nativePicker = null;
    request?.retired.complete();
  }

  /// Resolves the picker file for an owner-checked preview.
  Future<Result<File>> selectedAssetFile(AdminSelectedAsset asset) =>
      Future.value(_editorSession.resolveAssetFile(asset));

  /// Removes only a captured selected image while no mutation owns it.
  bool requestRemoveSelectedAsset(
    AdminSelectedAsset asset, {
    required AdminEditorActivation? activation,
  }) {
    if (!_authority(activation) || !canRemoveSelectedPhoto) return false;
    final ownerGeneration = _generation;
    return operations.admit(operations.deleteAsset, () async {
      if (_obsolete(ownerGeneration) || !_authority(activation)) {
        return editorUnavailable<void>();
      }
      final result = _editorSession.remove(asset);
      if (!_obsolete(ownerGeneration)) _notifyListeners();
      return result;
    });
  }

  var _disposed = false;

  /// Whether an assertion ended all admission until the app restarts.
  bool get admissionStopped => operations.stopped;

  /// Current editor context for correlating dialog confirmations.
  int get editorRevision => _editorSession.revision;

  /// Whether this owner has revoked admission and publication authority.
  bool get isDisposed => _disposed;

  int _hydrationRevision = 0;

  /// Only an explicit backend reload replaces field widget state.
  int get hydrationRevision => _hydrationRevision;

  /// Whether an external source proposed this submission. It locks the event
  /// type and adds no condition to Save, Publish or Reject.
  bool get isImported => _detail?.imported ?? false;

  /// Whether this route edits an existing persisted submission.
  bool get isEditMode => submissionId != null;

  /// Selected content category, which is normalized on save when absent.
  ContentCategory? get category => fields.category;

  /// Whether the persisted category is concrete enough for publication.
  bool get hasPublishableCategory => fields.hasPublishableCategory;

  /// Editable municipality value.
  String? get city => fields.city;

  /// Editable place or event name.
  String? get name => fields.name;

  /// Editable plain-text description projection.
  String? get description => fields.description;

  /// Editable rich-text Delta projection.
  List<Map<String, dynamic>>? get descriptionDelta => fields.descriptionDelta;

  /// Event temporal state shared with the public editor.
  EventDateDraft get eventDates => fields.eventDates;

  /// Exact UTC event start used at the save boundary.
  DateTime? get startDate => fields.startDate;

  /// Exact UTC event end used at the save boundary.
  DateTime? get endDate => fields.endDate;

  /// Whether the controlled temporal draft identifies an event.
  bool get isEvent => fields.isEvent;

  /// Selected Rome calendar day for the event start.
  EventCalendarDate? get startCalendarDate => fields.startCalendarDate;

  /// Whether the event has no meaningful initial clock.
  bool get allDay => fields.allDay;

  /// Selected meaningful Rome start clock time when resolved.
  EventClockTime? get startClockTime => fields.startClockTime;

  /// Selected Rome calendar day for the inclusive event end.
  EventCalendarDate? get endCalendarDate => fields.endCalendarDate;

  /// Transient validation issue from an attempted temporal edit.
  EventTimeIssue? get eventTimeIssue => fields.eventTimeIssue;

  /// Raw editable latitude draft text.
  ///
  /// May be empty, partial, or invalid while the user types; validation
  /// happens at save time and in the location widget.
  String get latitudeText => fields.latitudeText;

  /// Raw editable longitude draft text.
  String get longitudeText => fields.longitudeText;

  /// Current moderation state for an existing submission.
  AdminSubmissionStatus? get status => _detail?.status;

  /// Durable promotion linkage of the loaded submission, when promoted.
  AdminSubmissionPromotion? get promotion => _detail?.promotion;

  /// Whether this editor's content can currently be modified at all.
  ///
  /// Create mode is always editable; an existing submission stays editable
  /// only while it is pending. Accepted and rejected rows are read-only.
  bool get isEditable =>
      !_revoked && (!isEditMode || status == AdminSubmissionStatus.pending);

  /// Timestamp at which the loaded submission was created.
  DateTime? get createdAt => _detail?.createdAt;

  /// Timestamp at which the loaded submission was last modified.
  DateTime? get modifiedAt => _detail?.modifiedAt;

  AdminSubmission? get _detail => _editorSession.state?.detail;

  /// Persisted assets from the loaded detail and confirmed asset mutations.
  List<AdminSubmissionAsset> get assets => _detail?.assets ?? const [];

  /// Whether edit-mode detail data has successfully loaded.
  bool get hasLoadedDetail => _detail != null;

  /// Whether a detail request is in progress.
  bool get loading => operations.load.isRunning;

  /// Whether edits have not yet been saved.
  bool get isDirty {
    final state = _editorSession.state;
    if (state == null) return false;
    return state.remoteBaseline == null ||
        !state.current.sameRemoteProjection(state.remoteBaseline!.snapshot) ||
        state.assets.isNotEmpty ||
        state.fieldWriteIntent != null;
  }

  /// Whether an asset add or delete operation is in progress.
  bool get assetMutationRunning =>
      operations.addAsset.isRunning || operations.deleteAsset.isRunning;

  /// Whether an admitted operation can mutate the editor or its submission.
  bool get operationRunning => operations.mutationRunning;

  bool get _canAdmit => operations.canAdmit;

  void setCategory(
    ContentCategory? category, {
    required AdminEditorActivation? activation,
  }) => fields.setCategory(category, activation: activation);
  void setCity(String? city, {required AdminEditorActivation? activation}) =>
      fields.setCity(city, activation: activation);
  void setName(String? name, {required AdminEditorActivation? activation}) =>
      fields.setName(name, activation: activation);
  void setDescription({
    required String? description,
    required List<Map<String, dynamic>>? descriptionDelta,
    required AdminEditorActivation? activation,
  }) => fields.setDescription(
    description: description,
    descriptionDelta: descriptionDelta,
    activation: activation,
  );
  void setAllDay({
    required bool allDay,
    required AdminEditorActivation? activation,
  }) => fields.setAllDay(allDay: allDay, activation: activation);
  void setEventEnabled({
    required bool enabled,
    required AdminEditorActivation? activation,
  }) => fields.setEventEnabled(enabled: enabled, activation: activation);
  void setStartCalendarDate(
    EventCalendarDate date, {
    required AdminEditorActivation? activation,
  }) => fields.setStartCalendarDate(date, activation: activation);
  void setStartClockTime(
    EventClockTime time, {
    required AdminEditorActivation? activation,
  }) => fields.setStartClockTime(time, activation: activation);
  void setEndCalendarDate(
    EventCalendarDate date, {
    required AdminEditorActivation? activation,
  }) => fields.setEndCalendarDate(date, activation: activation);
  bool validateEventTimeForSave() => fields.validateEventTime();
  void setLatitudeText(
    String value, {
    required AdminEditorActivation? activation,
  }) => fields.setLatitudeText(value, activation: activation);
  void setLongitudeText(
    String value, {
    required AdminEditorActivation? activation,
  }) => fields.setLongitudeText(value, activation: activation);
  void setCoordinates(
    double latitude,
    double longitude, {
    required AdminEditorActivation? activation,
  }) => fields.setCoordinates(latitude, longitude, activation: activation);

  /// Last authorized load state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get loadSnapshot =>
      operations.load.snapshot;

  /// Identity of the last admitted load execution.
  int? get loadExecutionId => operations.load.executionId;

  /// Whether load can synchronously reserve its operation.
  bool get canRequestLoad => _canAdmit;

  /// Last authorized save state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get saveSnapshot =>
      operations.save.snapshot;

  /// Identity of the last admitted save execution.
  int? get saveExecutionId => operations.save.executionId;

  /// Whether save can synchronously reserve its operation.
  bool get canRequestSave => _canAdmit && !changesBlocked;

  bool get _writeRetryAllowed => switch (block) {
    AdminEditorUnknownOutcome(:final retryAllowed) => retryAllowed,
    _ => false,
  };

  /// Whether explicit continuation can retain captured fields and images.
  bool get canResumeCapturedSave {
    final pending = _editorSession.state?.fieldWriteIntent;
    if (pending?.kind == AdminFieldWriteKind.update) {
      return _canAdmit && _writeRetryAllowed;
    }
    if (!canRequestSave) return false;
    if (pending != null) return true;
    final previous = _context.lastSaveAttempt;
    if (previous != null) {
      final captured = previous.assets.map((item) => item.digest).toSet();
      return selectedAssets.any((item) => captured.contains(item.digest));
    }
    return hasLoadedDetail &&
        selectedAssets.isNotEmpty &&
        _editorSession.state?.remoteBaseline?.modifiedAtToken != null;
  }

  _SaveDraft _captureContinuation(_SaveDraft current) {
    final intent = _editorSession.state?.fieldWriteIntent;
    final previous = _context.lastSaveAttempt;
    final remaining = current.assets.map((item) => item.digest).toSet();
    final captured = previous?.assets
        .where((item) => remaining.contains(item.digest))
        .toList(growable: false);
    if (intent != null) {
      return (
        input: fields.requestFor(intent.snapshot),
        error: null,
        snapshot: intent.snapshot,
        assets: captured ?? current.assets,
        baseline: current.baseline,
        remoteRevision: current.remoteRevision,
        activation: current.activation,
      );
    }
    if (previous != null) {
      return (
        input: previous.input,
        error: null,
        snapshot: previous.snapshot,
        assets: captured!,
        baseline: current.baseline,
        remoteRevision: current.remoteRevision,
        activation: current.activation,
      );
    }
    final baseline = _editorSession.state!.remoteBaseline!;
    return (
      input: fields.requestFor(baseline.snapshot),
      error: null,
      snapshot: baseline.snapshot,
      assets: current.assets,
      baseline: current.baseline,
      remoteRevision: current.remoteRevision,
      activation: current.activation,
    );
  }

  /// Physical Save reservation, including its synchronous admission turn.
  bool get isSaveRunning => operations.save.isRunning;

  /// Explicit observation is the only recovery for unresolved Update intent.
  bool get canRequestSaveReadBack =>
      _canAdmit &&
      _editorSession.state?.fieldWriteIntent?.kind ==
          AdminFieldWriteKind.update;

  /// Reads back captured A without resending an uncertain Update.
  bool requestSaveReadBack({required AdminEditorActivation? activation}) {
    if (!_authority(activation) || !canRequestSaveReadBack) return false;
    _context.firstRead = false;
    return operations.admit(operations.load, _readBackSave);
  }

  /// Last authorized reject state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get rejectSnapshot =>
      operations.reject.snapshot;

  /// Identity of the last admitted reject execution.
  int? get rejectExecutionId => operations.reject.executionId;

  /// Whether reject can synchronously reserve its operation.
  bool get canRequestReject => _canAdmit;

  /// Last authorized promote state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<AdminSubmissionPromotion>?>
  get promoteSnapshot => operations.promote.snapshot;

  /// Identity of the last admitted promote execution.
  int? get promoteExecutionId => operations.promote.executionId;

  /// Whether promote can synchronously reserve its operation.
  bool get canRequestPromote => _canAdmit;

  /// Last authorized addAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get addAssetSnapshot =>
      operations.addAsset.snapshot;

  /// Identity of the last admitted addAsset execution.
  int? get addAssetExecutionId => operations.addAsset.executionId;

  /// Whether addAsset can synchronously reserve its operation.
  bool get canRequestAddAsset => _canAdmit;

  /// Last authorized deleteAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get deleteAssetSnapshot =>
      operations.deleteAsset.snapshot;

  /// Identity of the last admitted deleteAsset execution.
  int? get deleteAssetExecutionId => operations.deleteAsset.executionId;

  /// Whether deleteAsset can synchronously reserve its operation.
  bool get canRequestDeleteAsset => _canAdmit;

  /// Reserves an exclusive initial or explicit detail refresh.
  bool requestLoad({
    required AdminEditorActivation? activation,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false || !_authority(activation)) return false;
    if (!canRequestLoad) return false;
    _context.firstRead = !hasLoadedDetail;
    return operations.admit(
      operations.load,
      () => _loadDetail(ownerValid: ownerValid),
    );
  }

  /// Captures the complete current draft before notifying or deferred entry.
  bool requestSave({
    required AdminEditorActivation? activation,
    bool resumeCaptured = false,
  }) {
    if (!_authority(activation)) return false;
    final allowedResume = resumeCaptured && canResumeCapturedSave;
    if ((!canRequestSave && !allowedResume) ||
        (resumeCaptured && !allowedResume)) {
      return false;
    }
    var draft = _captureSave();
    final correctingCreate =
        !resumeCaptured &&
        draft.error == null &&
        hasPendingWrite &&
        _writeRetryAllowed;
    if (!correctingCreate && resumeCaptured) {
      draft = _captureContinuation(draft);
    }
    if (draft.error == null) _context.lastSaveAttempt = draft;
    _saveProgress = AdminSaveProgress.fields;
    return operations.admit(
      operations.save,
      () => _runSave(draft, correctingCreate: correctingCreate),
    );
  }

  Future<Result<void>> _runSave(
    _SaveDraft draft, {
    required bool correctingCreate,
  }) async {
    final ownerGeneration = _generation;
    try {
      return await _save(draft, correctingCreate: correctingCreate);
    } finally {
      // Nobody has decided how this Save ended, not even an unexpected error.
      if (!_obsolete(ownerGeneration) &&
          _saveProgress.index < AdminSaveProgress.completed.index) {
        _saveProgress = AdminSaveProgress.failed;
        if (hasPendingWrite) _editorSession.leaveWriteUnknown();
      }
    }
  }

  /// Reserves rejection of the clean, pending submission.
  bool requestReject({required AdminEditorActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestReject) return false;
    final guard = _moderationGuardError();
    return operations.admit(operations.reject, () => _reject(guard));
  }

  /// Reserves publication to the explicitly selected target.
  bool requestPromote(
    AdminPromotionTarget target, {
    required AdminEditorActivation? activation,
  }) {
    if (!_authority(activation)) return false;
    if (!canRequestPromote) return false;
    var guard = _moderationGuardError();
    if (guard == null && !hasPublishableCategory) {
      guard = Exception('Seleziona una categoria e salva prima di pubblicare.');
    }
    return operations.admit(operations.promote, () {
      if (guard == null &&
          target == AdminPromotionTarget.event &&
          !fields.validateEventTime(asEvent: true)) {
        guard = Exception(
          'Completa i dati temporali prima di pubblicare l’evento.',
        );
      }
      return _promote(target, guard);
    });
  }

  /// Reserves picker, upload and persisted association as one attempt.
  bool requestAddAsset({
    required AdminEditorActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false || !_authority(activation)) return false;
    if (!canRequestAddAsset) return false;
    final guard = _assetGuard(add: true);
    return operations.admit(
      operations.addAsset,
      () => _addAsset(guard, source, ownerValid),
    );
  }

  /// Reserves removal of the exact captured persisted association.
  bool requestDeleteAsset(
    int assetId, {
    required AdminEditorActivation? activation,
  }) {
    if (!_authority(activation)) return false;
    if (!canRequestDeleteAsset) return false;
    final guard =
        _assetGuard(add: false) ??
        (!assets.any((asset) => asset.id == assetId)
            ? Exception('La foto non appartiene al contributo.')
            : null);
    return operations.admit(
      operations.deleteAsset,
      () => _deleteAsset(assetId, guard),
    );
  }

  bool _usableDetail(AdminSubmission detail) =>
      detail.id == submissionId &&
      detail.modifiedAtToken != null &&
      RegExp(
        r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$',
      ).hasMatch(detail.modifiedAtToken!);

  Future<Result<void>> _loadDetail({bool Function()? ownerValid}) async {
    if (ownerValid?.call() == false) return editorUnavailable();
    final id = submissionId;
    if (id == null) return const Result.success(null);
    final token = _editorSession.admitHydration();
    if (token == null) return editorUnavailable();
    try {
      return await _readDetail(id, token, ownerValid);
    } finally {
      // Any outcome ends the read, including raw errors and lost observations.
      _editorSession.settleHydration(token);
    }
  }

  Future<Result<void>> _readDetail(
    int id,
    AdminHydrationToken token,
    bool Function()? ownerValid,
  ) async {
    final ownerGeneration = _generation;
    final session = _editorSession;
    final result = await _repository.getById(id);
    if (_obsolete(ownerGeneration) || ownerValid?.call() == false) {
      return editorUnavailable();
    }
    if (result case Error<AdminSubmission>(:final error)) {
      session.rejectHydration(token, editorBlockFor(error));
      return Result.error(error);
    }
    final detail = (result as Success<AdminSubmission>).value;
    if (!_usableDetail(detail)) {
      const error = FormatException('Remote recovery context unavailable.');
      session.rejectHydration(token, editorBlockFor(error));
      _notifyListeners();
      return const Result.error(error);
    }
    final accepted = session.acceptHydration(token, detail);
    if (accepted case Error<bool>(:final error)) return Result.error(error);
    if (!(accepted as Success<bool>).value) {
      // Without a comparison, an edit made this read obsolete.
      if (block?.comparison == null) return editorUnavailable();
      _notifyListeners();
      return Result.error(
        Exception('Confronta le modifiche con il contenuto remoto.'),
      );
    }
    _hydrationRevision++;
    fields.clearEventTimeIssue();
    _notifyListeners();
    return const Result.success(null);
  }

  // These codes are proven by this endpoint's validation/zero-row branches.
  // They describe one request, never all requests for a unresolved intent.
  bool _preDispatchRejection(Exception error) =>
      error is AdminContentSubmissionApiException &&
      ((error.statusCode == 400 && error.code == 'VALIDATION_ERROR') ||
          (error.statusCode == 422 &&
              error.code == 'ADMIN_PROFILE_INCOMPLETE'));

  bool _definitiveFieldRejection(Exception error, AdminFieldWriteKind kind) =>
      _preDispatchRejection(error) ||
      (kind == AdminFieldWriteKind.update &&
          error is AdminContentSubmissionApiException &&
          ((error.statusCode == 409 &&
                  const [
                    'SUBMISSION_CHANGED',
                    'INVALID_STATUS_TRANSITION',
                  ].contains(error.code)) ||
              (error.statusCode == 422 &&
                  error.code == 'START_DATE_REQUIRED') ||
              (error.statusCode == 404 && error.code == 'NOT_FOUND')));

  /// Ends a write that the server certainly did not apply.
  Result<void> _settleRejectedWrite(
    AdminFieldWriteIntent intent,
    Exception error,
    AdminEditorActivation token,
  ) {
    final settled = _editorSession.settleFieldWriteIntent(
      activation: token,
      attemptId: intent.attemptId,
      kind: intent.kind,
      block: switch (error) {
        // Nothing was sent to a new submission: the fields can be corrected.
        _ when intent.kind == AdminFieldWriteKind.create => null,
        AdminUpdateNotDispatched() => const AdminEditorUnread(),
        AdminContentSubmissionApiException(
          statusCode: 404,
          code: 'NOT_FOUND',
        ) =>
          const AdminEditorRemoteMissing(),
        _ => const AdminEditorRemoteChanged(),
      },
    );
    if (settled is Success<void>) _context.lastSaveAttempt = null;
    _progress(AdminSaveProgress.failed);
    return Result.error(error);
  }

  Result<void> _fieldWriteFailed(
    AdminFieldWriteIntent intent,
    Exception error,
    AdminEditorActivation token, {
    required bool noEarlierDispatch,
  }) {
    if (noEarlierDispatch &&
        (intent.kind == AdminFieldWriteKind.update &&
                error is AdminUpdateNotDispatched ||
            _definitiveFieldRejection(error, intent.kind))) {
      return _settleRejectedWrite(intent, error, token);
    }
    // An earlier request of this write can still have reached the server.
    // Only a refused Create may go on with corrected fields, under its UUID.
    _editorSession.leaveWriteUnknown(
      retryAllowed:
          intent.kind == AdminFieldWriteKind.create &&
          _preDispatchRejection(error),
    );
    _progress(AdminSaveProgress.failed);
    return Result.error(error);
  }

  Future<Result<void>> _readBackSave() async {
    final ownerGeneration = _generation;
    final token = activation;
    final session = _editorSession;
    final intent = session.state?.fieldWriteIntent;
    final id = submissionId;
    if (token == null ||
        id == null ||
        intent?.kind != AdminFieldWriteKind.update) {
      return editorUnavailable();
    }
    final result = await _repository.getById(id);
    if (_obsolete(ownerGeneration) || !_authority(token)) {
      return editorUnavailable();
    }
    Result<void> blocked(AdminEditorBlock reason, Exception error) {
      session.blockChanges(reason);
      _notifyListeners();
      return Result.error(error);
    }

    if (result case Error<AdminSubmission>(:final error)) {
      return blocked(editorBlockFor(error), error);
    }
    final detail = (result as Success<AdminSubmission>).value;
    if (!_usableDetail(detail)) {
      const error = FormatException('Remote recovery context unavailable.');
      return blocked(editorBlockFor(error), error);
    }
    session.observeDetail(detail);
    if (detail.status != AdminSubmissionStatus.pending) {
      return blocked(
        const AdminEditorRemoteFinal(),
        Exception('Il contributo non è più modificabile.'),
      );
    }
    final startMissing =
        detail.imported && intent!.snapshot.eventDates.startInstantUtc == null;
    if (detail.modifiedAtToken == intent!.expectedModifiedAt) {
      if (startMissing) {
        return blocked(
          const AdminEditorDetailUnusable(),
          Exception('Esito remoto non confermato. Ricarica il contributo.'),
        );
      }
      // The captured version is still current. Equality at that version
      // does not prove that the earlier request committed.
      session.leaveWriteUnknown(retryAllowed: true);
      _notifyListeners();
      return const Result.success(null);
    }
    if (startMissing ||
        !intent.snapshot.sameRemoteProjection(
          AdminEditorSnapshot.fromSubmission(detail),
        )) {
      final conflict = Exception(
        'Il contributo remoto è cambiato. Confronta le modifiche.',
      );
      // A newer version fences the original exact-version attempt. It
      // gives no permission to overwrite the observation.
      _settleRejectedWrite(intent, conflict, token);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      final read = session.admitHydration();
      if (read == null) return editorUnavailable();
      session.acceptHydration(read, detail, requireReconciliation: true);
      _notifyListeners();
      return Result.error(conflict);
    }
    final confirmed = session.confirmFieldWrite(
      activation: token,
      attemptId: intent.attemptId,
      detail: detail,
      photosRead: true,
    );
    if (confirmed is Success<void>) {
      _context.lastSaveAttempt = null;
      _saveProgress = selectedAssets.isEmpty
          ? AdminSaveProgress.completed
          : AdminSaveProgress.partial;
    }
    _notifyListeners();
    return confirmed;
  }

  _SaveDraft _captureSave() {
    Exception? error;
    if (isEditMode && status != AdminSubmissionStatus.pending) {
      error = Exception(
        'I contributi pubblicati o rifiutati non sono modificabili.',
      );
    }
    error ??= fields.saveError;
    return (
      input: error == null ? fields.requestFor(fields.current) : null,
      error: error,
      snapshot: fields.current,
      assets: List.unmodifiable(selectedAssets),
      baseline: _editorSession.state?.remoteBaseline,
      remoteRevision: _editorSession.state?.acceptedRemoteRevision,
      activation: activation,
    );
  }

  void _progress(AdminSaveProgress progress) {
    _saveProgress = progress;
    _notifyListeners();
  }

  /// Rechecks the admitted baseline instead of borrowing presentation metadata.
  bool _saveAuthorityCurrent(_SaveDraft draft) {
    final state = _editorSession.state;
    return _authority(draft.activation) &&
        state != null &&
        state.block == null &&
        state.acceptedRemoteRevision == draft.remoteRevision &&
        state.remoteBaseline == draft.baseline &&
        draft.baseline?.status == AdminSubmissionStatus.pending;
  }

  Future<Result<void>> _save(
    _SaveDraft draft, {
    bool correctingCreate = false,
  }) async {
    final ownerGeneration = _generation;
    final session = _editorSession;
    var token = activation;
    if (token == null) return editorUnavailable();
    var intent = session.state?.fieldWriteIntent;
    // Only an intent first captured by this invocation has no earlier sender.
    // Replayed and corrected Create chains remain conservative.
    final noEarlierDispatch = intent == null;
    if (intent?.kind == AdminFieldWriteKind.update && !_writeRetryAllowed) {
      return Result.error(
        Exception('Verifica il salvataggio remoto prima di riprovare.'),
      );
    }
    if (draft.error != null && intent == null) {
      _progress(AdminSaveProgress.failed);
      return Result.error(draft.error!);
    }
    final capturedDigests = draft.assets
        .map((item) => item.digest)
        .toList(growable: false);
    final baseline = draft.baseline;
    if (intent == null &&
        submissionId != null &&
        !_saveAuthorityCurrent(draft)) {
      return editorUnavailable();
    }
    final refusedAttempt = intent?.attemptId;
    if (correctingCreate) {
      if (intent?.kind != AdminFieldWriteKind.create) {
        return editorUnavailable();
      }
      intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: AdminEditorOwner(accountId: token.owner.accountId).sessionId,
        snapshot: draft.snapshot,
      );
    }
    final skipFields =
        intent == null &&
        submissionId != null &&
        baseline?.modifiedAtToken != null &&
        draft.snapshot.sameRemoteProjection(baseline!.snapshot);
    if (!skipFields) {
      if (intent == null) {
        final id = submissionId;
        if (id != null &&
            (!hasLoadedDetail || baseline?.modifiedAtToken == null)) {
          _progress(AdminSaveProgress.failed);
          return Result.error(
            Exception('Ricarica il contributo prima di salvare.'),
          );
        }
        intent = AdminFieldWriteIntent(
          kind: id == null
              ? AdminFieldWriteKind.create
              : AdminFieldWriteKind.update,
          attemptId: AdminEditorOwner(
            accountId: token.owner.accountId,
          ).sessionId,
          snapshot: draft.snapshot,
          expectedModifiedAt: id == null ? null : baseline!.modifiedAtToken,
        );
      }
      _progress(AdminSaveProgress.fields);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      if (noEarlierDispatch &&
          submissionId != null &&
          !_saveAuthorityCurrent(draft)) {
        return editorUnavailable();
      }
      final admittedIntent = !correctingCreate
          ? session.beginFieldWrite(intent, activation: token)
          : session.replaceRejectedCreateIntent(
              activation: token,
              attemptId: refusedAttempt!,
              replacement: intent,
            );
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      if (admittedIntent is Error<void>) {
        _progress(AdminSaveProgress.failed);
        return admittedIntent;
      }
      _progress(AdminSaveProgress.fields);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      final id = submissionId;
      late final AdminSubmission detail;
      if (intent.kind == AdminFieldWriteKind.create) {
        final created = await _repository.create(
          fields.requestFor(intent.snapshot),
          clientSubmissionId: token.owner.sessionId,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return editorUnavailable();
        }
        if (created case Error<AdminSubmissionCreateResult>(:final error)) {
          return _fieldWriteFailed(
            intent,
            error,
            token,
            noEarlierDispatch: noEarlierDispatch,
          );
        }
        detail =
            (created as Success<AdminSubmissionCreateResult>).value.submission;
      } else {
        if (noEarlierDispatch && !_saveAuthorityCurrent(draft)) {
          return editorUnavailable();
        }
        final updated = await _repository.update(
          id!,
          fields.requestFor(intent.snapshot),
          expectedModifiedAt: intent.expectedModifiedAt,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return editorUnavailable();
        }
        if (updated case Error<AdminSubmission>(:final error)) {
          return _fieldWriteFailed(
            intent,
            error,
            token,
            noEarlierDispatch: noEarlierDispatch,
          );
        }
        detail = (updated as Success<AdminSubmission>).value;
      }
      _progress(AdminSaveProgress.adoption);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      final settled = intent.kind == AdminFieldWriteKind.create
          ? session.adoptRemoteIdentity(
              activation: token,
              attemptId: intent.attemptId,
              detail: detail,
            )
          : session.confirmFieldWrite(
              activation: token,
              attemptId: intent.attemptId,
              detail: detail,
              photosRead: false,
            );
      if (_obsolete(ownerGeneration)) return editorUnavailable();
      if (settled is Error<void>) {
        // The server answered with a detail that this editor cannot hold.
        session.leaveWriteUnknown();
        _progress(AdminSaveProgress.failed);
        return settled;
      }
      if (intent.kind == AdminFieldWriteKind.create) {
        final adopted = session.captureActivation();
        if (adopted == null) return editorUnavailable();
        // Keep the admitted execution and applicable local settlement evidence.
        final lastSaveAttempt = _context.lastSaveAttempt;
        _context = _InstalledEditorContext(
          activation: adopted,
          authority: _context.authority,
        )..lastSaveAttempt = lastSaveAttempt;
      }
      token = activation;
      if (token == null) return editorUnavailable();
      if (block != null) {
        _progress(AdminSaveProgress.failed);
        return Result.error(
          Exception('Il contributo remoto è cambiato. Confronta le modifiche.'),
        );
      }
      if (intent.kind == AdminFieldWriteKind.create &&
          draft.error == null &&
          !draft.snapshot.sameRemoteProjection(intent.snapshot)) {
        // Replay of Create establishes the same target. The separate fields
        // captured at this Save admission now require a conditional Update.
        return await _save((
          input: draft.input,
          error: null,
          snapshot: draft.snapshot,
          assets: draft.assets,
          baseline: session.state?.remoteBaseline,
          remoteRevision: session.state?.acceptedRemoteRevision,
          activation: token,
        ));
      }
    }
    final remoteId = token.owner.submissionId;
    if (remoteId == null) return editorUnavailable();
    for (final digest in capturedDigests) {
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      final matches = selectedAssets.where((item) => item.digest == digest);
      if (matches.isEmpty) {
        _progress(AdminSaveProgress.partial);
        return Result.error(
          Exception('La foto selezionata non è più disponibile.'),
        );
      }
      var asset = matches.single;
      if (isSelectedAssociationUnavailable(asset)) {
        session.blockChanges(const AdminEditorRemoteChanged());
        _progress(AdminSaveProgress.partial);
        return Result.error(
          Exception(
            'La presenza remota della foto confermata non è verificata. '
            'Ricarica il contributo o rimuovi la copia locale.',
          ),
        );
      }
      var progress = asset.progress;
      var uploadedAgain = false;
      while (progress?.association == null) {
        if (progress == null) {
          _progress(AdminSaveProgress.upload);
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return editorUnavailable();
          }
          final file = session.resolveAssetFile(asset);
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return editorUnavailable();
          }
          if (file case Error<File>(:final error)) {
            _progress(AdminSaveProgress.partial);
            return Result.error(error);
          }
          // Admin uploads use the current Admin session, never a guest.
          final task = _contentSubmissionRepository.uploadImageTask(
            (file as Success<File>).value,
            identity: null,
          );
          _activeImageUploadTask = task;
          late final Result<SubmissionAsset> uploaded;
          try {
            uploaded = await task.result;
          } finally {
            if (identical(_activeImageUploadTask, task)) {
              _activeImageUploadTask = null;
            }
          }
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return editorUnavailable();
          }
          if (uploaded case Error(:final error)) {
            _progress(AdminSaveProgress.partial);
            return Result.error(error);
          }
          progress = AdminSelectedAssetProgress(
            upload: (uploaded as Success<SubmissionAsset>).value,
          );
          final recorded = session.saveAssetProgress(
            asset,
            progress,
            activation: token,
          );
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return editorUnavailable();
          }
          if (recorded is Error<void>) {
            _progress(AdminSaveProgress.partial);
            return recorded;
          }
        }
        _progress(AdminSaveProgress.association);
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return editorUnavailable();
        }
        final associated = await _repository.associateStagedAsset(
          remoteId,
          progress.upload,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return editorUnavailable();
        }
        if (associated case Error<AdminSubmissionAsset>(:final error)) {
          if (error is AdminContentSubmissionApiException &&
              error.code == 'ASSET_UNAVAILABLE' &&
              !uploadedAgain) {
            // The server found the upload gone: only this image starts again.
            uploadedAgain = true;
            final cleared = session.clearAssetProgress(
              asset,
              activation: token,
            );
            if (cleared is Error<void>) {
              _progress(AdminSaveProgress.partial);
              return cleared;
            }
            progress = null;
            continue;
          }
          final terminal =
              error is AdminContentSubmissionApiException &&
              const {
                'NOT_FOUND',
                'INVALID_STATUS_TRANSITION',
                'ASSET_LIMIT_REACHED',
                'ASSET_METADATA_CONFLICT',
              }.contains(error.code);
          if (terminal) session.blockChanges(const AdminEditorRemoteChanged());
          _progress(AdminSaveProgress.partial);
          return Result.error(error);
        }
        final remote = (associated as Success<AdminSubmissionAsset>).value;
        session.recordPhoto(remote);
        progress = AdminSelectedAssetProgress(
          upload: progress.upload,
          association: remote,
        );
        final recorded = session.saveAssetProgress(
          asset,
          progress,
          activation: token,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return editorUnavailable();
        }
        if (recorded is Error<void>) {
          _progress(AdminSaveProgress.partial);
          return recorded;
        }
      }
      asset = selectedAssets.firstWhere((item) => item.digest == digest);
      final removed = session.remove(asset);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return editorUnavailable();
      }
      if (removed is Error<void>) {
        _progress(AdminSaveProgress.partial);
        return removed;
      }
    }
    // Refresh complete associations only; this never overwrites current fields.
    if (_obsolete(ownerGeneration) || !_authority(token)) {
      return editorUnavailable();
    }
    final refreshed = await _repository.getById(remoteId);
    if (_obsolete(ownerGeneration) || !_authority(token)) {
      return editorUnavailable();
    }
    if (refreshed case Error<AdminSubmission>(:final error)) {
      session.blockChanges(const AdminEditorUnread(afterSave: true));
      _progress(AdminSaveProgress.partial);
      return Result.error(error);
    }
    final complete = (refreshed as Success<AdminSubmission>).value;
    if (!_usableDetail(complete)) {
      const error = FormatException('Remote recovery context unavailable.');
      session.blockChanges(editorBlockFor(error));
      _progress(AdminSaveProgress.partial);
      return const Result.error(error);
    }
    final capacity = session.confirmSavedDetail(complete, activation: token);
    if (_obsolete(ownerGeneration) || !_authority(token)) {
      return editorUnavailable();
    }
    if (capacity is Error<void>) {
      _progress(AdminSaveProgress.partial);
      return capacity;
    }
    _progress(AdminSaveProgress.completed);
    return const Result.success(null);
  }

  /// Domain eligibility is captured before reserving the operation itself.
  Exception? _moderationGuardError() {
    if (submissionId == null) {
      return Exception('Non puoi moderare un nuovo contributo.');
    }
    if (!hasLoadedDetail || changesBlocked) {
      return Exception('Carica il contributo prima di moderarlo.');
    }
    if (isDirty) {
      return Exception('Salva le modifiche prima di pubblicare o rifiutare.');
    }
    if (status != AdminSubmissionStatus.pending) {
      return Exception('Questo contributo è già stato moderato.');
    }
    return null;
  }

  Future<Result<void>> _reject(Exception? guard) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.reject(submissionId!);
    if (_obsolete(ownerGeneration)) return editorUnavailable();
    return result.map((_) {
      _editorSession.recordDecision(AdminSubmissionStatus.rejected);
      _notifyListeners();
    });
  }

  Future<Result<AdminSubmissionPromotion>> _promote(
    AdminPromotionTarget target,
    Exception? guard,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.promote(submissionId!, target);
    if (_obsolete(ownerGeneration)) return editorUnavailable();
    return result.map((promotion) {
      _editorSession.recordDecision(AdminSubmissionStatus.accepted, promotion);
      _notifyListeners();
      return promotion;
    });
  }

  /// Remote associations and unfinished files.
  ///
  /// Each confirmed receipt occupies one capacity slot.
  int get imageCount {
    final associatedIds = assets.map((asset) => asset.id).toSet();
    var unconfirmedCount = 0;
    for (final asset in selectedAssets) {
      final associationId = asset.progress?.associationId;
      if (associationId == null) {
        unconfirmedCount++;
      } else {
        associatedIds.add(associationId);
      }
    }
    return associatedIds.length + unconfirmedCount;
  }

  /// Whether another photo fits, or null while the remote count is unverified.
  bool? get hasPhotoCapacity =>
      changesBlocked || _editorSession.capacityContext == null
      ? null
      : imageCount < kMaximumSubmissionAssetCount;

  Exception? _assetGuard({required bool add}) {
    if (changesBlocked) {
      return Exception(
        'Verifica il salvataggio remoto prima di modificare le foto.',
      );
    }
    if (submissionId == null) {
      if (add) {
        return selectedAssets.length >= kMaximumSubmissionAssetCount
            ? Exception('Hai raggiunto il limite di foto.')
            : null;
      }
      return Exception('Contributo non disponibile.');
    }
    if (!hasLoadedDetail) {
      return Exception(
        add
            ? 'Carica il contributo prima di aggiungere foto.'
            : 'Carica il contributo prima di rimuovere foto.',
      );
    }
    if (status != AdminSubmissionStatus.pending) {
      return Exception(
        'Puoi modificare le foto solo dei contributi in attesa.',
      );
    }
    if (add && _editorSession.capacityContext == null) {
      return Exception(
        'Ricarica il contributo per verificare il numero di foto.',
      );
    }
    if (add && imageCount >= kMaximumSubmissionAssetCount) {
      return Exception('Hai raggiunto il limite di foto.');
    }
    return null;
  }

  Future<Result<void>> _addAsset(
    Exception? guard,
    Object? source,
    bool Function()? ownerValid,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final session = _editorSession;
    final token = activation;
    bool current() =>
        ownerValid?.call() != false &&
        !_obsolete(ownerGeneration) &&
        _authority(token);
    if (!current()) return editorUnavailable();
    final id = submissionId;
    final capacity = session.capacityContext;
    if (token == null || capacity == null) return editorUnavailable();
    final abandoned = Completer<void>();
    _nativePicker = (source: source, retired: abandoned);
    _notifyListeners();
    try {
      if (!current() || !identical(_nativePicker?.retired, abandoned)) {
        return editorUnavailable();
      }
      final selectionRequest = id == null
          ? _imagePicker.pickMultiImage(limit: kMaximumSubmissionAssetCount)
          : _imagePicker
                .pickImage(source: ImageSource.gallery)
                .then((image) => <XFile>[?image]);
      final selected = await Future.any<List<XFile>?>([
        selectionRequest,
        abandoned.future.then((_) => null),
      ]);
      if (selected == null ||
          !current() ||
          !identical(_nativePicker?.retired, abandoned)) {
        return editorUnavailable();
      }
      _nativePicker = null;
      _notifyListeners();
      if (!current()) return editorUnavailable();
      if (selected.isEmpty) return const Result.success(null);
      if (session.capacityContext != capacity) {
        return editorUnavailable();
      }
      final inspected = await intakeSubmissionImages(
        candidates: selected,
        existingDigests: selectedAssets.map((asset) => asset.digest),
        availableCapacity: kMaximumSubmissionAssetCount - imageCount,
        isCurrent: current,
      );
      if (!current() ||
          inspected == null ||
          session.capacityContext != capacity) {
        return editorUnavailable();
      }
      if (inspected case Error<SubmissionImageIntakeResult>(:final error)) {
        return Result.error(error);
      }
      final selection =
          (inspected as Success<SubmissionImageIntakeResult>).value;
      if (id == null) {
        for (final candidate in selection.accepted) {
          final admitted = session.acquire(
            File(candidate.file.path),
            digest: candidate.digest,
            activation: token,
            capacity: capacity,
          );
          if (!current()) return editorUnavailable();
          if (admitted case Error<AdminSelectedAsset>(:final error)) {
            return Result.error(error);
          }
        }
      }
      if (selection.fileError case final error?) return Result.error(error);
      if (selection.oversizedNames.isNotEmpty) {
        return Result.error(Exception('Una foto supera il limite di 10 MiB.'));
      }
      if (selection.rejectedForCapacityCount != 0) {
        return Result.error(Exception('Hai raggiunto il limite di foto.'));
      }
      if (id == null || selection.accepted.isEmpty) {
        return const Result.success(null);
      }
      final file = File(selection.accepted.single.file.path);
      final task = _contentSubmissionRepository.uploadImageTask(
        file,
        identity: null,
      );
      _activeImageUploadTask = task;
      try {
        final upload = await task.result;
        if (!current()) {
          return editorUnavailable();
        }
        return await upload.asyncFlatMap((uploaded) async {
          final persisted = await _repository.addAsset(id, uploaded);
          if (!current()) {
            return editorUnavailable();
          }
          return persisted.flatMap((asset) {
            session.recordPhoto(asset);
            if (!current()) return editorUnavailable();
            _notifyListeners();
            return const Result.success(null);
          });
        });
      } finally {
        if (identical(_activeImageUploadTask, task)) {
          _activeImageUploadTask = null;
        }
      }
    } on PlatformException catch (error) {
      return current() ? Result.error(error) : editorUnavailable();
    } finally {
      if (identical(_nativePicker?.retired, abandoned)) _nativePicker = null;
      if (!_obsolete(ownerGeneration)) _notifyListeners();
    }
  }

  Future<Result<void>> _deleteAsset(int assetId, Exception? guard) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.deleteAsset(submissionId!, assetId);
    return result.flatMap((_) {
      if (_obsolete(ownerGeneration)) return editorUnavailable();
      _editorSession.recordPhotoRemoval(assetId);
      _notifyListeners();
      return const Result.success(null);
    });
  }

  int _notifyDepth = 0;
  bool _superDisposeQueued = false;
  void _notifyListeners() {
    if (_disposed) return;
    _notifyDepth++;
    try {
      notifyListeners();
    } finally {
      _notifyDepth--;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _auth.removeListener(_onAuthChanged);
    _abandonPicker();
    _editorSession.revoke();
    _activeImageUploadTask?.cancel();
    _activeImageUploadTask = null;
    operations.dispose();
    if (_notifyDepth == 0) {
      super.dispose();
    } else if (!_superDisposeQueued) {
      _superDisposeQueued = true;
      scheduleMicrotask(super.dispose);
    }
  }
}
