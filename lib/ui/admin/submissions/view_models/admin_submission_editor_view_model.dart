import 'dart:async';
import 'dart:collection' show UnmodifiableListView;
import 'dart:io' show File;

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

/// Immutable action input captured by one admitted editor operation.
typedef _EditorAction<T> = Future<Result<T>> Function();

typedef _SaveDraft = ({
  AdminSubmissionInput? input,
  Exception? error,
  EventTimeIssue? issue,
  int revision,
  AdminDraftSnapshot snapshot,
  List<AdminSubmissionStagedAsset> assets,
  AdminSubmissionDraft? physicalCheckpoint,
  AdminRemoteBaseline? baseline,
  int? remoteRevision,
  AdminDraftActivation? activation,
});
typedef _SourceAcknowledgment = ({
  bool? acknowledge,
  String? hash,
  bool? ignore,
});
typedef _RejectedFieldWrite = ({
  AdminFieldWriteIntent intent,
  Exception error,
  bool conflict,
});

/// Visible phase of the existing single-flight Save command.
enum AdminSavePhase {
  idle,
  checkpoint,
  fields,
  adoption,
  upload,
  association,
  completed,
  partialFailure,
  failed,
  unknownOutcome,
  conflict,
}

/// Settled availability of the current remote recovery attempt.
enum AdminEditorRecoveryState {
  none,
  conflict,
  retryable,
  finalized,
  missing,
  denied,
  incompatible,
  unresolvedIntent,
}

/// Immutable comparison shown by the editor; it cannot authorize another owner.
final class AdminEditorRecoveryObservation {
  AdminEditorRecoveryObservation._(
    this.detail,
    this.localSnapshot,
    this.remoteSnapshot,
    this._authority,
  );

  /// Complete remote status and association metadata from this observation.
  final AdminSubmission detail;

  /// Exact local fields reviewed, including invalid or incomplete input.
  final AdminDraftSnapshot localSnapshot;

  /// Observed remote editable fields, without a merge.
  final AdminDraftSnapshot remoteSnapshot;
  final AdminRecoveryObservation _authority;
}

/// Remote and moderation evidence owned by one exact installed editing target.
final class _InstalledEditorContext {
  _InstalledEditorContext({
    this.activation,
    this.authority,
    this.contributorName,
    this.contributorEmail,
  });

  final AdminDraftActivation? activation;
  final AdminAuthority? authority;
  String? contributorName;
  String? contributorEmail;
  AdminSubmissionStatus? status;
  AdminSubmissionPromotion? promotion;
  DateTime? createdAt;
  DateTime? modifiedAt;
  String? modifiedAtToken;
  bool remoteUnavailable = false;
  AdminEditorRecoveryState recoveryState = AdminEditorRecoveryState.none;
  AdminEditorRecoveryObservation? recoveryObservation;
  bool requiresFieldDecision = false;
  List<AdminSubmissionAsset>? completeAssetObservation;
  ({AdminFieldWriteIntent intent, AdminSubmission detail, bool replayed})?
  confirmedFields;
  final liveReceipts = <String, AdminStagedAssetProgress>{};
  final assets = <AdminSubmissionAsset>[];
  bool hasLoadedDetail = false;
  String candidateSearch = '';
  AdminEventCandidates? candidates;
  bool acknowledgeCurrentSource = false;
  String? acknowledgedSourceHash;
  bool ignoreSource = false;
  AdminSubmission? followupSubmission;
  AdminExternalEvent? externalEvent;
  int? targetEventId;
  AdminEventMergePreview? mergePreview;
  _SaveDraft? lastSaveAttempt;
  _RejectedFieldWrite? pendingFieldSettlement;
  String? retryableUpdateAttempt;
  String? correctableCreateAttempt;
}

/// Application-owned Admin editor, composed with the exact-owner local session.
class AdminSubmissionEditorViewModel extends ChangeNotifier {
  /// Creates editor state for a new submission or the supplied [submissionId].
  ///
  /// [creatorName] and [creatorEmail] are display-only context for create mode;
  /// they are never included in an [AdminSubmissionInput].
  AdminSubmissionEditorViewModel({
    required AdminContentSubmissionRepository repository,
    required ContentSubmissionRepository contentSubmissionRepository,
    ImagePicker? imagePicker,
    int? submissionId,
    AdminDraftSession? draftSession,
    String? creatorName,
    String? creatorEmail,
  }) : _legacySubmissionId = submissionId,
       _draftSession = draftSession,
       _repository = repository,
       _contentSubmissionRepository = contentSubmissionRepository,
       _imagePicker = imagePicker ?? ImagePicker(),
       _context = _InstalledEditorContext(
         contributorName: creatorName,
         contributorEmail: creatorEmail,
       ) {
    _recoveryCommand = _createCommand<void>('reconcile', (snapshot) {
      if (_recoveryOwnerValid?.call() == true) _recoverySnapshot = snapshot;
      _recoveryOwnerValid = null;
    });
    _loadCommand = _createCommand<void>('load', (snapshot) {
      if (_loadSnapshot.isRunning) _loadSnapshot = snapshot;
    });
    _saveCommand = _createCommand<void>('save', (snapshot) {
      if (_saveSnapshot.isRunning) _saveSnapshot = snapshot;
    });
    _rejectCommand = _createCommand<void>('reject', (snapshot) {
      if (_rejectSnapshot.isRunning) _rejectSnapshot = snapshot;
    });
    _promoteCommand = _createCommand<AdminSubmissionPromotion>('promote', (
      snapshot,
    ) {
      if (_promoteSnapshot.isRunning) _promoteSnapshot = snapshot;
    });
    _linkCommand = _createCommand<AdminEventResolution>('link', (snapshot) {
      if (_linkSnapshot.isRunning) _linkSnapshot = snapshot;
    });
    _previewCommand = _createCommand<void>('preview', (snapshot) {
      if (_previewSnapshot.isRunning) _previewSnapshot = snapshot;
    });
    _candidatesCommand = _createCommand<void>('find_candidates', (snapshot) {
      if (_candidatesSnapshot.isRunning) _candidatesSnapshot = snapshot;
    });
    _applyCommand = _createCommand<AdminEventResolution>('apply', (snapshot) {
      if (_applySnapshot.isRunning) _applySnapshot = snapshot;
    });
    _keepCommand = _createCommand<void>('keep_current', (snapshot) {
      if (_keepSnapshot.isRunning) _keepSnapshot = snapshot;
    });
    _addCommand = _createCommand<void>('add_asset', (snapshot) {
      if (_addSnapshot.isRunning) _addSnapshot = snapshot;
    });
    _deleteCommand = _createCommand<void>('delete_asset', (snapshot) {
      if (_deleteSnapshot.isRunning) _deleteSnapshot = snapshot;
    });
  }

  final AdminContentSubmissionRepository _repository;
  final ContentSubmissionRepository _contentSubmissionRepository;
  final ImagePicker _imagePicker;

  final AdminDraftSession? _draftSession;
  final int? _legacySubmissionId;
  AdminDraftSnapshot _legacySnapshot = AdminDraftSnapshot();
  int _generation = 0;
  bool _revoked = false;
  AdminAuthViewModel? _auth;
  _InstalledEditorContext _context;
  final _commandGenerations = <commands.Command<dynamic, dynamic>, int>{};
  AdminDraftExitReview? _exitReview;
  final _localCheckpointRequests = <Object>{};

  /// Current local activation, captured when establishing rendered callbacks.
  AdminDraftActivation? get activation {
    final installed = _context.activation;
    return _draftSession?.isActivationCurrent(installed) == true
        ? installed
        : null;
  }

  /// Whether this exact session has a verified durable owner.
  bool get hasDurableDraft =>
      _draftSession?.state?.durability == AdminDraftDurability.durable;

  /// Original authenticated owner, independently of contributor identity.
  String? get accountId => activation?.owner.accountId;

  /// Stable local UUID, retained after Create adoption.
  String? get sessionId => activation?.owner.sessionId;

  /// Current persisted target, including an adopted Create identity.
  int? get submissionId =>
      activation?.owner.submissionId ?? _legacySubmissionId;

  /// Whether the supplied rendered callback still owns this exact activation.
  bool isActivationCurrent(AdminDraftActivation? token) {
    if (_disposed || _revoked) return false;
    if (_draftSession == null) return token == null;
    return activation != null && _draftSession.isActivationCurrent(token);
  }

  bool _authority(AdminDraftActivation? token) {
    final auth = _auth;
    if (auth != null && !auth.ownsLiveAuthority(_context.authority)) {
      return false;
    }
    return isActivationCurrent(token);
  }

  bool _obsolete(int generation) {
    if (_disposed || _revoked || generation != _generation) return true;
    final auth = _auth;
    return auth != null && !auth.ownsLiveAuthority(_context.authority);
  }

  /// Attaches directly so auth revocation precedes deferred Provider rebuilds.
  void bindAuth(AdminAuthViewModel auth) {
    if (identical(_auth, auth)) return;
    _auth?.removeListener(_onAuthChanged);
    _auth = auth;
    auth.addListener(_onAuthChanged);
    _onAuthChanged();
  }

  void _onAuthChanged() {
    final auth = _auth;
    if (auth == null) return;
    final active = _context.authority;
    if (!auth.isAdmin ||
        (active != null && !identical(auth.authority, active))) {
      final installed = activation;
      if (active != null &&
          installed != null &&
          !auth.isDisposed &&
          _localExitStable &&
          _reserved.isEmpty) {
        final preservation = _draftSession!.checkpointOnRetirement(installed);
        if (preservation != null) unawaited(preservation);
      }
      revoke();
    }
  }

  bool _authorityCurrent(AdminAuthority? authority, String accountId) {
    final auth = _auth;
    if (auth == null) return true;
    return authority != null &&
        auth.ownsLiveAuthority(authority) &&
        authority.accountId == accountId;
  }

  /// Synchronously removes every old continuation's publication authority.
  void revoke() {
    if (_disposed) return;
    _generation++;
    _revoked = true;
    _abandonPicker();
    _activeImageUploadTask?.cancel();
    _draftSession?.revoke();
    _context = _InstalledEditorContext();
    _clearPresentation();
    _notifyListeners();
  }

  /// Activates a durable target without replacing dirty or admitted work.
  ///
  /// [ownerValid] reports whether the originating presentation still owns the
  /// request; it is checked before lookup, after awaits and before publication.
  Future<Result<void>> activate({
    required String accountId,
    int? submissionId,
    String? sessionId,
    String? navigationNonce,
    String? creatorName,
    String? creatorEmail,
    bool Function()? ownerValid,
  }) async {
    final session = _draftSession;
    final authority = _auth?.authority;
    bool valid() =>
        !_disposed &&
        _authorityCurrent(authority, accountId) &&
        (ownerValid?.call() ?? true);
    if (session == null || !valid()) {
      return _unavailable();
    }
    final activationGeneration = _generation;
    final previous = activation?.owner;
    if (sessionId != null &&
        previous?.accountId == accountId &&
        previous?.sessionId == sessionId &&
        submissionId != null &&
        previous?.submissionId != submissionId) {
      return _unavailable();
    }
    final same =
        !_revoked &&
        previous?.accountId == accountId &&
        (sessionId != null
            ? previous?.sessionId == sessionId
            : previous?.submissionId == submissionId);
    if (same &&
        (sessionId == null ||
            (navigationNonce == null &&
                session.state?.durability == AdminDraftDurability.absent))) {
      final result = await session.initialize(ownerValid: valid);
      return valid() ? result : _unavailable();
    }
    if (!same &&
        !_revoked &&
        (_reserved.isNotEmpty ||
            _exitReview != null ||
            _localCheckpointRequests.isNotEmpty)) {
      return Result.error(
        Exception('Attendi il completamento dell’operazione corrente.'),
      );
    }
    final result = sessionId == null
        ? await session.activate(
            AdminDraftOwner(accountId: accountId, submissionId: submissionId),
            ownerValid: () => activationGeneration == _generation && valid(),
          )
        : await session.activateBySession(
            accountId: accountId,
            sessionId: sessionId,
            expectedSubmissionId: submissionId,
            navigationNonce: navigationNonce,
            ownerValid: () => activationGeneration == _generation && valid(),
          );
    if (activationGeneration != _generation || !valid()) {
      return _unavailable();
    }
    if (result is Error<void>) return result;
    if (activation != null) return const Result.success(null);
    final installed = session.captureActivation();
    if (installed == null ||
        session.state?.ready != true ||
        installed.owner.accountId != accountId ||
        (sessionId != null && installed.owner.sessionId != sessionId) ||
        (submissionId != null &&
            installed.owner.submissionId != submissionId)) {
      return _unavailable();
    }
    _generation++;
    _revoked = false;
    _context = _InstalledEditorContext(
      activation: installed,
      authority: authority,
      contributorName: creatorName,
      contributorEmail: creatorEmail,
    );
    _clearPresentation();
    _hydrationRevision++;
    _notifyListeners();
    return const Result.success(null);
  }

  /// Whether the installed owner lost readiness without being replaced.
  bool needsDraftReadinessRecovery(AdminDraftActivation? token) =>
      !_disposed &&
      !_revoked &&
      identical(_context.activation, token) &&
      _draftSession?.needsReadinessRecovery(token) == true;

