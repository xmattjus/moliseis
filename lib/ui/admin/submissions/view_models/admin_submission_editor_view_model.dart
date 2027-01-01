import 'dart:async' show scheduleMicrotask;
import 'dart:io' show File;

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_fields.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_moderation.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_photos.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/utils/result.dart';

export 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart'
    show AdminSaveProgress;

/// Application-owned Admin editor, composed with the exact-owner local session.
///
/// It owns authority, opening, reading, choosing fields and leaving, and it
/// is the only notifier. Its parts do the rest; each has its own file.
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
       _upload = AdminEditorUpload(contentSubmissionRepository) {
    operations = AdminEditorOperations(
      session: editorSession,
      admissionOpen: () => activation != null && _exitReview == null,
      notify: _notifyListeners,
    );
    fields = AdminEditorFields(
      session: editorSession,
      operations: operations,
      isCurrent: _isCurrent,
      notify: _notifyListeners,
    );
    photos = AdminEditorPhotos(
      session: editorSession,
      operations: operations,
      repository: repository,
      upload: _upload,
      imagePicker: imagePicker ?? ImagePicker(),
      isCurrent: _isCurrent,
      notify: _notifyListeners,
    );
    moderation = AdminEditorModeration(
      session: editorSession,
      operations: operations,
      repository: repository,
      isCurrent: _isCurrent,
      eventTimeReady: () => fields.validateEventTime(asEvent: true),
    );
    save = AdminEditorSave(
      session: editorSession,
      operations: operations,
      fields: fields,
      repository: repository,
      upload: _upload,
      isCurrent: _isCurrent,
      notify: _notifyListeners,
    );
    // Subscribes directly so revocation precedes deferred Provider rebuilds.
    auth.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  final AdminContentSubmissionRepository _repository;
  final AdminEditorSession _editorSession;
  final AdminAuthViewModel _auth;
  final AdminEditorUpload _upload;

  /// The seven operations, one at a time.
  late final AdminEditorOperations operations;

  /// The editable fields and their rules.
  late final AdminEditorFields fields;

  /// Persisted and selected photos.
  late final AdminEditorPhotos photos;

  /// Publish and Reject.
  late final AdminEditorModeration moderation;

  /// Save and its recovery.
  late final AdminEditorSave save;

  AdminAuthority? _authority;
  AdminEditorExitReview? _exitReview;

  int _hydrationRevision = 0;
  bool _disposed = false;

  /// Current local activation, captured when establishing rendered callbacks.
  AdminEditorActivation? get activation => _editorSession.captureActivation();

  /// Original authenticated owner, independently of contributor identity.
  String? get accountId => activation?.owner.accountId;

  /// Stable local UUID, retained after Create adoption.
  String? get sessionId => activation?.owner.sessionId;

  /// Current persisted target, including an adopted Create identity.
  int? get submissionId => activation?.owner.submissionId;

  /// Whether the supplied rendered callback still owns this exact activation.
  bool isActivationCurrent(AdminEditorActivation? token) =>
      !_disposed && _editorSession.isActivationCurrent(token);

  /// Rechecked after every await and before every remote request.
  bool _isCurrent(AdminEditorActivation? token) =>
      isActivationCurrent(token) && _auth.ownsLiveAuthority(_authority);

  void _onAuthChanged() {
    final active = _authority;
    if (!_auth.isAdmin ||
        (active != null && !identical(_auth.authority, active))) {
      revoke();
    }
  }

  /// Synchronously removes every old continuation's publication authority.
  void revoke({bool notify = true}) {
    if (_disposed) return;
    photos.abandonPicker();
    _upload.cancel();
    _editorSession.revoke();
    _authority = null;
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
    if (ownerValid?.call() == false ||
        _disposed ||
        authority == null ||
        !_auth.ownsLiveAuthority(authority) ||
        authority.accountId != accountId) {
      return editorUnavailable();
    }
    final previous = activation?.owner;
    if (previous?.accountId == accountId &&
        previous?.submissionId == submissionId) {
      return const Result.success(null);
    }
    // Work of a revoked opening does not keep the next one from starting.
    if (previous != null && (!operations.isIdle || _exitReview != null)) {
      return Result.error(Exception('Attendi l’operazione corrente.'));
    }
    final result = _editorSession.activate(
      AdminEditorOwner(accountId: accountId, submissionId: submissionId),
    );
    if (result is Error<void>) return result;
    _authority = authority;
    _clearPresentation();
    _hydrationRevision++;
    _notifyListeners();
    return const Result.success(null);
  }

  void _clearPresentation() {
    _exitReview = null;
    fields.clearEventTimeIssue();
    save.reset();
    operations.retire();
  }

  /// Whether closing would discard live work.
  bool get hasDiscardableWork =>
      _editorSession.state?.hasDiscardableWork ?? false;

  bool get _localExitStable {
    if (photos.pickerWaiting) return false;
    // A first read has nothing to lose, unless local work appeared meanwhile.
    if (operations.load.isOwned) {
      return operations.load.isClosable && !hasDiscardableWork;
    }
    return !_editorSession.hasPendingLocalWork;
  }

  /// Whether an ordinary exit can reserve the initialized, settled editor.
  bool get canRequestExit =>
      !_disposed &&
      activation != null &&
      _localExitStable &&
      !operations.mutationOwned &&
      _exitReview == null;

  /// Whether one private exit decision currently owns action admission.
  bool get exitDecisionPending => _exitReview != null;

  /// Reserves one decision and captures its immutable local review context.
  AdminEditorExitReview? beginExitDecision(AdminEditorActivation? activation) {
    if (!_isCurrent(activation) || !canRequestExit) return null;
    final review = _editorSession.captureExitReview(activation!);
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

  /// Rechecks reviewed field and baseline facts before a local exit action.
  bool isExitReviewCurrent(AdminEditorExitReview review) =>
      identical(_exitReview, review) &&
      _isCurrent(review.activation) &&
      _editorSession.isExitReviewCurrent(review);

  /// Why remote changes are not allowed, or null.
  AdminEditorBlock? get block => _editorSession.state?.block;

  /// Whether Save, photos and moderation would be refused.
  bool get changesBlocked => _editorSession.state?.changesBlocked ?? true;

  /// Whether an earlier field write still has no confirmed outcome.
  bool get hasPendingWrite => _editorSession.state?.fieldWriteIntent != null;

  /// Whether one side of [comparison] can be chosen now.
  bool canReconcile(
    AdminRemoteComparison comparison, {
    required bool acceptRemote,
  }) =>
      _editorSession.isComparisonCurrent(comparison) &&
      operations.canAdmit &&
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
    bool current() => _isCurrent(activation) && ownerValid?.call() != false;
    if (!current() || !canReconcile(comparison, acceptRemote: acceptRemote)) {
      return false;
    }
    return operations.admit(operations.reconcile, () async {
      if (!current()) return editorUnavailable<void>();
      final result = _editorSession.reconcile(
        comparison,
        acceptRemote: acceptRemote,
      );
      if (result is Success<void> && acceptRemote) _hydrationRevision++;
      return result;
    }, ownerValid: current);
  }

  /// Current editor context for correlating dialog confirmations.
  int get editorRevision => _editorSession.revision;

  /// Whether this owner has revoked admission and publication authority.
  bool get isDisposed => _disposed;

  /// Only an explicit backend reload replaces field widget state.
  int get hydrationRevision => _hydrationRevision;

  /// Whether this route edits an existing persisted submission.
  bool get isEditMode => submissionId != null;

  AdminSubmission? get _detail => _editorSession.state?.detail;

  /// Whether edit-mode detail data has successfully loaded.
  bool get hasLoadedDetail => _detail != null;

  /// Whether an external source proposed this submission. It locks the event
  /// type and adds no condition to Save, Publish or Reject.
  bool get isImported => _detail?.imported ?? false;

  /// Current moderation state for an existing submission.
  AdminSubmissionStatus? get status => _detail?.status;

  /// Durable promotion linkage of the loaded submission, when promoted.
  AdminSubmissionPromotion? get promotion => _detail?.promotion;

  /// Timestamp at which the loaded submission was created.
  DateTime? get createdAt => _detail?.createdAt;

  /// Timestamp at which the loaded submission was last modified.
  DateTime? get modifiedAt => _detail?.modifiedAt;

  /// Whether this editor's content can currently be modified at all.
  ///
  /// Create mode is always editable; an existing submission stays editable
  /// only while it is pending. Accepted and rejected rows are read-only.
  bool get isEditable =>
      activation != null &&
      (!isEditMode || status == AdminSubmissionStatus.pending);

  /// Whether edits have not yet been saved.
  bool get isDirty => _editorSession.state?.isDirty ?? false;

  /// Reserves an exclusive initial or explicit detail refresh.
  bool requestLoad({
    required AdminEditorActivation? activation,
    bool Function()? ownerValid,
  }) {
    bool current() => _isCurrent(activation) && ownerValid?.call() != false;
    if (!current() || !operations.canAdmit) return false;
    return operations.admit(
      operations.load,
      () => _load(current),
      closable: !hasLoadedDetail,
    );
  }

  Future<Result<void>> _load(bool Function() current) async {
    if (!current()) return editorUnavailable();
    final id = submissionId;
    if (id == null) return const Result.success(null);
    final token = _editorSession.admitHydration();
    if (token == null) return editorUnavailable();
    try {
      final read = await readEditorDetail(_repository, id);
      if (!current()) return editorUnavailable();
      if (read case Error<AdminSubmission>(:final error)) {
        _editorSession.rejectHydration(token, editorBlockFor(error));
        return Result.error(error);
      }
      final accepted = _editorSession.acceptHydration(
        token,
        (read as Success<AdminSubmission>).value,
      );
      if (accepted case Error<bool>(:final error)) return Result.error(error);
      if (!(accepted as Success<bool>).value) {
        // Without a comparison, an edit made this read obsolete.
        return block?.comparison == null
            ? editorUnavailable()
            : Result.error(
                Exception('Confronta le modifiche con il contenuto remoto.'),
              );
      }
      _hydrationRevision++;
      fields.clearEventTimeIssue();
      return const Result.success(null);
    } finally {
      // Any outcome ends the read, including raw errors and lost observations.
      _editorSession.settleHydration(token);
    }
  }

  /// Last reconciliation result still owned by its originating presentation.
  commands.CommandResult<void, Result<void>?> get reconcileSnapshot =>
      operations.reconcile.snapshot;

  /// Identity of the most recently admitted local reconciliation.
  int? get reconcileExecutionId => operations.reconcile.executionId;

  List<AdminSelectedAsset> get selectedAssets => photos.selected;
  bool get pickerWaiting => photos.pickerWaiting;
  void retirePickerPresentation(Object source) => photos.retirePickerOf(source);
  Future<Result<File>> selectedAssetFile(AdminSelectedAsset asset) =>
      photos.selectedFile(asset);
  bool requestRemoveSelectedAsset(
    AdminSelectedAsset asset, {
    required AdminEditorActivation? activation,
  }) => photos.requestRemoveSelected(asset, activation: activation);

  /// Whether an assertion ended all admission until the app restarts.
  bool get admissionStopped => operations.stopped;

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

  List<AdminSubmissionAsset> get assets => photos.remote;

  /// Whether a detail request is in progress.
  bool get loading => operations.load.isRunning;

  /// Whether an asset add or delete operation is in progress.
  bool get assetMutationRunning =>
      operations.addAsset.isRunning || operations.deleteAsset.isRunning;

  /// Whether an admitted operation can mutate the editor or its submission.
  bool get operationRunning => operations.mutationRunning;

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

  /// Last authorized save state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get saveSnapshot =>
      operations.save.snapshot;

  /// Identity of the last admitted save execution.
  int? get saveExecutionId => operations.save.executionId;

  /// Physical Save reservation, including its synchronous admission turn.
  bool get isSaveRunning => operations.save.isRunning;

  /// Last authorized reject state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get rejectSnapshot =>
      operations.reject.snapshot;

  /// Identity of the last admitted reject execution.
  int? get rejectExecutionId => operations.reject.executionId;

  /// Whether reject can synchronously reserve its operation.
  bool get canRequestReject => operations.canAdmit;

  /// Last authorized promote state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<AdminSubmissionPromotion>?>
  get promoteSnapshot => operations.promote.snapshot;

  /// Identity of the last admitted promote execution.
  int? get promoteExecutionId => operations.promote.executionId;

  /// Whether promote can synchronously reserve its operation.
  bool get canRequestPromote => operations.canAdmit;

  /// Last authorized addAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get addAssetSnapshot =>
      operations.addAsset.snapshot;

  /// Identity of the last admitted addAsset execution.
  int? get addAssetExecutionId => operations.addAsset.executionId;

  /// Whether addAsset can synchronously reserve its operation.
  bool get canRequestAddAsset => operations.canAdmit;

  /// Last authorized deleteAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get deleteAssetSnapshot =>
      operations.deleteAsset.snapshot;

  /// Identity of the last admitted deleteAsset execution.
  int? get deleteAssetExecutionId => operations.deleteAsset.executionId;

  /// Whether deleteAsset can synchronously reserve its operation.
  bool get canRequestDeleteAsset => operations.canAdmit;

  bool requestReject({required AdminEditorActivation? activation}) =>
      moderation.requestReject(activation: activation);
  bool requestPromote(
    AdminPromotionTarget target, {
    required AdminEditorActivation? activation,
  }) => moderation.requestPromote(target, activation: activation);
  bool requestAddAsset({
    required AdminEditorActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) => photos.requestAdd(
    activation: activation,
    source: source,
    ownerValid: ownerValid,
  );
  bool requestDeleteAsset(
    int assetId, {
    required AdminEditorActivation? activation,
  }) => photos.requestDelete(assetId, activation: activation);

  int get imageCount => photos.count;
  bool? get hasPhotoCapacity => photos.hasCapacity;

  bool get canRequestLoad => operations.canAdmit;
  bool get canRemoveSelectedPhoto => operations.canAdmit;
  AdminSaveProgress get saveProgress => save.progress;
  bool get canRequestSave => save.canRequest;
  bool get canResumeCapturedSave => save.canResume;
  bool get canRequestSaveReadBack => save.canRequestReadBack;
  bool requestSaveReadBack({required AdminEditorActivation? activation}) =>
      save.requestReadBack(activation: activation);
  bool requestSave({
    required AdminEditorActivation? activation,
    bool resumeCaptured = false,
  }) => save.request(activation: activation, resumeCaptured: resumeCaptured);
  bool isSelectedAssociationUnavailable(AdminSelectedAsset asset) =>
      photos.isAssociationMissing(asset);

  int _notifyDepth = 0;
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
    photos.abandonPicker();
    _editorSession.revoke();
    _upload.cancel();
    operations.dispose();
    if (_notifyDepth == 0) {
      super.dispose();
    } else {
      scheduleMicrotask(super.dispose);
    }
  }
}