  /// Restores staged descriptors for the installed draft without remote work.
  Future<Result<void>> recoverDraftReadiness(
    AdminDraftActivation token, {
    required bool Function() ownerValid,
  }) async {
    bool current() =>
        ownerValid() &&
        identical(_context.activation, token) &&
        (_auth?.ownsLiveAuthority(_context.authority) ?? true);
    if (!needsDraftReadinessRecovery(token) || !current()) {
      return _unavailable();
    }
    final result = await _draftSession!.initialize(ownerValid: current);
    return current() ? result : _unavailable();
  }

  void _clearPresentation() {
    _exitReview = null;
    _localCheckpointRequests.clear();
    _isDirty = false;
    _recoveryOwnerValid = null;
    _recoveryEffectId = null;
    _recoverySnapshot = const commands.CommandResult(null, null, null, false);
    _loadEffectId = null;
    _saveEffectId = null;
    _rejectEffectId = null;
    _promoteEffectId = null;
    _linkEffectId = null;
    _previewEffectId = null;
    _candidatesEffectId = null;
    _applyEffectId = null;
    _keepEffectId = null;
    _addEffectId = null;
    _deleteEffectId = null;
    _saveSessionId = null;
    _eventTimeIssue = null;
    _editorRevision++;
    _draftRevision++;
    _savePhase =
        _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent != null
        ? AdminSavePhase.unknownOutcome
        : AdminSavePhase.idle;
    _context.recoveryState =
        _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent != null
        ? AdminEditorRecoveryState.unresolvedIntent
        : AdminEditorRecoveryState.none;
    _loadSnapshot = const commands.CommandResult(null, null, null, false);
    _saveSnapshot = const commands.CommandResult(null, null, null, false);
    _rejectSnapshot = const commands.CommandResult(null, null, null, false);
    _promoteSnapshot = const commands.CommandResult(null, null, null, false);
    _linkSnapshot = const commands.CommandResult(null, null, null, false);
    _applySnapshot = const commands.CommandResult(null, null, null, false);
    _keepSnapshot = const commands.CommandResult(null, null, null, false);
    _addSnapshot = const commands.CommandResult(null, null, null, false);
    _deleteSnapshot = const commands.CommandResult(null, null, null, false);
    _previewSnapshot = const commands.CommandResult(null, null, null, false);
    _candidatesSnapshot = const commands.CommandResult(null, null, null, false);
  }

  /// Whether explicit local parking can be admitted without remote work.
  bool get canCheckpoint =>
      !_disposed &&
      !_revoked &&
      _exitReview == null &&
      activation != null &&
      _draftSession?.state?.ready == true;

  /// Local C differs from E, independently of remote moderation dirtiness.
  bool get hasUncheckpointedChanges =>
      _draftSession?.state?.hasUncheckpointedChanges ?? false;

  bool get _localExitStable =>
      _localCheckpointRequests.isEmpty &&
      _draftSession?.hasPendingLocalWork == false &&
      !loading &&
      !pickerWaiting;

  /// Whether an ordinary exit can reserve the initialized, settled editor.
  bool get canRequestExit =>
      !_disposed &&
      !_revoked &&
      activation != null &&
      _localExitStable &&
      !operationRunning &&
      _exitReview == null;

  /// Whether one private exit decision currently owns action admission.
  bool get exitDecisionPending => _exitReview != null;

  /// Reserves one decision and captures its immutable local review context.
  AdminDraftExitReview? beginExitDecision(AdminDraftActivation? activation) {
    if (!_authority(activation) || activation == null || !canRequestExit) {
      return null;
    }
    final review = _draftSession!.captureExitReview(activation);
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
  void endExitDecision(AdminDraftExitReview review, {bool notify = true}) {
    if (!identical(_exitReview, review)) return;
    _exitReview = null;
    if (notify) _notifyListeners();
  }

  bool _ownsExitDecision(AdminDraftExitReview review) =>
      identical(_exitReview, review) && _authority(review.activation);

  /// Rechecks reviewed field and baseline facts before a local exit action.
  bool isExitReviewCurrent(AdminDraftExitReview review) =>
      _ownsExitDecision(review) && _draftSession!.isExitReviewCurrent(review);

  /// Persists reviewed fields only, with final admission inside local ordering.
  Future<Result<void>> checkpointForExit(
    AdminDraftExitReview review, {
    bool Function()? ownerValid,
  }) async {
    bool current() => ownerValid?.call() != false && _ownsExitDecision(review);
    if (!current()) return _unavailable();
    final result = await _draftSession!.checkpointReviewed(
      review,
      ownerValid: current,
    );
    if (!current()) return _unavailable();
    _notifyListeners();
    return result;
  }

  /// Discards uncheckpointed fields without mutating durable recovery evidence.
  Future<Result<void>> discardForExit(
    AdminDraftExitReview review, {
    bool Function()? ownerValid,
  }) async {
    bool current() => ownerValid?.call() != false && _ownsExitDecision(review);
    if (!current()) return _unavailable();
    final result = await _draftSession!.discardReviewed(
      review,
      ownerValid: current,
    );
    if (!current()) return _unavailable();
    if (result is Success<void> && isExitDiscardConfirmed(review)) {
      _context.acknowledgeCurrentSource = false;
      _context.acknowledgedSourceHash = null;
      _context.ignoreSource = false;
      _eventTimeIssue = null;
      _hydrationRevision++;
      _markDirty();
    }
    return result;
  }

  /// Confirms only this review's checkpoint and unchanged current field intent.
  bool isExitCheckpointConfirmed(AdminDraftExitReview review) =>
      _ownsExitDecision(review) &&
      _draftSession!.isExitCheckpointConfirmed(review);

  /// Confirms only this review's field discard and preserved recovery facts.
  bool isExitDiscardConfirmed(AdminDraftExitReview review) =>
      _ownsExitDecision(review) &&
      _draftSession!.isExitDiscardConfirmed(review);

  /// Durably parks incomplete values without executing a remote mutation.
  Future<Result<void>> checkpointLocal() async {
    if (!canCheckpoint) return _unavailable();
    final ownerGeneration = _generation;
    final request = Object();
    _localCheckpointRequests.add(request);
    try {
      // Capture the existing domain request before notifying synchronous
      // listeners; its ordinary serialization/snapshot timing is unchanged.
      final checkpoint = _draftSession!.checkpoint(requireDurableOwner: true);
      _notifyListeners();
      final result = await checkpoint;
      if (_obsolete(ownerGeneration)) return _unavailable();
      return result;
    } finally {
      if (_localCheckpointRequests.remove(request) &&
          !_obsolete(ownerGeneration)) {
        _notifyListeners();
      }
    }
  }

  AdminDraftSnapshot get _fields =>
      _draftSession?.state?.current ?? _legacySnapshot;
  void _writeFields(AdminDraftSnapshot value) {
    final session = _draftSession;
    if (session == null) {
      _legacySnapshot = value;
      return;
    }
    final token = activation;
    if (token != null) session.setSnapshot(value, activation: token);
  }

  ContentCategory? get _category => _fields.category;
  set _category(ContentCategory? value) =>
      _writeFields(_fields.copyWith(category: value));
  String? get _city => _fields.city;
  set _city(String? value) => _writeFields(_fields.copyWith(city: value));
  String? get _name => _fields.name;
  set _name(String? value) => _writeFields(_fields.copyWith(name: value));
  String? get _description => _fields.description;
  set _description(String? value) =>
      _writeFields(_fields.copyWith(description: value));
  List<Map<String, dynamic>>? get _descriptionDelta => _fields.descriptionDelta;
  set _descriptionDelta(List<Map<String, dynamic>>? value) =>
      _writeFields(_fields.copyWith(descriptionDelta: value));
  EventDateDraft get _eventDates => _fields.eventDates;
  set _eventDates(EventDateDraft value) =>
      _writeFields(_fields.copyWith(eventDates: value));
  String get _latitudeText => _fields.latitudeText;
  set _latitudeText(String value) =>
      _writeFields(_fields.copyWith(latitudeText: value));
  String get _longitudeText => _fields.longitudeText;
  set _longitudeText(String value) =>
      _writeFields(_fields.copyWith(longitudeText: value));
  final EventTimePolicy _eventTimePolicy = EventTimePolicy();
  EventTimeIssue? _eventTimeIssue;

  /// A replay may confirm R without accepting different current local fields.
  /// Failed reloads must not turn that unresolved decision into write
  /// authority.

  /// Latest complete association evidence, separate from field-version tokens.
  late final ResultCommand<_EditorAction<void>, void> _recoveryCommand;
  bool Function()? _recoveryOwnerValid;
  int? _recoveryEffectId;
  commands.CommandResult<void, Result<void>?> _recoverySnapshot =
      const commands.CommandResult(null, null, null, false);

  /// Last reconciliation result still owned by its originating presentation.
  commands.CommandResult<void, Result<void>?> get reconcileSnapshot =>
      _recoverySnapshot;

  /// Identity of the most recently admitted local reconciliation.
  int? get reconcileExecutionId => _recoveryEffectId;

  /// Classified remote availability, independently of local ownership.
  AdminEditorRecoveryState get recoveryState => _context.recoveryState;

  /// Only a current local/remote comparison can produce an actionable choice.
  AdminEditorRecoveryObservation? get recoveryObservation {
    final observation = _context.recoveryObservation;
    return observation != null &&
            (_draftSession?.isRecoveryObservationCurrent(
                  observation._authority,
                ) ??
                false)
        ? observation
        : null;
  }

  /// Choices obey the existing mutation lane and unresolved-intent barrier.
  bool canReconcile(
    AdminEditorRecoveryObservation observation, {
    required bool acceptRemote,
  }) =>
      identical(recoveryObservation, observation) &&
      _canAdmit(_recoveryCommand) &&
      _context.pendingFieldSettlement == null &&
      _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent == null &&
      _context.recoveryState != AdminEditorRecoveryState.denied &&
      (acceptRemote ||
          observation.detail.status == AdminSubmissionStatus.pending);

  /// Reserves one explicit local-only reconciliation; never navigates or Saves.
  bool requestReconcile(
    AdminEditorRecoveryObservation observation, {
    required bool acceptRemote,
    AdminDraftActivation? activation,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false ||
        !_authority(activation) ||
        !canReconcile(observation, acceptRemote: acceptRemote)) {
      return false;
    }
    final generation = _generation;
    bool current() =>
        !_obsolete(generation) &&
        _authority(activation) &&
        ownerValid?.call() != false;
    _recoveryOwnerValid = current;
    _recoveryEffectId = ++_nextEffectId;
    _recoverySnapshot = const commands.CommandResult.isLoading();
    return _admit(_recoveryCommand, () async {
      final result = await _draftSession!.reconcile(
        observation._authority,
        acceptRemote: acceptRemote,
        ownerValid: () =>
            ownerValid?.call() != false &&
            _authority(activation) &&
            identical(recoveryObservation, observation),
      );
      if (_obsolete(generation) ||
          !_authority(activation) ||
          ownerValid?.call() == false) {
        return _unavailable<void>();
      }
      if (result is Success<void>) {
        _context.recoveryObservation = null;
        _context.requiresFieldDecision = false;
        // The protected-load failure was resolved, not a new remote read.
        _loadSnapshot = const commands.CommandResult(null, null, null, false);
        _publishDetail(observation.detail, replaceSelection: true);
        _context.remoteUnavailable =
            observation.detail.status != AdminSubmissionStatus.pending;
        _context.recoveryState = _context.remoteUnavailable
            ? AdminEditorRecoveryState.finalized
            : AdminEditorRecoveryState.none;
        _savePhase = AdminSavePhase.idle;
        _context.acknowledgeCurrentSource = false;
        _context.acknowledgedSourceHash = null;
        _context.ignoreSource = false;
        if (acceptRemote) _hydrationRevision++;
        _notifyListeners();
      }
      return result;
    });
  }

  /// Historical receipts need complete current evidence before local cleanup.
  ///
  /// Unknown evidence is not confirmation. A new association can still finish
  /// within its authorized Save after receiving and persisting its own result.
  bool isStagedAssociationUnavailable(AdminSubmissionStagedAsset asset) {
    final progress = _context.liveReceipts[asset.digest] ?? asset.progress;
    final id = progress?.associationId;
    final complete = _context.completeAssetObservation;
    if (id == null) return false;
    return complete == null ||
        !complete.any(
          (remote) =>
              remote.id == id &&
              remote.url == progress!.upload.secureUrl &&
              remote.width == progress.upload.width &&
              remote.height == progress.upload.height,
        );
  }

  AdminSavePhase _savePhase = AdminSavePhase.idle;
  String? _saveSessionId;

  /// Current operation phase, separate from command admission.
  AdminSavePhase get savePhase => _savePhase;

  /// Exact session that admitted the displayed Save.
  String? get saveSessionId => _saveSessionId;

  /// Private committed files awaiting remote persistence.
  List<AdminSubmissionStagedAsset> get stagedAssets =>
      _draftSession?.state?.assets ?? const [];
  ImageUploadTask? _activeImageUploadTask;
  ({String nonce, Object? source, Completer<void> retired})? _nativePicker;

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

  /// Resolves committed private bytes for an owner-checked preview.
  Future<Result<File>> stagedAssetFile(AdminSubmissionStagedAsset asset) =>
      _draftSession?.resolveAssetFile(asset) ??
      Future.value(_unavailable<File>());

  /// Removes only a captured local descriptor while no mutation owns it.
  bool requestRemoveStagedAsset(
    AdminSubmissionStagedAsset asset, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation) ||
        !_canAdmit(_deleteCommand) ||
        _draftSession == null) {
      return false;
    }
    final ownerGeneration = _generation;
    _deleteEffectId = ++_nextEffectId;
    _deleteSnapshot = const commands.CommandResult.isLoading();
    return _admit(_deleteCommand, () async {
      if (_obsolete(ownerGeneration) || !_authority(activation)) {
        return _unavailable<void>();
      }
      final result = await _draftSession.remove(asset);
      if (!_obsolete(ownerGeneration)) _notifyListeners();
      return result;
    });
  }

  var _isDirty = false;
  var _disposed = false;

  late final ResultCommand<_EditorAction<void>, void> _loadCommand;
  commands.CommandResult<void, Result<void>?> _loadSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _loadEffectId;
  late final ResultCommand<_EditorAction<void>, void> _saveCommand;
  commands.CommandResult<void, Result<void>?> _saveSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _saveEffectId;
  late final ResultCommand<_EditorAction<void>, void> _rejectCommand;
  commands.CommandResult<void, Result<void>?> _rejectSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _rejectEffectId;
  late final ResultCommand<
    _EditorAction<AdminSubmissionPromotion>,
    AdminSubmissionPromotion
  >
  _promoteCommand;
  commands.CommandResult<void, Result<AdminSubmissionPromotion>?>
  _promoteSnapshot = const commands.CommandResult(null, null, null, false);
  int? _promoteEffectId;
  late final ResultCommand<
    _EditorAction<AdminEventResolution>,
    AdminEventResolution
  >
  _linkCommand;
  commands.CommandResult<void, Result<AdminEventResolution>?> _linkSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _linkEffectId;
  late final ResultCommand<_EditorAction<void>, void> _previewCommand;
  commands.CommandResult<void, Result<void>?> _previewSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _previewEffectId;
  late final ResultCommand<_EditorAction<void>, void> _candidatesCommand;
  commands.CommandResult<void, Result<void>?> _candidatesSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _candidatesEffectId;
  late final ResultCommand<
    _EditorAction<AdminEventResolution>,
    AdminEventResolution
  >
  _applyCommand;
  commands.CommandResult<void, Result<AdminEventResolution>?> _applySnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _applyEffectId;
  late final ResultCommand<_EditorAction<void>, void> _keepCommand;
  commands.CommandResult<void, Result<void>?> _keepSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _keepEffectId;
  late final ResultCommand<_EditorAction<void>, void> _addCommand;
  commands.CommandResult<void, Result<void>?> _addSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _addEffectId;
  late final ResultCommand<_EditorAction<void>, void> _deleteCommand;
  commands.CommandResult<void, Result<void>?> _deleteSnapshot =
      const commands.CommandResult(null, null, null, false);
  int? _deleteEffectId;
  int _nextEffectId = 0;
  bool _stopped = false;
  final _reserved = Set<commands.Command<dynamic, dynamic>>.identity();
  final _released = Set<commands.Command<dynamic, dynamic>>.identity();
  final _completionObservers =
      Map<commands.Command<dynamic, dynamic>, VoidCallback>.identity();
  int _draftRevision = 0;
  int _editorRevision = 0;
  int _candidateRevision = 0;

  /// Candidate discovery is advisory and never changes moderation readiness.
  AdminEventCandidates? get candidates => _context.candidates;

  /// Desired candidate input, independent of a physically pending search.
  String get candidateSearch => _context.candidateSearch;

  /// Current editor context for correlating dialog confirmations.
  int get editorRevision => _editorRevision;

  /// Whether this owner has revoked admission and publication authority.
  bool get isDisposed => _disposed;

  /// Only the currently displayed stale source revision can be acknowledged.
  bool get isSourceStale => _context.externalEvent?.stale ?? false;
  bool get acknowledgeCurrentSource => _context.acknowledgeCurrentSource;
  bool get ignoreSource => _context.ignoreSource;
  AdminSubmission? get followupSubmission => _context.followupSubmission;

  void setAcknowledgeCurrentSource({
    required bool selected,
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeContext) return;
    _context.acknowledgeCurrentSource = selected && isSourceStale;
    _context.acknowledgedSourceHash = _context.acknowledgeCurrentSource
        ? _context.externalEvent?.currentHash
        : null;
    _notifyListeners();
  }

  void setIgnoreSource({
    required bool ignored,
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeContext) return;
    _context.ignoreSource = ignored && _context.externalEvent != null;
    _notifyListeners();
  }

  int _previewGeneration = 0;
  int _hydrationRevision = 0;

  /// Only explicit backend reload or keep-current replaces field widget state.
  int get hydrationRevision => _hydrationRevision;

  AdminExternalEvent? get externalEvent => _context.externalEvent;
  bool get isExternalUpdate =>
      _context.externalEvent?.mode == AdminExternalEventMode.update;
  int? get targetEventId => _context.targetEventId;
  AdminEventMergePreview? get mergePreview => _context.mergePreview;

  /// Selecting a different target invalidates its preview.
  void selectTargetEvent(int? id, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (!_canChangeContext) return;
    _context.targetEventId = id;
    _editorRevision++;
    _invalidatePreview();
    _invalidateCandidates();
    _notifyListeners();
  }

  /// Whether this route edits an existing persisted submission.
  bool get isEditMode => submissionId != null;

  /// Selected content category, which is normalized on save when absent.
  ContentCategory? get category => _category;

  /// Whether the persisted category is concrete enough for publication.
  bool get hasPublishableCategory =>
      _category != null && _category != ContentCategory.unknown;

  /// Editable municipality value.
  String? get city => _city;

  /// Editable place or event name.
  String? get name => _name;

  /// Editable plain-text description projection.
  String? get description => _description;

  /// Editable rich-text Delta projection.
  List<Map<String, dynamic>>? get descriptionDelta => _descriptionDelta;

  /// Event temporal state shared with the public editor.
  EventDateDraft get eventDates => _eventDates;

  /// Exact UTC event start used at the save boundary.
  DateTime? get startDate => _eventDates.startInstantUtc;

  /// Exact UTC event end used at the save boundary.
  DateTime? get endDate => _eventDates.endInstantUtc;

  /// Whether the controlled temporal draft identifies an event.
  bool get isEvent => _eventDates.enabled;

  /// Selected Rome calendar day for the event start.
  EventCalendarDate? get startCalendarDate => _eventDates.startCalendarDate;

  /// Whether the event has no meaningful initial clock.
  bool get allDay => _eventDates.allDay;

  /// Selected meaningful Rome start clock time when resolved.
  EventClockTime? get startClockTime {
    final start = _eventDates.startInstantUtc;
    return allDay || start == null
        ? null
        : _eventTimePolicy.clockTimeForUtc(start);
  }

  /// Selected Rome calendar day for the inclusive event end.
  EventCalendarDate? get endCalendarDate => _eventDates.endCalendarDate;

  /// Transient validation issue from an attempted temporal edit.
  EventTimeIssue? get eventTimeIssue => _eventTimeIssue;

  /// Raw editable latitude draft text.
  ///
  /// May be empty, partial, or invalid while the user types; validation
  /// happens at save time and in the location widget.
  String get latitudeText => _latitudeText;

  /// Raw editable longitude draft text.
  String get longitudeText => _longitudeText;

  /// Read-only contributor name from the loaded detail or create context.
  String? get contributorName => _context.contributorName;

  /// Read-only contributor e-mail from the loaded detail or create context.
  String? get contributorEmail => _context.contributorEmail;

  /// Current moderation state for an existing submission.
  AdminSubmissionStatus? get status => _context.status;

  /// Durable promotion linkage of the loaded submission, when promoted.
  AdminSubmissionPromotion? get promotion => _context.promotion;

  /// Whether this editor's content can currently be modified at all.
  ///
  /// Create mode is always editable; an existing submission stays editable
  /// only while it is pending. Accepted and rejected rows are read-only.
  bool get isEditable =>
      !_revoked &&
      (!isEditMode ||
          _context.status == AdminSubmissionStatus.pending ||
          (_context.status == null &&
              _draftSession?.state?.remoteBaseline?.status ==
                  AdminSubmissionStatus.pending));

  /// Timestamp at which the loaded submission was created.
  DateTime? get createdAt => _context.createdAt;

  /// Timestamp at which the loaded submission was last modified.
  DateTime? get modifiedAt => _context.modifiedAt;

  /// Persisted assets from the loaded detail and confirmed asset mutations.
  UnmodifiableListView<AdminSubmissionAsset> get assets =>
      UnmodifiableListView<AdminSubmissionAsset>(_context.assets);

  /// Whether edit-mode detail data has successfully loaded.
  bool get hasLoadedDetail => _context.hasLoadedDetail;

  /// Whether a detail request is in progress.
  bool get loading => _reserved.contains(_loadCommand);

  /// Whether edits have not yet been saved.
  bool get isDirty {
    final state = _draftSession?.state;
    if (state == null) return _isDirty;
    return state.remoteBaseline == null ||
        !state.current.sameRemoteProjection(state.remoteBaseline!.snapshot) ||
        state.assets.isNotEmpty ||
        state.physicalCheckpoint?.fieldWriteIntent != null;
  }

  /// Whether an asset add or delete operation is in progress.
  bool get assetMutationRunning =>
      _reserved.contains(_addCommand) || _reserved.contains(_deleteCommand);

  /// Whether an admitted operation can mutate the editor or its submission.
  bool get operationRunning => _mutations.any(_reserved.contains);

  List<commands.Command<dynamic, dynamic>> get _mutations => [
    _saveCommand,
    _recoveryCommand,
    _rejectCommand,
    _promoteCommand,
    _linkCommand,
    _applyCommand,
    _keepCommand,
    _addCommand,
    _deleteCommand,
  ];
  List<commands.Command<dynamic, dynamic>> get _commands => [
    _loadCommand,
    ..._mutations,
    _previewCommand,
    _candidatesCommand,
  ];

  bool get _canChangeContext =>
      !_disposed &&
      !_revoked &&
      _exitReview == null &&
      !loading &&
      !operationRunning;
  bool get _canChangeFields =>
      !_disposed &&
      !_revoked &&
      (_draftSession != null || !loading) &&
      (!_mutations.any(
        (command) =>
            _reserved.contains(command) &&
            _commandGenerations[command] == _generation &&
            !identical(command, _saveCommand) &&
            !identical(command, _recoveryCommand),
      ));

  bool _canAdmit(commands.Command<dynamic, dynamic> command) {
    if (_disposed ||
        _revoked ||
        _exitReview != null ||
        (_draftSession != null &&
            (activation == null || _draftSession.state?.ready != true)) ||
        _stopped ||
        _reserved.contains(command) ||
        loading) {
      return false;
    }
    if (identical(command, _loadCommand)) {
      return (_draftSession != null ||
              !(_context.hasLoadedDetail && isDirty)) &&
          _reserved.isEmpty;
    }
    if (identical(command, _candidatesCommand)) return true;
    if (identical(command, _previewCommand)) return !operationRunning;
    return !operationRunning &&
        (!identical(command, _keepCommand) ||
            !_reserved.contains(_previewCommand));
  }

  /// Updates the selected category and marks the editor dirty.
  void setCategory(
    ContentCategory? category, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _category = category;
    _markDirty();
  }

  /// Updates the city and marks the editor dirty.
  void setCity(String? city, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _city = city;
    _markDirty();
  }

  /// Updates the place or event name and marks the editor dirty.
  void setName(String? name, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _name = name;
    _markDirty();
  }

  /// Updates matching plain-text and rich-text description projections.
  void setDescription({
    required String? description,
    required List<Map<String, dynamic>>? descriptionDelta,
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _description = description;
    _descriptionDelta = descriptionDelta;
    _markDirty();
  }

  /// Enables or disables event mode without inventing an instant.
  /// Changes precision without restoring an old or technical clock.
  void setAllDay({required bool allDay, AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    _applyTemporalEdit(
      _eventTimePolicy.changeAllDay(_eventDates, allDay: allDay),
    );
  }

  void setEventEnabled({
    required bool enabled,
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    if (_context.externalEvent != null && !enabled) return;
    _eventDates = enabled
        ? _eventTimePolicy.enable(_eventDates)
        : _eventTimePolicy.disable(_eventDates);
    _eventTimeIssue = null;
    _markDirty();
  }

  /// Changes the start's Rome calendar day while preserving exact precision.
  void setStartCalendarDate(
    EventCalendarDate date, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    _applyTemporalEdit(
      _eventTimePolicy.changeStartCalendarDate(
        _eventTimePolicy.enable(_eventDates),
        date,
      ),
    );
  }

  /// Changes the start's Rome clock time while preserving sub-minute precision.
  void setStartClockTime(
    EventClockTime time, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    final draft = _eventTimePolicy.enable(_eventDates);
    _applyTemporalEdit(_eventTimePolicy.changeStartClockTime(draft, time));
  }

  /// Changes the inclusive Rome calendar day for the event end.
  void setEndCalendarDate(
    EventCalendarDate date, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    _applyTemporalEdit(
      _eventTimePolicy.changeEndCalendarDate(
        _eventTimePolicy.enable(_eventDates),
        date,
      ),
    );
  }

  void _applyTemporalEdit(EventTimeEditResult result) {
    if (!_canChangeFields) return;
    _eventDates = result.draft;
    _eventTimeIssue = result.issue;
    _markDirty();
  }

  /// Publishes a persistence-blocking event-time issue for the controlled UI.
  ///
  /// Returns whether the current temporal draft is eligible for saving. The
  /// issue is transient and is cleared by the next valid temporal edit.
  bool validateEventTimeForSave({EventDateDraft? draft}) {
    if (_disposed) return false;
    final issue =
        _eventTimeIssue ??
        _eventTimePolicy.validateForPersistence(draft ?? _eventDates);
    if (issue == null) return true;

    if (_eventTimeIssue != issue) {
      _eventTimeIssue = issue;
      _notifyListeners();
    }
    return false;
  }

  /// Updates the raw latitude draft and marks the editor dirty.
  ///
  /// Invalid or partial text is kept as-is so it stays visible and blocks
  /// Save until corrected.
  void setLatitudeText(String value, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _latitudeText = value;
    _markDirty();
  }

  /// Updates the raw longitude draft and marks the editor dirty.
  void setLongitudeText(String value, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _longitudeText = value;
    _markDirty();
  }

  /// Updates both coordinate drafts from one map selection.
  ///
  /// This is one logical change: both drafts are written with six-decimal
  /// formatting and the editor is marked dirty exactly once.
  void setCoordinates(
    double latitude,
    double longitude, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return;
    if (!_canChangeFields) return;
    _latitudeText = latitude.toStringAsFixed(6);
    _longitudeText = longitude.toStringAsFixed(6);
    _markDirty();
  }

  /// Changes desired query and invalidates older results without starting I/O.
  void setCandidateSearch(String value, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return;
    if (_disposed || value == _context.candidateSearch) return;
    _context.candidateSearch = value;
    _candidateRevision++;
    _invalidateCandidates();
    _notifyListeners();
  }

  /// Last authorized load state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get loadSnapshot => _loadSnapshot;

  /// Identity of the last admitted load execution.
  int? get loadExecutionId => _loadEffectId;

  /// Whether load can synchronously reserve its operation.
  bool get canRequestLoad => _canAdmit(_loadCommand);

  /// Last authorized save state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get saveSnapshot => _saveSnapshot;

  /// Identity of the last admitted save execution.
  int? get saveExecutionId => _saveEffectId;

  /// Whether save can synchronously reserve its operation.
  bool get canRequestSave =>
      _canAdmit(_saveCommand) &&
      _context.pendingFieldSettlement == null &&
      !_context.remoteUnavailable &&
      (_draftSession?.state?.physicalCheckpoint?.fieldWriteIntent?.kind !=
              AdminFieldWriteKind.update ||
          _context.confirmedFields != null);

  /// Whether explicit continuation can retain captured fields and staged work.
  bool get canResumeCapturedSave {
    final pending = _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent;
    if (_context.pendingFieldSettlement == null &&
        _canAdmit(_saveCommand) &&
        !_context.remoteUnavailable &&
        pending?.kind == AdminFieldWriteKind.update &&
        pending?.attemptId == _context.retryableUpdateAttempt) {
      return true;
    }
    if (!canRequestSave) return false;
    if (_draftSession?.state?.physicalCheckpoint?.fieldWriteIntent?.kind ==
            AdminFieldWriteKind.create ||
        _context.confirmedFields != null) {
      return true;
    }
    final previous = _context.lastSaveAttempt;
    if (previous != null) {
      final captured = previous.assets.map((item) => item.digest).toSet();
      return stagedAssets.any((item) => captured.contains(item.digest));
    }
    return _context.hasLoadedDetail &&
        stagedAssets.isNotEmpty &&
        _draftSession?.state?.remoteBaseline?.modifiedAtToken != null;
  }

  _SaveDraft _captureContinuation(_SaveDraft current) {
    final intent = _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent;
    if (intent != null) {
      return (
        input: _inputFor(intent.snapshot),
        error: null,
        issue: null,
        revision: current.revision,
        snapshot: intent.snapshot,
        assets: current.assets,
        physicalCheckpoint: current.physicalCheckpoint,
        baseline: current.baseline,
        remoteRevision: current.remoteRevision,
        activation: current.activation,
      );
    }
    final previous = _context.lastSaveAttempt;
    if (previous != null) {
      final remaining = stagedAssets.map((item) => item.digest).toSet();
      return (
        input: previous.input,
        error: null,
        issue: null,
        revision: previous.revision,
        snapshot: previous.snapshot,
        assets: previous.assets
            .where((item) => remaining.contains(item.digest))
            .toList(growable: false),
        physicalCheckpoint: previous.physicalCheckpoint,
        baseline: current.baseline,
        remoteRevision: current.remoteRevision,
        activation: current.activation,
      );
    }
    final baseline = _draftSession!.state!.remoteBaseline!;
    return (
      input: _inputFor(baseline.snapshot),
      error: null,
      issue: null,
      revision: current.revision,
      snapshot: baseline.snapshot,
      assets: current.assets,
      physicalCheckpoint: current.physicalCheckpoint,
      baseline: current.baseline,
      remoteRevision: current.remoteRevision,
      activation: current.activation,
    );
  }

  /// Physical Save reservation, including its synchronous admission turn.
  bool get isSaveRunning => _reserved.contains(_saveCommand);

  /// Explicit observation is the only recovery for unresolved Update intent.
  bool get canRequestSaveReadBack =>
      _context.pendingFieldSettlement == null &&
      _canAdmit(_loadCommand) &&
      _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent?.kind ==
          AdminFieldWriteKind.update;

  /// Reads back captured A without resending an uncertain Update.
  bool requestSaveReadBack({AdminDraftActivation? activation}) {
    if (!_authority(activation) || !canRequestSaveReadBack) return false;
    _loadEffectId = ++_nextEffectId;
    _loadSnapshot = const commands.CommandResult.isLoading();
    return _admit(_loadCommand, _readBackSave);
  }

  /// Local-only repair of a proven rejection whose metadata commit failed.
  bool get canRequestFieldSettlement =>
      _context.pendingFieldSettlement != null && _canAdmit(_saveCommand);

  /// A rejected/fenced write cannot reuse its cached field-version authority.
  bool get canRefreshSaveAuthority =>
      _context.remoteUnavailable &&
      _context.pendingFieldSettlement == null &&
      _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent == null &&
      canRequestLoad;

  bool requestFieldSettlement({AdminDraftActivation? activation}) {
    if (!_authority(activation) || !canRequestFieldSettlement) return false;
    final rejected = _context.pendingFieldSettlement!;
    _saveSessionId = sessionId;
    _saveEffectId = ++_nextEffectId;
    _saveSnapshot = const commands.CommandResult.isLoading();
    return _admit(
      _saveCommand,
      () => _settleRejectedWrite(rejected, activation!),
    );
  }

  /// Last authorized reject state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get rejectSnapshot =>
      _rejectSnapshot;

  /// Identity of the last admitted reject execution.
  int? get rejectExecutionId => _rejectEffectId;

  /// Whether reject can synchronously reserve its operation.
  bool get canRequestReject => _canAdmit(_rejectCommand);

  /// Last authorized promote state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<AdminSubmissionPromotion>?>
  get promoteSnapshot => _promoteSnapshot;

  /// Identity of the last admitted promote execution.
  int? get promoteExecutionId => _promoteEffectId;

  /// Whether promote can synchronously reserve its operation.
  bool get canRequestPromote => _canAdmit(_promoteCommand);

  /// Last authorized link state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<AdminEventResolution>?>
  get linkSnapshot => _linkSnapshot;

  /// Identity of the last admitted link execution.
  int? get linkExecutionId => _linkEffectId;

  /// Whether link can synchronously reserve its operation.
  bool get canRequestLink => _canAdmit(_linkCommand);

  /// Last authorized preview state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get previewSnapshot =>
      _previewSnapshot;

  /// Identity of the last admitted preview execution.
  int? get previewExecutionId => _previewEffectId;

  /// Whether preview can synchronously reserve its operation.
  bool get canRequestPreview => _canAdmit(_previewCommand);

  /// Last authorized findCandidates state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get findCandidatesSnapshot =>
      _candidatesSnapshot;

  /// Identity of the last admitted findCandidates execution.
  int? get findCandidatesExecutionId => _candidatesEffectId;

  /// Whether findCandidates can synchronously reserve its operation.
  bool get canRequestFindCandidates => _canAdmit(_candidatesCommand);

  /// Last authorized apply state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<AdminEventResolution>?>
  get applySnapshot => _applySnapshot;

  /// Identity of the last admitted apply execution.
  int? get applyExecutionId => _applyEffectId;

  /// Whether apply can synchronously reserve its operation.
  bool get canRequestApply => _canAdmit(_applyCommand);

  /// Last authorized keepCurrent state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get keepCurrentSnapshot =>
      _keepSnapshot;

  /// Identity of the last admitted keepCurrent execution.
  int? get keepCurrentExecutionId => _keepEffectId;

  /// Whether keepCurrent can synchronously reserve its operation.
  bool get canRequestKeepCurrent => _canAdmit(_keepCommand);

  /// Last authorized addAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get addAssetSnapshot =>
      _addSnapshot;

  /// Identity of the last admitted addAsset execution.
  int? get addAssetExecutionId => _addEffectId;

  /// Whether addAsset can synchronously reserve its operation.
  bool get canRequestAddAsset => _canAdmit(_addCommand);

  /// Last authorized deleteAsset state, frozen when the owner is revoked.
  commands.CommandResult<void, Result<void>?> get deleteAssetSnapshot =>
      _deleteSnapshot;

  /// Identity of the last admitted deleteAsset execution.
  int? get deleteAssetExecutionId => _deleteEffectId;

  /// Whether deleteAsset can synchronously reserve its operation.
  bool get canRequestDeleteAsset => _canAdmit(_deleteCommand);

  /// Reserves an exclusive initial or explicit detail refresh.
  bool requestLoad({
    AdminDraftActivation? activation,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false || !_authority(activation)) return false;
    if (!canRequestLoad) return false;
    _loadEffectId = ++_nextEffectId;
    _loadSnapshot = const commands.CommandResult.isLoading();
    return _admit(_loadCommand, () => _loadDetail(ownerValid: ownerValid));
  }

  /// Captures the complete current draft before notifying or deferred entry.
  bool requestSave({
    AdminDraftActivation? activation,
    bool resumeCaptured = false,
  }) {
    if (!_authority(activation)) return false;
    final allowedResume = resumeCaptured && canResumeCapturedSave;
    if ((!canRequestSave && !allowedResume) ||
        (resumeCaptured && !allowedResume)) {
      return false;
    }
    var draft = _captureSave();
    final pending = _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent;
    final correctingCreate =
        !resumeCaptured &&
        draft.error == null &&
        pending?.kind == AdminFieldWriteKind.create &&
        pending?.attemptId == _context.correctableCreateAttempt;
    final retryUpdate = allowedResume ? _context.retryableUpdateAttempt : null;
    if (!correctingCreate &&
        (resumeCaptured ||
            _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent !=
                null)) {
      draft = _captureContinuation(draft);
    }
    if (draft.error == null) _context.lastSaveAttempt = draft;
    _saveSessionId = sessionId;
    _savePhase = AdminSavePhase.checkpoint;
    _saveEffectId = ++_nextEffectId;
    _saveSnapshot = const commands.CommandResult.isLoading();
    _context.retryableUpdateAttempt = null;
    return _admit(
      _saveCommand,
      () => _save(
        draft,
        retryUpdateAttempt: retryUpdate,
        replaceCreateAttempt: correctingCreate ? pending!.attemptId : null,
      ),
    );
  }

  /// Reserves rejection with immutable source acknowledgment.
  bool requestReject({AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestReject) return false;
    final guard = _moderationGuardError();
    final source = _sourceAcknowledgment;
    _rejectEffectId = ++_nextEffectId;
    _rejectSnapshot = const commands.CommandResult.isLoading();
    return _admit(_rejectCommand, () => _reject(guard, source));
  }

  /// Reserves publication to the explicitly selected target.
  bool requestPromote(
    AdminPromotionTarget target, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return false;
    if (!canRequestPromote) return false;
    var guard = _moderationGuardError();
    EventTimeIssue? issue;
    if (guard == null && !hasPublishableCategory) {
      guard = Exception('Seleziona una categoria e salva prima di pubblicare.');
    }
    if (guard == null && target == AdminPromotionTarget.event) {
      issue =
          _eventTimeIssue ??
          _eventTimePolicy.validateForPersistence(
            _eventTimePolicy.enable(_eventDates),
          );
      if (issue != null) {
        guard = Exception(
          'Completa i dati temporali prima di pubblicare l’evento.',
        );
      }
    }
    final source = _sourceAcknowledgment;
    _promoteEffectId = ++_nextEffectId;
    _promoteSnapshot = const commands.CommandResult.isLoading();
    return _admit(_promoteCommand, () {
      if (!_disposed && issue != null) {
        _eventTimeIssue = issue;
        _notifyListeners();
      }
      return _promote(target, guard, source);
    });
  }

  /// Reserves a link without copying canonical Event fields or media.
  bool requestLink(int target, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestLink) return false;
    final guard =
        _moderationGuardError() ??
        (startDate == null
            ? Exception('Imposta una data di inizio per collegare un evento.')
            : null);
    final source = _sourceAcknowledgment;
    _linkEffectId = ++_nextEffectId;
    _linkSnapshot = const commands.CommandResult.isLoading();
    return _admit(_linkCommand, () => _link(target, guard, source));
  }

  /// Captures current target and generation for an explicit preview.
  bool requestPreview({AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestPreview) return false;
    final target = _context.targetEventId;
    final generation = _previewGeneration;
    final eligible = submissionId != null && target != null && !isDirty;
    _previewEffectId = ++_nextEffectId;
    _previewSnapshot = const commands.CommandResult.isLoading();
    return _admit(
      _previewCommand,
      () => _preview(target, generation, eligible: eligible),
    );
  }

  /// Searches desired input; refusal has no observable side effects.
  bool requestFindCandidates({AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestFindCandidates) return false;
    final search = _context.candidateSearch.trim();
    final revision = _candidateRevision;
    final context = _editorRevision;
    final eligible = submissionId != null && startDate != null;
    _candidatesEffectId = ++_nextEffectId;
    _candidatesSnapshot = const commands.CommandResult.isLoading();
    return _admit(
      _candidatesCommand,
      () => _findCandidates(search, eligible, revision, context),
    );
  }

  /// Captures opaque preview tokens and source acknowledgment unchanged.
  bool requestApply({AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestApply) return false;
    final guard = _moderationGuardError();
    final value = _context.mergePreview;
    final external = isExternalUpdate;
    final source = _sourceAcknowledgment;
    _applyEffectId = ++_nextEffectId;
    _applySnapshot = const commands.CommandResult.isLoading();
    return _admit(_applyCommand, () => _apply(value, external, guard, source));
  }

  /// Owns one complete copy, private persistence and private preview chain.
  bool requestKeepCurrent(
    AdminEventMergeGroup group, {
    AdminDraftActivation? activation,
  }) {
    if (!_authority(activation)) return false;
    if (!canRequestKeepCurrent) return false;
    final preview = _context.mergePreview;
    final target = _context.targetEventId;
    final generation = _previewGeneration;
    final eligible =
        isEditable &&
        !isDirty &&
        preview?.groups.any((value) => identical(value, group)) == true;
    _keepEffectId = ++_nextEffectId;
    _keepSnapshot = const commands.CommandResult.isLoading();
    return _admit(
      _keepCommand,
      () => _keepCurrent(
        group,
        eligible,
        target: target,
        generation: generation,
        preview: preview,
      ),
    );
  }

  /// Reserves picker, upload and persisted association as one attempt.
  bool requestAddAsset({
    AdminDraftActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false || !_authority(activation)) return false;
    if (!canRequestAddAsset) return false;
    final guard = _assetGuard(add: true);
    _addEffectId = ++_nextEffectId;
    _addSnapshot = const commands.CommandResult.isLoading();
    return _admit(_addCommand, () => _addAsset(guard, source, ownerValid));
  }

  /// Reserves removal of the exact captured persisted association.
  bool requestDeleteAsset(int assetId, {AdminDraftActivation? activation}) {
    if (!_authority(activation)) return false;
    if (!canRequestDeleteAsset) return false;
    final guard =
        _assetGuard(add: false) ??
        (!_context.assets.any((asset) => asset.id == assetId)
            ? Exception('La foto non appartiene al contributo.')
            : null);
    _deleteEffectId = ++_nextEffectId;
    _deleteSnapshot = const commands.CommandResult.isLoading();
    return _admit(_deleteCommand, () => _deleteAsset(assetId, guard));
  }

  _SourceAcknowledgment get _sourceAcknowledgment => (
    acknowledge: _context.acknowledgeCurrentSource ? true : null,
    hash: _context.acknowledgedSourceHash,
    ignore: _context.ignoreSource ? true : null,
  );

  AdminDraftSnapshot _snapshotFor(AdminSubmission submission) {
    final start = submission.startDate?.toUtc();
    final end = submission.endDate?.toUtc();
    final dates = switch ((start, end)) {
      (final start?, final end) => EventDateDraft.exact(
        startCalendarDate: _eventTimePolicy.calendarDateForUtc(start),
        startInstantUtc: start,
        endInstantUtc: end,
        allDay: submission.allDay,
      ),
      (null, null) => const EventDateDraft.disabled(),
      _ => throw StateError('Persisted end date without start date.'),
    };
    return AdminDraftSnapshot(
      category: submission.category,
      city: submission.city,
      name: submission.name,
      description: submission.description,
      descriptionDelta: submission.descriptionDelta,
      eventDates: dates,
      latitudeText: submission.latitude?.toString() ?? '',
      longitudeText: submission.longitude?.toString() ?? '',
    );
  }

  AdminRemoteBaseline _baselineFor(AdminSubmission detail) =>
      AdminRemoteBaseline(
        snapshot: _snapshotFor(detail),
        status: detail.status,
        modifiedAt: detail.modifiedAt,
        modifiedAtToken: detail.modifiedAtToken,
      );

  void _publishDetail(
    AdminSubmission detail, {
    bool completeAssets = true,
    bool replaceSelection = false,
  }) {
    _context.contributorName = detail.userName;
    _context.contributorEmail = detail.userEmail;
    _context.status = detail.status;
    _context.promotion = detail.promotion;
    _context.externalEvent = detail.externalEvent;
    if (replaceSelection) {
      _context.targetEventId =
          detail.externalEvent?.eventId ?? detail.targetEventId;
    }
    _context.createdAt = detail.createdAt;
    _context.modifiedAt = detail.modifiedAt;
    _context.modifiedAtToken = detail.modifiedAtToken;
    if (completeAssets) {
      _context.completeAssetObservation = List.unmodifiable(detail.assets);
      _context.assets
        ..clear()
        ..addAll(detail.assets);
    }
    _context.hasLoadedDetail = true;
    _editorRevision++;
    _invalidateCandidates();
    _invalidatePreview();
  }

  void _recordRecoveryFailure(Exception error) {
    _context.remoteUnavailable = true;
    _context.recoveryObservation = null;
    _context.recoveryState = switch (error) {
      AdminContentSubmissionApiException(:final statusCode)
          when statusCode == 401 || statusCode == 403 =>
        AdminEditorRecoveryState.denied,
      AdminContentSubmissionApiException(statusCode: 404, code: 'NOT_FOUND') =>
        AdminEditorRecoveryState.missing,
      FormatException() => AdminEditorRecoveryState.incompatible,
      _ => AdminEditorRecoveryState.retryable,
    };
    if (_context.recoveryState == AdminEditorRecoveryState.denied) {
      _context.acknowledgeCurrentSource = false;
      _context.acknowledgedSourceHash = null;
      _context.ignoreSource = false;
      _editorRevision++;
      _invalidateCandidates();
      _invalidatePreview();
    }
  }

  bool _usableDetail(AdminSubmission detail) =>
      detail.id == submissionId &&
      detail.modifiedAtToken != null &&
      RegExp(
        r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$',
      ).hasMatch(detail.modifiedAtToken!);

  Future<Result<void>> _loadDetail({bool Function()? ownerValid}) async {
    if (ownerValid?.call() == false) return _unavailable();
    final ownerGeneration = _generation;
    final id = submissionId;
    if (id == null) return const Result.success(null);
    final session = _draftSession;
    final token = session?.admitHydration();
    _context.remoteUnavailable = session != null;
    _context.recoveryObservation = null;
    _context.recoveryState = AdminEditorRecoveryState.retryable;
    final revision = _draftRevision;
    final result = await _repository.getById(id);
    bool obsolete() =>
        _obsolete(ownerGeneration) || ownerValid?.call() == false;
    if (obsolete()) {
      if (token != null) session?.abandonHydration(token);
      return _unavailable();
    }
    if (result case Error<AdminSubmission>(:final error)) {
      if (session != null) _recordRecoveryFailure(error);
      if (session != null && token != null) {
        await session.rejectHydration(token, error);
      }
      return Result.error(error);
    }
    final detail = (result as Success<AdminSubmission>).value;
    if (session != null) {
      if (token == null) return _unavailable();
      if (!_usableDetail(detail)) {
        const error = FormatException('Remote recovery context unavailable.');
        await session.rejectHydration(token, error);
        if (obsolete()) return _unavailable();
        _recordRecoveryFailure(error);
        _notifyListeners();
        return const Result.error(error);
      }
      final baseline = _baselineFor(detail);
      final previousBaseline = session.state?.remoteBaseline;
      final accepted = await session.acceptHydration(
        token,
        baseline,
        associatedCount: detail.assets.length,
        requireReconciliation: _context.requiresFieldDecision,
        ownerValid: () => !obsolete(),
      );
      if (obsolete()) return _unavailable();
      if (accepted case Error<bool>(:final error)) {
        _recordRecoveryFailure(error);
        return Result.error(error);
      }
      final applied = (accepted as Success<bool>).value;
      final observation = session.captureRecoveryObservation(
        token,
        baseline,
        associatedCount: detail.assets.length,
      );
      // A superseded result cannot publish metadata or field authority.
      if (observation == null) return _unavailable();
      _context.remoteUnavailable =
          !applied || detail.status != AdminSubmissionStatus.pending;
      _publishDetail(detail, replaceSelection: true);
      _context.recoveryState = detail.status != AdminSubmissionStatus.pending
          ? AdminEditorRecoveryState.finalized
          : (session.state?.physicalCheckpoint?.fieldWriteIntent != null
                ? AdminEditorRecoveryState.unresolvedIntent
                : (applied
                      ? AdminEditorRecoveryState.none
                      : AdminEditorRecoveryState.conflict));
      if (!applied) {
        _context.requiresFieldDecision =
            _context.requiresFieldDecision ||
            previousBaseline == null ||
            !previousBaseline.snapshot.sameRemoteProjection(baseline.snapshot);
        _context.recoveryObservation = AdminEditorRecoveryObservation._(
          detail,
          _fields,
          baseline.snapshot,
          observation,
        );
        _savePhase = AdminSavePhase.conflict;
        _notifyListeners();
        return Result.error(
          Exception(
            'La bozza locale è protetta. Confronta il contenuto remoto.',
          ),
        );
      }
    } else {
      if (_draftRevision != revision) return const Result.success(null);
      _context.recoveryState = AdminEditorRecoveryState.none;
      _legacySnapshot = _snapshotFor(detail);
      _publishDetail(detail, replaceSelection: true);
      _isDirty = false;
    }
    _hydrationRevision++;
    _eventTimeIssue = null;
    _notifyListeners();
    return const Result.success(null);
  }

  // These codes are proven by this endpoint's validation/zero-row branches.
  // They describe one request, never all requests for a restored intent.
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

  Future<Result<void>> _settleRejectedWrite(
    _RejectedFieldWrite rejected,
    AdminDraftActivation token,
  ) async {
    final generation = _generation;
    if (!_authority(token)) return _unavailable();
    _context.pendingFieldSettlement = rejected;
    _context.retryableUpdateAttempt = null;
    final saved = await _draftSession!.settleFieldWriteIntent(
      activation: token,
      attemptId: rejected.intent.attemptId,
      kind: rejected.intent.kind,
      ownerValid: rejected.error is AdminUpdateNotDispatched
          ? () => !_obsolete(generation) && _authority(token)
          : null,
    );
    if (_obsolete(generation) || !_authority(token)) return _unavailable();
    if (saved is Error<void>) {
      _phase(AdminSavePhase.partialFailure);
      return saved;
    }
    _context.pendingFieldSettlement = null;
    _context.confirmedFields = null;
    _context.lastSaveAttempt = null;
    _context.correctableCreateAttempt = null;
    if (rejected.intent.kind == AdminFieldWriteKind.update) {
      _context.modifiedAtToken = null;
      _context.remoteUnavailable = true;
      _context.recoveryState = switch (rejected.error) {
        AdminUpdateNotDispatched() => AdminEditorRecoveryState.retryable,
        AdminContentSubmissionApiException(
          statusCode: 404,
          code: 'NOT_FOUND',
        ) =>
          AdminEditorRecoveryState.missing,
        _
            when _context.status == AdminSubmissionStatus.accepted ||
                _context.status == AdminSubmissionStatus.rejected =>
          AdminEditorRecoveryState.finalized,
        _ => AdminEditorRecoveryState.conflict,
      };
    }
    _phase(rejected.conflict ? AdminSavePhase.conflict : AdminSavePhase.failed);
    // Settlement is local repair, not a successful remote Save.
    return Result.error(rejected.error);
  }

  Future<Result<void>> _fieldWriteFailed(
    AdminFieldWriteIntent intent,
    Exception error,
    AdminDraftActivation token, {
    required bool noEarlierDispatch,
  }) async {
    final refused =
        intent.kind == AdminFieldWriteKind.update &&
        error is AdminUpdateNotDispatched;
    if (noEarlierDispatch &&
        (refused || _definitiveFieldRejection(error, intent.kind))) {
      return await _settleRejectedWrite((
        intent: intent,
        error: error,
        conflict: !refused && intent.kind == AdminFieldWriteKind.update,
      ), token);
    }
    if (intent.kind == AdminFieldWriteKind.create &&
        _preDispatchRejection(error)) {
      // Keep the uncertain chain. Explicit correction still uses its UUID.
      _context.correctableCreateAttempt = intent.attemptId;
    }
    _context.recoveryState = AdminEditorRecoveryState.unresolvedIntent;
    _phase(AdminSavePhase.unknownOutcome);
    return Result.error(error);
  }

  Future<Result<void>> _readBackSave() async {
    final ownerGeneration = _generation;
    final token = activation;
    final session = _draftSession;
    final intent = session?.state?.physicalCheckpoint?.fieldWriteIntent;
    final id = submissionId;
    if (token == null ||
        session == null ||
        id == null ||
        intent?.kind != AdminFieldWriteKind.update) {
      return _unavailable();
    }
    _context.retryableUpdateAttempt = null;
    final result = await _repository.getById(id);
    if (_obsolete(ownerGeneration) || !_authority(token)) return _unavailable();
    if (result case Error<AdminSubmission>(:final error)) {
      final missing =
          error is AdminContentSubmissionApiException &&
          error.statusCode == 404 &&
          error.code == 'NOT_FOUND';
      _recordRecoveryFailure(error);
      _phase(missing ? AdminSavePhase.conflict : AdminSavePhase.unknownOutcome);
      return Result.error(error);
    }
    final detail = (result as Success<AdminSubmission>).value;
    if (!_usableDetail(detail)) {
      const error = FormatException('Remote recovery context unavailable.');
      _recordRecoveryFailure(error);
      return const Result.error(error);
    }
    _publishDetail(detail);
    final compatible =
        detail.status == AdminSubmissionStatus.pending &&
        detail.modifiedAtToken != null &&
        !(detail.externalEvent != null &&
            intent!.snapshot.eventDates.startInstantUtc == null);
    final matches = intent!.snapshot.sameRemoteProjection(_snapshotFor(detail));
    if (compatible &&
        !matches &&
        detail.modifiedAtToken == intent.expectedModifiedAt) {
      // Observation does not cancel old HTTP. Only original A/V is retryable.
      _context.retryableUpdateAttempt = intent.attemptId;
      _context.remoteUnavailable = false;
      _context.recoveryState = AdminEditorRecoveryState.unresolvedIntent;
      _phase(AdminSavePhase.unknownOutcome);
      return const Result.success(null);
    }
    if (!compatible || !matches) {
      if (detail.modifiedAtToken != null &&
          detail.modifiedAtToken != intent.expectedModifiedAt) {
        // V is obsolete: an old A/V cannot apply after this observed version.
        // This does not claim that A never committed historically.
        return await _settleRejectedWrite((
          intent: intent,
          error: Exception(
            'Il contributo remoto è cambiato. Conserva la bozza.',
          ),
          conflict: true,
        ), token);
      }
      _savePhase = AdminSavePhase.conflict;
      _context.remoteUnavailable = true;
      _context.recoveryState = detail.status == AdminSubmissionStatus.pending
          ? AdminEditorRecoveryState.incompatible
          : AdminEditorRecoveryState.finalized;
      _notifyListeners();
      return Result.error(
        Exception('Esito remoto non confermato: conserva la bozza e ricarica.'),
      );
    }
    final confirmed = await session.confirmFieldWrite(
      activation: token,
      attemptId: intent.attemptId,
      baseline: _baselineFor(detail),
      associatedCount: detail.assets.length,
    );
    if (_obsolete(ownerGeneration)) return _unavailable();
    if (confirmed is Success<void>) {
      _context.confirmedFields = null;
      _context.lastSaveAttempt = null;
      _context.remoteUnavailable = false;
      _context.requiresFieldDecision = false;
      _context.recoveryState = AdminEditorRecoveryState.none;
      _savePhase = stagedAssets.isEmpty
          ? AdminSavePhase.completed
          : AdminSavePhase.partialFailure;
    }
    _notifyListeners();
    return confirmed;
  }

  _SaveDraft _captureSave() {
    Exception? error;
    if (isEditMode && _context.status != AdminSubmissionStatus.pending) {
      error = Exception(
        'I contributi pubblicati o rifiutati non sono modificabili.',
      );
    }
    final city = _city;
    final name = _name;
    if (city == null ||
        city.trim().isEmpty ||
        name == null ||
        name.trim().isEmpty) {
      error ??= Exception('Compila i campi obbligatori.');
    }
    final issue =
        _eventTimeIssue ?? _eventTimePolicy.validateForPersistence(_eventDates);
    if (issue != null) {
      error ??= Exception('Inserisci un intervallo di date valido.');
    }
    final coordinates = _parsedCoordinates();
    if (coordinates == null) {
      error ??= Exception('Inserisci coordinate valide.');
    }
    final input = error == null
        ? AdminSubmissionInput(
            category: _category ?? ContentCategory.unknown,
            city: city!,
            name: name!,
            description: _description,
            descriptionDelta: _descriptionDelta,
            allDay: _eventDates.allDay,
            startDate: _eventDates.startInstantUtc,
            endDate: _eventDates.endInstantUtc,
            latitude: coordinates!.$1,
            longitude: coordinates.$2,
          )
        : null;
    return (
      input: input,
      error: error,
      issue: issue,
      revision: _draftRevision,
      snapshot: _fields,
      assets: List.unmodifiable(stagedAssets),
      physicalCheckpoint: _draftSession?.state?.physicalCheckpoint,
      baseline: _draftSession?.state?.remoteBaseline,
      remoteRevision: _draftSession?.state?.acceptedRemoteRevision,
      activation: activation,
    );
  }

  AdminSubmissionInput _inputFor(AdminDraftSnapshot fields) {
    double? coordinate(String value) => value.trim().isEmpty
        ? null
        : double.parse(value.trim().replaceFirst(',', '.'));
    return AdminSubmissionInput(
      category: fields.category ?? ContentCategory.unknown,
      city: fields.city!,
      name: fields.name!,
      description: fields.description,
      descriptionDelta: fields.descriptionDelta,
      allDay: fields.eventDates.allDay,
      startDate: fields.eventDates.startInstantUtc,
      endDate: fields.eventDates.endInstantUtc,
      latitude: coordinate(fields.latitudeText),
      longitude: coordinate(fields.longitudeText),
    );
  }

  void _phase(AdminSavePhase phase) {
    _savePhase = phase;
    _notifyListeners();
  }

  /// Rechecks the admitted baseline instead of borrowing presentation metadata.
  bool _saveAuthorityCurrent(_SaveDraft draft) {
    final state = _draftSession?.state;
    return _authority(draft.activation) &&
        !_context.remoteUnavailable &&
        state != null &&
        !state.hydrationPending &&
        draft.remoteRevision != null &&
        state.acceptedRemoteRevision == draft.remoteRevision &&
        state.remoteBaseline == draft.baseline &&
        draft.baseline?.status == AdminSubmissionStatus.pending;
  }

  Future<Result<void>> _save(
    _SaveDraft draft, {
    String? retryUpdateAttempt,
    String? replaceCreateAttempt,
  }) async {
    final ownerGeneration = _generation;
    final session = _draftSession;
    if (session == null) {
      if (draft.error != null) {
        if (draft.issue != null && draft.revision == _draftRevision) {
          _eventTimeIssue = draft.issue;
          _notifyListeners();
        }
        return Result.error(draft.error!);
      }
      final id = submissionId;
      final Result<dynamic> result = id == null
          ? await _repository.create(draft.input!)
          : await _repository.update(
              id,
              draft.input!,
              expectedModifiedAt: _context.modifiedAtToken,
            );
      if (_obsolete(ownerGeneration)) return _unavailable();
      return result.map((_) {
        _isDirty = _draftRevision != draft.revision;
        _contextCommitted();
      });
    }
    var token = activation;
    if (token == null) return _unavailable();
    var intent = session.state?.physicalCheckpoint?.fieldWriteIntent;
    // Only an intent first captured by this invocation has no earlier sender.
    // Restored, replayed and corrected Create chains remain conservative.
    final noEarlierDispatch = intent == null && replaceCreateAttempt == null;
    if (intent?.kind == AdminFieldWriteKind.update &&
        _context.confirmedFields == null &&
        intent?.attemptId != retryUpdateAttempt) {
      _phase(AdminSavePhase.unknownOutcome);
      return Result.error(
        Exception('Verifica il salvataggio remoto prima di riprovare.'),
      );
    }
    if (draft.error != null && intent == null) {
      _phase(AdminSavePhase.failed);
      return Result.error(draft.error!);
    }
    final capturedDigests = draft.assets
        .map((item) => item.digest)
        .toList(growable: false);
    final baseline = draft.baseline;
    if (intent == null &&
        submissionId != null &&
        !_saveAuthorityCurrent(draft)) {
      return _unavailable();
    }
    if (replaceCreateAttempt != null) {
      if (intent?.kind != AdminFieldWriteKind.create ||
          intent?.attemptId != replaceCreateAttempt ||
          draft.error != null) {
        return _unavailable();
      }
      intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: AdminDraftOwner(accountId: token.owner.accountId).sessionId,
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
            (!_context.hasLoadedDetail || baseline?.modifiedAtToken == null)) {
          _phase(AdminSavePhase.failed);
          return Result.error(
            Exception('Ricarica il contributo prima di salvare.'),
          );
        }
        intent = AdminFieldWriteIntent(
          kind: id == null
              ? AdminFieldWriteKind.create
              : AdminFieldWriteKind.update,
          attemptId: AdminDraftOwner(
            accountId: token.owner.accountId,
          ).sessionId,
          snapshot: draft.snapshot,
          expectedModifiedAt: id == null ? null : baseline!.modifiedAtToken,
        );
      }
      _phase(AdminSavePhase.checkpoint);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      if (noEarlierDispatch &&
          submissionId != null &&
          !_saveAuthorityCurrent(draft)) {
        return _unavailable();
      }
      final checkpoint = replaceCreateAttempt == null
          ? await session.beginFieldWrite(
              intent,
              activation: token,
              checkpointAtCapture: draft.physicalCheckpoint,
            )
          : await session.replaceRejectedCreateIntent(
              activation: token,
              attemptId: replaceCreateAttempt,
              replacement: intent,
              checkpointAtCapture: draft.physicalCheckpoint,
            );
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      if (checkpoint is Error<void>) {
        _phase(AdminSavePhase.failed);
        return checkpoint;
      }
      if (replaceCreateAttempt != null) {
        _context.correctableCreateAttempt = null;
      }
      _phase(AdminSavePhase.fields);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      var confirmation = _context.confirmedFields;
      if (confirmation == null || confirmation.intent != intent) {
        final id = submissionId;
        late final AdminSubmission detail;
        var replayed = false;
        if (intent.kind == AdminFieldWriteKind.create) {
          final created = await _repository.create(
            _inputFor(intent.snapshot),
            clientSubmissionId: token.owner.sessionId,
          );
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return _unavailable();
          }
          if (created case Error<AdminSubmissionCreateResult>(:final error)) {
            return await _fieldWriteFailed(
              intent,
              error,
              token,
              noEarlierDispatch: noEarlierDispatch,
            );
          }
          final value = (created as Success<AdminSubmissionCreateResult>).value;
          detail = value.submission;
          replayed = value.replayed;
        } else {
          if (noEarlierDispatch && !_saveAuthorityCurrent(draft)) {
            return _unavailable();
          }
          final updated = await _repository.update(
            id!,
            _inputFor(intent.snapshot),
            expectedModifiedAt: intent.expectedModifiedAt,
          );
          if (_obsolete(ownerGeneration) || !_authority(token)) {
            return _unavailable();
          }
          if (updated case Error<AdminSubmission>(:final error)) {
            return await _fieldWriteFailed(
              intent,
              error,
              token,
              noEarlierDispatch: noEarlierDispatch,
            );
          }
          detail = (updated as Success<AdminSubmission>).value;
        }
        confirmation = (intent: intent, detail: detail, replayed: replayed);
        _context.confirmedFields = confirmation;
      }
      final detail = confirmation.detail;
      final compatible =
          intent.snapshot.sameRemoteProjection(_snapshotFor(detail)) &&
          detail.status == AdminSubmissionStatus.pending;
      _phase(AdminSavePhase.adoption);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      final settled = intent.kind == AdminFieldWriteKind.create
          ? await session.adoptRemoteIdentity(
              activation: token,
              attemptId: intent.attemptId,
              submissionId: detail.id,
              baseline: _baselineFor(detail),
            )
          : await session.confirmFieldWrite(
              activation: token,
              attemptId: intent.attemptId,
              baseline: _baselineFor(detail),
            );
      if (_obsolete(ownerGeneration)) return _unavailable();
      if (settled is Error<void>) {
        _phase(AdminSavePhase.partialFailure);
        return settled;
      }
      if (intent.kind == AdminFieldWriteKind.create) {
        final adopted = session.captureActivation();
        if (adopted == null) return _unavailable();
        // Keep the admitted execution and applicable local settlement evidence.
        _context = _InstalledEditorContext(
          activation: adopted,
          authority: _context.authority,
        );
      }
      token = activation;
      if (token == null) return _unavailable();
      _context.confirmedFields = null;
      _publishDetail(
        detail,
        completeAssets: intent.kind == AdminFieldWriteKind.create,
      );
      if (!compatible) {
        _context.requiresFieldDecision = true;
        _context.remoteUnavailable = true;
        _context.recoveryState = detail.status == AdminSubmissionStatus.pending
            ? AdminEditorRecoveryState.conflict
            : AdminEditorRecoveryState.finalized;
        _phase(AdminSavePhase.conflict);
        return Result.error(
          Exception(
            'Il contributo remoto è cambiato. La bozza locale è conservata.',
          ),
        );
      }
    } else {
      final checkpoint = await session.checkpoint(requireDurableOwner: true);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      if (checkpoint is Error<void>) {
        _phase(AdminSavePhase.failed);
        return checkpoint;
      }
    }
    final remoteId = token.owner.submissionId;
    if (remoteId == null) return _unavailable();
    for (final digest in capturedDigests) {
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      final matches = stagedAssets.where((item) => item.digest == digest);
      if (matches.isEmpty) {
        _phase(AdminSavePhase.partialFailure);
        return Result.error(
          Exception('La foto selezionata non è più disponibile.'),
        );
      }
      var asset = matches.single;
      if (isStagedAssociationUnavailable(asset)) {
        _context.remoteUnavailable = true;
        _context.recoveryState = AdminEditorRecoveryState.conflict;
        _phase(AdminSavePhase.conflict);
        return Result.error(
          Exception(
            'La presenza remota della foto confermata non è verificata. '
            'Ricarica il contributo o rimuovi la copia locale.',
          ),
        );
      }
      if (asset.progressInvalid) {
        _phase(AdminSavePhase.partialFailure);
        return Result.error(
          Exception('Conferma locale della foto non leggibile.'),
        );
      }
      var progress = _context.liveReceipts[digest] ?? asset.progress;
      if (progress == null) {
        _phase(AdminSavePhase.upload);
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return _unavailable();
        }
        final file = await session.resolveAssetFile(asset);
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return _unavailable();
        }
        if (file case Error<File>(:final error)) {
          _phase(AdminSavePhase.partialFailure);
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
          return _unavailable();
        }
        if (uploaded case Error(:final error)) {
          _phase(AdminSavePhase.partialFailure);
          return Result.error(error);
        }
        progress = AdminStagedAssetProgress(
          upload: (uploaded as Success<SubmissionAsset>).value,
        );
        _context.liveReceipts[digest] = progress;
      }
      var persisted = await session.saveAssetProgress(
        asset,
        progress,
        activation: token,
      );
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      if (persisted is Error<void>) {
        _phase(AdminSavePhase.partialFailure);
        return persisted;
      }
      if (progress.associationId == null) {
        _phase(AdminSavePhase.association);
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return _unavailable();
        }
        final associated = await _repository.associateStagedAsset(
          remoteId,
          progress.upload,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return _unavailable();
        }
        if (associated case Error<AdminSubmissionAsset>(:final error)) {
          final terminal =
              error is AdminContentSubmissionApiException &&
              const {
                'NOT_FOUND',
                'INVALID_STATUS_TRANSITION',
                'ASSET_LIMIT_REACHED',
                'ASSET_METADATA_CONFLICT',
              }.contains(error.code);
          if (terminal) _context.remoteUnavailable = true;
          _phase(
            terminal ? AdminSavePhase.conflict : AdminSavePhase.partialFailure,
          );
          return Result.error(error);
        }
        final remote = (associated as Success<AdminSubmissionAsset>).value;
        // A confirmed addition does not revoke known absence of another ID.
        _context.completeAssetObservation = _context.completeAssetObservation
            ?.where((item) => item.id != remote.id)
            .followedBy([remote])
            .toList(growable: false);
        progress = AdminStagedAssetProgress(
          upload: progress.upload,
          associationId: remote.id,
        );
        _context.liveReceipts[digest] = progress;
        asset = stagedAssets.firstWhere((item) => item.digest == digest);
        persisted = await session.saveAssetProgress(
          asset,
          progress,
          activation: token,
        );
        if (_obsolete(ownerGeneration) || !_authority(token)) {
          return _unavailable();
        }
        if (persisted is Error<void>) {
          _phase(AdminSavePhase.partialFailure);
          return persisted;
        }
        if (!_context.assets.any((item) => item.id == remote.id)) {
          _context.assets.add(remote);
        }
      }
      asset = stagedAssets.firstWhere((item) => item.digest == digest);
      final removed = await session.remove(asset);
      if (_obsolete(ownerGeneration) || !_authority(token)) {
        return _unavailable();
      }
      if (removed is Error<void>) {
        _phase(AdminSavePhase.partialFailure);
        return removed;
      }
      _context.liveReceipts.remove(digest);
    }
    // Refresh complete associations only; this never overwrites current fields.
    if (_obsolete(ownerGeneration) || !_authority(token)) return _unavailable();
    final refreshed = await _repository.getById(remoteId);
    if (_obsolete(ownerGeneration) || !_authority(token)) return _unavailable();
    if (refreshed case Error<AdminSubmission>(:final error)) {
      _context.remoteUnavailable = true;
      _phase(AdminSavePhase.partialFailure);
      return Result.error(error);
    }
    final complete = (refreshed as Success<AdminSubmission>).value;
    final capacity = await session.confirmAssociatedContext(
      activation: token,
      baseline: _baselineFor(complete),
      associatedCount: complete.assets.length,
    );
    if (_obsolete(ownerGeneration) || !_authority(token)) return _unavailable();
    _publishDetail(complete);
    if (capacity is Error<void>) {
      _context.remoteUnavailable = true;
      _phase(AdminSavePhase.conflict);
      return capacity;
    }
    _phase(AdminSavePhase.completed);
    return const Result.success(null);
  }

  /// Parses the coordinate drafts into a nullable pair at the save boundary.
  ///
  /// Returns `null` when the draft is not a valid optional pair: both blank is
  /// valid `(null, null)`; a half-pair, unparsable text, non-finite spellings,
  /// or out-of-range values are all invalid.
  (double?, double?)? _parsedCoordinates() {
    final latitude = _parseCoordinateDraft(
      _latitudeText,
      minimum: -90,
      maximum: 90,
    );
    if (latitude == null && _latitudeText.trim().isNotEmpty) {
      return null;
    }
    final longitude = _parseCoordinateDraft(
      _longitudeText,
      minimum: -180,
      maximum: 180,
    );
    if (longitude == null && _longitudeText.trim().isNotEmpty) {
      return null;
    }
    if ((latitude == null) != (longitude == null)) {
      return null;
    }
    return (latitude, longitude);
  }

  /// Parses one trimmed draft with narrow decimal-comma support.
  ///
  /// Returns `null` for blank input or any invalid value; blankness must be
  /// distinguished by the caller.
  double? _parseCoordinateDraft(
    String raw, {
    required double minimum,
    required double maximum,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (','.allMatches(trimmed).length > 1) return null;
    final value = double.tryParse(trimmed.replaceFirst(',', '.'));
    if (value == null || !value.isFinite) return null;
    if (value < minimum || value > maximum) return null;
    return value;
  }

  /// Domain eligibility is captured before reserving the operation itself.
  Exception? _moderationGuardError() {
    if (submissionId == null) {
      return Exception('Non puoi moderare un nuovo contributo.');
    }
    if (!_context.hasLoadedDetail || _context.remoteUnavailable) {
      return Exception('Carica il contributo prima di moderarlo.');
    }
    if (isDirty) {
      return Exception('Salva le modifiche prima di pubblicare o rifiutare.');
    }
    if (_context.status != AdminSubmissionStatus.pending) {
      return Exception('Questo contributo è già stato moderato.');
    }
    return null;
  }

  Future<Result<void>> _reject(
    Exception? guard,
    _SourceAcknowledgment source,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.reject(
      submissionId!,
      ignoreSource: source.ignore,
      acknowledgeCurrentSource: source.acknowledge,
      expectedSourceHash: source.hash,
    );
    if (_obsolete(ownerGeneration)) return _unavailable();
    await _refreshAfterResolution(result);
    return result.map((_) {
      if (_obsolete(ownerGeneration)) return;
      _context.status = AdminSubmissionStatus.rejected;
      _contextCommitted();
    });
  }

  Future<Result<AdminSubmissionPromotion>> _promote(
    AdminPromotionTarget target,
    Exception? guard,
    _SourceAcknowledgment source,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.promote(
      submissionId!,
      target,
      acknowledgeCurrentSource: source.acknowledge,
      expectedSourceHash: source.hash,
    );
    if (_obsolete(ownerGeneration)) return _unavailable();
    await _refreshAfterResolution(result);
    return result.map((promotion) {
      if (!_obsolete(ownerGeneration)) {
        _context.status = AdminSubmissionStatus.accepted;
        _context.promotion = promotion;
        _contextCommitted();
      }
      return promotion;
    });
  }

  Future<Result<AdminEventResolution>> _link(
    int target,
    Exception? guard,
    _SourceAcknowledgment source,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.link(
      submissionId!,
      target,
      acknowledgeCurrentSource: source.acknowledge,
      expectedSourceHash: source.hash,
    );
    if (_obsolete(ownerGeneration)) return _unavailable();
    await _refreshAfterResolution(result);
    return result.map((resolution) {
      if (!_obsolete(ownerGeneration)) {
        _context.status = AdminSubmissionStatus.accepted;
        _context.targetEventId = resolution.eventId;
        _contextCommitted();
      }
      return resolution;
    });
  }

  Future<Result<void>> _findCandidates(
    String search,
    bool eligible,
    int revision,
    int context,
  ) async {
    final ownerGeneration = _generation;
    if (!eligible) {
      return Result.error(
        Exception('Carica un contributo evento prima di cercare.'),
      );
    }
    final result = await _repository.eventCandidates(
      submissionId!,
      searchName: search.isEmpty ? null : search,
    );
    return result.map((value) {
      if (_obsolete(ownerGeneration) ||
          revision != _candidateRevision ||
          context != _editorRevision) {
        return;
      }
      _context.candidates = value;
      _notifyListeners();
    });
  }

  Future<Result<void>> _preview(
    int? target,
    int generation, {
    required bool eligible,
  }) async {
    final ownerGeneration = _generation;
    if (!eligible) {
      return Result.error(
        Exception(
          'Seleziona un evento e salva le modifiche prima dell’anteprima.',
        ),
      );
    }
    final result = await _repository.mergePreview(submissionId!, target!);
    return result.map((value) {
      if (_obsolete(ownerGeneration) ||
          isDirty ||
          _context.targetEventId != target ||
          _previewGeneration != generation) {
        return;
      }
      _context.mergePreview = value;
      final external = _context.externalEvent;
      if (external != null && value.currentSourceHash != null) {
        if (external.currentHash != value.currentSourceHash) {
          _context.acknowledgeCurrentSource = false;
          _context.acknowledgedSourceHash = null;
          _editorRevision++;
          _invalidateCandidates();
        }
        _context.externalEvent = AdminExternalEvent(
          recordId: external.recordId,
          snapshotHash: external.snapshotHash,
          snapshotVersion: external.snapshotVersion,
          snapshot: external.snapshot,
          mode: external.mode,
          eventId: external.eventId,
          currentHash: value.currentSourceHash,
          currentSnapshot: value.currentSourceSnapshot,
        );
      }
      _notifyListeners();
    });
  }

  Future<Result<void>> _keepCurrent(
    AdminEventMergeGroup group,
    bool eligible, {
    required int? target,
    required int generation,
    required AdminEventMergePreview? preview,
  }) async {
    final ownerGeneration = _generation;
    // Mutation admission itself invalidates the old preview once.
    if (!eligible ||
        preview == null ||
        _context.targetEventId != target ||
        _previewGeneration != generation + 1) {
      return Result.error(Exception('Attendi e carica una nuova anteprima.'));
    }
    final values = group.current;
    switch (group.name) {
      case 'name':
        _name = values['name'] as String;
      case 'category':
        _category = ContentCategory.values.byName(values['category'] as String);
      case 'description':
        _description = values['description'] as String?;
        _descriptionDelta = (values['description_delta'] as List?)
            ?.map((value) => Map<String, dynamic>.from(value as Map))
            .toList();
      case 'location':
        _city = values['city'] as String?;
        _latitudeText = values['latitude']?.toString() ?? '';
        _longitudeText = values['longitude']?.toString() ?? '';
      case 'schedule':
        final start = DateTime.parse(values['start_date'] as String).toUtc();
        final end = values['end_date'] == null
            ? null
            : DateTime.parse(values['end_date'] as String).toUtc();
        _eventDates = EventDateDraft.exact(
          startCalendarDate: _eventTimePolicy.calendarDateForUtc(start),
          startInstantUtc: start,
          endInstantUtc: end,
          allDay: values['all_day'] as bool,
        );
        _eventTimeIssue = null;
    }
    _hydrationRevision++;
    _markDirty();
    if (_obsolete(ownerGeneration)) return _unavailable();
    final result = await _save(_captureSave());
    if (_obsolete(ownerGeneration)) return _unavailable();
    if (result is Success<void> && isDirty) {
      return Result.error(
        Exception('Salva le nuove modifiche prima dell’anteprima.'),
      );
    }
    if (_context.targetEventId != target) {
      return Result.error(Exception('Carica una nuova anteprima.'));
    }
    return await result.asyncFlatMap(
      (_) => _preview(
        target,
        _previewGeneration,
        eligible:
            submissionId != null && _context.targetEventId != null && !isDirty,
      ),
    );
  }

  Future<Result<AdminEventResolution>> _apply(
    AdminEventMergePreview? preview,
    bool external,
    Exception? guard,
    _SourceAcknowledgment source,
  ) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    if (!external || preview == null) {
      return Result.error(
        Exception('Carica una nuova anteprima prima di applicare.'),
      );
    }
    final result = await _repository.apply(
      submissionId!,
      preview,
      acknowledgeCurrentSource: source.acknowledge,
      expectedSourceHash: source.hash,
    );
    if (result case Error(
      :final AdminContentSubmissionApiException error,
    ) when !_obsolete(ownerGeneration)) {
      if (error.code == 'EVENT_CHANGED' || error.code == 'SUBMISSION_CHANGED') {
        _editorRevision++;
        _invalidatePreview();
        _notifyListeners();
      }
    }
    if (_obsolete(ownerGeneration)) return _unavailable();
    await _refreshAfterResolution(result);
    return result.map((resolution) {
      if (!_obsolete(ownerGeneration)) {
        _context.status = AdminSubmissionStatus.accepted;
        _context.targetEventId = resolution.eventId;
        _contextCommitted();
      }
      return resolution;
    });
  }

  Future<void> _refreshAfterResolution<T>(Result<T> result) async {
    final ownerGeneration = _generation;
    if (_obsolete(ownerGeneration) || _context.externalEvent == null) return;
    final sourceChanged = switch (result) {
      Error(:final AdminContentSubmissionApiException error) =>
        error.code == 'SOURCE_CHANGED',
      _ => false,
    };
    if (result is Error && !sourceChanged) return;
    _context.acknowledgeCurrentSource = false;
    _context.acknowledgedSourceHash = null;
    _contextCommitted();
    if (_obsolete(ownerGeneration)) return;
    await _loadDetail();
    if (_obsolete(ownerGeneration)) return;
    final pending = switch (result) {
      Success(:final AdminEventResolution value) => value.pendingId,
      _ => null,
    };
    if (pending != null) {
      final followup = await _repository.getById(pending);
      if (_obsolete(ownerGeneration)) return;
      followup.map((value) => _context.followupSubmission = value);
      _notifyListeners();
    }
  }

  /// Remote associations and unfinished files.
  ///
  /// Each confirmed receipt occupies one capacity slot.
  int get imageCount {
    final associatedIds = _context.assets.map((asset) => asset.id).toSet();
    var unconfirmedCount = 0;
    for (final asset in stagedAssets) {
      final associationId =
          (_context.liveReceipts[asset.digest] ?? asset.progress)
              ?.associationId;
      if (associationId == null) {
        unconfirmedCount++;
      } else {
        associatedIds.add(associationId);
      }
    }
    return associatedIds.length + unconfirmedCount;
  }

  Exception? _assetGuard({required bool add}) {
    if (submissionId == null) {
      if (_draftSession != null &&
          add &&
          (_draftSession.state?.ready ?? false)) {
        return stagedAssets.length >= kMaximumSubmissionAssetCount
            ? Exception('Hai raggiunto il limite di foto.')
            : null;
      }
      return Exception('Contributo non disponibile.');
    }
    if (_context.remoteUnavailable ||
        _draftSession?.state?.physicalCheckpoint?.fieldWriteIntent?.kind ==
            AdminFieldWriteKind.update) {
      return Exception(
        'Verifica il salvataggio remoto prima di modificare le foto.',
      );
    }
    if (!_context.hasLoadedDetail) {
      return Exception(
        add
            ? 'Carica il contributo prima di aggiungere foto.'
            : 'Carica il contributo prima di rimuovere foto.',
      );
    }
    if (_context.status != AdminSubmissionStatus.pending) {
      return Exception(
        'Puoi modificare le foto solo dei contributi in attesa.',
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
    final session = _draftSession;
    final token = activation;
    bool current() =>
        ownerValid?.call() != false &&
        !_obsolete(ownerGeneration) &&
        _authority(token);
    if (!current()) return _unavailable();
    final id = submissionId;
    final nonce = token == null
        ? 'legacy'
        : AdminDraftOwner(accountId: token.owner.accountId).sessionId;
    if (session != null) {
      if (token == null) return _unavailable();
      final persisted = await session.setNavigationIntent(
        activation: token,
        requestNonce: nonce,
        ownerValid: current,
      );
      if (!current()) {
        return _unavailable();
      }
      if (persisted is Error<void>) return persisted;
    }
    final abandoned = Completer<void>();
    _nativePicker = (nonce: nonce, source: source, retired: abandoned);
    _notifyListeners();
    var normalTerminal = false;
    try {
      if (!current() || !identical(_nativePicker?.retired, abandoned)) {
        return _unavailable();
      }
      final selected = await Future.any<({XFile? image, bool abandoned})>([
        _imagePicker
            .pickImage(source: ImageSource.gallery)
            .then((image) => (image: image, abandoned: false)),
        abandoned.future.then((_) => (image: null, abandoned: true)),
      ]);
      if (selected.abandoned ||
          !current() ||
          !identical(_nativePicker?.retired, abandoned)) {
        return _unavailable();
      }
      normalTerminal = true;
      _nativePicker = null;
      _notifyListeners();
      if (!current()) {
        return _unavailable();
      }
      final image = selected.image;
      if (image == null) return const Result.success(null);
      if (id == null && session != null) {
        final acquired = await session.acquire(
          File(image.path),
          capacity: session.capacityContext,
        );
        if (!current()) {
          return _unavailable();
        }
        _notifyListeners();
        return acquired.map((_) {});
      }
      final task = _contentSubmissionRepository.uploadImageTask(
        File(image.path),
        identity: null,
      );
      _activeImageUploadTask = task;
      try {
        final upload = await task.result;
        if (!current()) {
          return _unavailable();
        }
        return await upload.asyncFlatMap((uploaded) async {
          final persisted = await _repository.addAsset(id!, uploaded);
          if (!current()) {
            return _unavailable();
          }
          return persisted.map((asset) {
            _context.assets.add(asset);
            _context.completeAssetObservation = _context
                .completeAssetObservation
                ?.where((item) => item.id != asset.id)
                .followedBy([asset])
                .toList(growable: false);
            _contextCommitted();
          });
        });
      } finally {
        if (identical(_activeImageUploadTask, task)) {
          _activeImageUploadTask = null;
        }
      }
    } finally {
      // Native errors settle normally while this request retains authority.
      if (identical(_nativePicker?.retired, abandoned)) {
        normalTerminal = current();
        _nativePicker = null;
      }
      if (normalTerminal && current() && session != null && token != null) {
        await session.clearNavigationIntent(
          activation: token,
          requestNonce: nonce,
        );
      }
      if (!_obsolete(ownerGeneration)) _notifyListeners();
    }
  }

  Future<Result<void>> _deleteAsset(int assetId, Exception? guard) async {
    final ownerGeneration = _generation;
    if (guard != null) return Result.error(guard);
    final result = await _repository.deleteAsset(submissionId!, assetId);
    return result.map((_) {
      if (_obsolete(ownerGeneration)) return;
      _context.assets.removeWhere((asset) => asset.id == assetId);
      _context.completeAssetObservation = _context.completeAssetObservation
          ?.where((asset) => asset.id != assetId)
          .toList(growable: false);
      _contextCommitted();
    });
  }

  void _contextCommitted() {
    _editorRevision++;
    _invalidateCandidates();
    _invalidatePreview();
    _notifyListeners();
  }

  void _invalidateCandidates() {
    _candidateRevision++;
    _context.candidates = null;
    _candidatesSnapshot = const commands.CommandResult(null, null, null, false);
  }

  void _invalidatePreview() {
    _previewGeneration++;
    _context.mergePreview = null;
    _previewSnapshot = const commands.CommandResult(null, null, null, false);
  }

  void _markDirty() {
    _context.recoveryObservation = null;
    _draftRevision++;
    _editorRevision++;
    _invalidatePreview();
    _invalidateCandidates();
    _isDirty = true;
    _notifyListeners();
  }

  Result<T> _unavailable<T>() =>
      Result.error(Exception('Editor non disponibile.'));

  ResultCommand<_EditorAction<T>, T> _createCommand<T>(
    String name,
    void Function(commands.CommandResult<void, Result<T>?>) publish,
  ) {
    final command = createResultCommand<_EditorAction<T>, T>((action) async {
      if (_disposed) return _unavailable<T>();
      return await action();
    }, debugName: 'admin_submission_editor_$name');
    void observeCompletion() {
      if (_released.contains(command) ||
          command.isRunningSync.value ||
          !_reserved.contains(command)) {
        return;
      }
      _afterCommandTurn(() {
        if (_released.contains(command) || command.isRunningSync.value) return;
        if (!_reserved.remove(command)) return;
        if (_disposed) {
          _release(command);
          return;
        }
        if (_obsolete(_commandGenerations.remove(command) ?? -1)) {
          _notifyListeners();
          return;
        }
        final terminal = command.results.value;
        if (identical(command, _saveCommand) &&
            (terminal.error != null || terminal.isRunning)) {
          _savePhase = _savePhase == AdminSavePhase.fields
              ? AdminSavePhase.unknownOutcome
              : AdminSavePhase.failed;
        }
        if (terminal.isRunning) {
          // An assertion bypasses normal terminal routing. Keep it fail-loud
          // and require a new owner without reporting synthetic success.
          _stopped = true;
        } else {
          publish(
            commands.CommandResult(
              null,
              terminal.data,
              terminal.error,
              false,
              stackTrace: terminal.stackTrace,
              errorReaction: terminal.errorReaction,
              isUndoValue: terminal.isUndoValue,
            ),
          );
        }
        _notifyListeners();
      });
    }

    command.isRunningSync.addListener(observeCompletion);
    _completionObservers[command] = observeCompletion;
    return command;
  }

  bool _admit<T>(
    ResultCommand<_EditorAction<T>, T> command,
    _EditorAction<T> action,
  ) {
    final ownerGeneration = _generation;
    _commandGenerations[command] = ownerGeneration;
    _reserved.add(command);
    if (!identical(command, _recoveryCommand)) {
      _context.recoveryObservation = null;
      if (_mutations.contains(command)) {
        _draftSession?.invalidateRecoveryObservations();
      }
    }
    if (_mutations.contains(command)) {
      _invalidateCandidates();
      // Apply already captured its committed tokens in the request closure.
      _invalidatePreview();
    }
    _notifyListeners();
    if (_disposed) {
      // Disposal from admission notification happens before run(), so no
      // physical completion notification will arrive for this reservation.
      _reserved.remove(command);
      _afterCommandTurn(() => _release(command));
    } else {
      command.run(
        () => _obsolete(ownerGeneration)
            ? Future.value(_unavailable<T>())
            : () async {
                final result = await action();
                if (result case Error<T>(
                  :final error,
                ) when !_obsolete(ownerGeneration)) {
                  if (error is AdminContentSubmissionApiException &&
                      (error.statusCode == 401 || error.statusCode == 403)) {
                    _recordRecoveryFailure(error);
                  }
                }
                return result;
              }(),
      );
    }
    return true;
  }

  /// Leaves upstream result dispatch, error reporting and finally together.
  void _afterCommandTurn(VoidCallback callback) {
    scheduleMicrotask(() => unawaited(Future<void>(callback)));
  }

  /// Permanently claims release before touching a private observer or Command.
  void _release(commands.Command<dynamic, dynamic> command) {
    if (_released.contains(command) ||
        !_disposed ||
        command.isRunningSync.value) {
      return;
    }
    _released.add(command);
    _reserved.remove(command);
    final observer = _completionObservers.remove(command);
    if (observer != null) command.isRunningSync.removeListener(observer);
    command.dispose();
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
    _localCheckpointRequests.clear();
    _auth?.removeListener(_onAuthChanged);
    if (_draftSession != null) _abandonPicker();
    _draftSession?.revoke();
    _activeImageUploadTask?.cancel();
    _activeImageUploadTask = null;
    _afterCommandTurn(() {
      _commands.forEach(_release);
    });
    if (_notifyDepth == 0) {
      super.dispose();
    } else if (!_superDisposeQueued) {
      _superDisposeQueued = true;
      scheduleMicrotask(super.dispose);
    }
  }
}
