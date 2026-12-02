import 'dart:async';
import 'dart:io' show File;

import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/admin_submission_staged_asset_repository.dart';
import 'package:moliseis/utils/result.dart';

/// Whether persistence has established absence or the exact durable owner.
enum AdminDraftDurability { unknown, absent, durable }

/// Immutable runtime facts; only [physicalCheckpoint] is a stored checkpoint.
final class AdminDraftSessionState {
  /// Captures local truth independently of remote readiness and ownership.
  AdminDraftSessionState({
    required this.owner,
    required this.current,
    required this.effective,
    required this.durability,
    this.physicalCheckpoint,
    this.remoteBaseline,
    this.ready = false,
    this.hydrationPending = false,
    this.hydrationError,
    this.acceptedRemoteRevision,
    this.associatedCount,
    this.fieldRevision = 0,
    List<AdminSubmissionStagedAsset> assets = const [],
  }) : assets = List.unmodifiable(assets);

  /// Account, stable local session and optional remote target.
  final AdminDraftOwner owner;

  /// C: exact editable values, including incomplete input.
  final AdminDraftSnapshot current;

  /// E: comparison baseline; accepting remote state need not write disk.
  final AdminDraftSnapshot effective;

  /// P: exact last loaded/written checkpoint, absent only with known absence.
  final AdminSubmissionDraft? physicalCheckpoint;

  /// R: remote truth supplied by the caller; restored values are historical.
  final AdminRemoteBaseline? remoteBaseline;

  /// Knowledge of the owner, independently of current-field durability.
  final AdminDraftDurability durability;

  /// True only after draft loading and complete asset reconciliation.
  final bool ready;

  /// Whether the latest externally performed hydration is unsettled.
  final bool hydrationPending;

  /// Expected failure of the latest request; never a persistence baseline.
  final Exception? hydrationError;

  /// Runtime identity of accepted detail/assets context, never a server CAS.
  final int? acceptedRemoteRevision;

  /// Count observed with that exact accepted context; null means unknown.
  final int? associatedCount;

  /// Local field intent ordering, including edit-and-revert sequences.
  final int fieldRevision;

  /// Fully reconciled and explicitly ordered exact-owner descriptors.
  final List<AdminSubmissionStagedAsset> assets;

  /// User mutations since the effective baseline, not since the last disk IO.
  bool get hasUncheckpointedChanges => current != effective;

  /// Whether known physical content equals the current editable snapshot.
  bool get currentMatchesDisk =>
      durability == AdminDraftDurability.durable &&
      physicalCheckpoint?.snapshot == current;

  static const _unchanged = Object();

  AdminDraftSessionState _copy({
    AdminDraftOwner? owner,
    AdminDraftSnapshot? current,
    AdminDraftSnapshot? effective,
    Object? physicalCheckpoint = _unchanged,
    Object? remoteBaseline = _unchanged,
    AdminDraftDurability? durability,
    bool? ready,
    bool? hydrationPending,
    Object? hydrationError = _unchanged,
    Object? acceptedRemoteRevision = _unchanged,
    Object? associatedCount = _unchanged,
    int? fieldRevision,
    List<AdminSubmissionStagedAsset>? assets,
  }) => AdminDraftSessionState(
    owner: owner ?? this.owner,
    current: current ?? this.current,
    effective: effective ?? this.effective,
    physicalCheckpoint: identical(physicalCheckpoint, _unchanged)
        ? this.physicalCheckpoint
        : physicalCheckpoint as AdminSubmissionDraft?,
    remoteBaseline: identical(remoteBaseline, _unchanged)
        ? this.remoteBaseline
        : remoteBaseline as AdminRemoteBaseline?,
    durability: durability ?? this.durability,
    ready: ready ?? this.ready,
    hydrationPending: hydrationPending ?? this.hydrationPending,
    hydrationError: identical(hydrationError, _unchanged)
        ? this.hydrationError
        : hydrationError as Exception?,
    acceptedRemoteRevision: identical(acceptedRemoteRevision, _unchanged)
        ? this.acceptedRemoteRevision
        : acceptedRemoteRevision as int?,
    associatedCount: identical(associatedCount, _unchanged)
        ? this.associatedCount
        : associatedCount as int?,
    fieldRevision: fieldRevision ?? this.fieldRevision,
    assets: assets ?? this.assets,
  );
}

/// Immutable authority captured when an editing context is established.
///
/// Keep this token in that context's callbacks; reading a new token when a
/// delayed callback executes would authorize the replacement context instead.
final class AdminDraftActivation {
  AdminDraftActivation._(this._session, this.owner, this.generation);

  final AdminDraftSession _session;

  /// Exact account, session and target at capture time.
  final AdminDraftOwner owner;

  /// Distinguishes replacement activations even when the owner is unchanged.
  final int generation;
}

/// Immutable local fields and authority reviewed by one exit decision.
///
/// The captured effective baseline is independent of physical persistence.
/// Only this session can issue or validate this runtime-only context.
final class AdminDraftExitReview {
  AdminDraftExitReview._(this.activation, this._state);

  /// Exact activation that presented these fields.
  final AdminDraftActivation activation;
  final AdminDraftSessionState _state;

  /// Lossless C reviewed before the dialog opened.
  AdminDraftSnapshot get snapshot => _state.current;

  /// Reviewed E, which can differ from the physical checkpoint.
  AdminDraftSnapshot get effective => _state.effective;

  /// Intent revision, including edits that later return to the same fields.
  int get fieldRevision => _state.fieldRevision;
}

/// Captured authority issued synchronously before an external hydration.
final class AdminHydrationToken {
  AdminHydrationToken._(this.owner, this.generation, this.revision);

  /// Exact owner at admission.
  final AdminDraftOwner owner;

  /// Activation identity, including returning to the same durable session.
  final int generation;

  /// Latest-request ordering within the activation.
  final int revision;
}

/// One usable remote observation bound to the exact local intent it reviews.
///
/// It is runtime-only and never grants permission to replay a historical write.
final class AdminRecoveryObservation {
  AdminRecoveryObservation._(
    this._session,
    this._token,
    this.baseline,
    this.associatedCount,
    this.fieldRevision,
  );

  final AdminDraftSession _session;
  final AdminHydrationToken _token;

  /// Complete observed editable projection and exact server field token.
  final AdminRemoteBaseline baseline;

  /// Complete remote association count from that same detail response.
  final int associatedCount;

  /// Local field revision presented alongside this observation.
  final int fieldRevision;
}

/// Caller-carried admission context; validated again at local action entry.
typedef AdminAssetCapacityContext = ({
  AdminDraftOwner owner,
  int generation,
  int associatedCount,
  int? acceptedRemoteRevision,
});

/// Local draft/file arbitration shared by the application-owned Admin editor.
///
/// Callers own authentication and remote/platform work. No operation here
/// retires a durable owner. Revocation removes runtime authority immediately;
/// already-started commits can finish only under their original retained owner.
final class AdminDraftSession {
  /// Composes only domain-facing local repositories.
  AdminDraftSession({
    required AdminSubmissionDraftRepository draftRepository,
    required AdminSubmissionStagedAssetRepository stagedAssetRepository,
  }) : _drafts = draftRepository,
       _staged = stagedAssetRepository;

  final AdminSubmissionDraftRepository _drafts;
  final AdminSubmissionStagedAssetRepository _staged;
  AdminDraftSessionState? _state;
  Future<void> _tail = Future.value();
  ({Future<Result<void>> result, bool guarded})? _initializing;
  int _generation = 0;
  int _hydrationRevision = 0;
  AdminHydrationToken? _activeHydration;
  int _pending = 0;

  /// Current private local context, or null following explicit revocation.
  AdminDraftSessionState? get state => _state;

  /// Whether local initialization, arbitration or hydration is unsettled.
  bool get hasPendingLocalWork =>
      _state?.ready != true || _pending != 0 || _state!.hydrationPending;

  /// Captures a new activation after refusing abandonment of unsaved work.
  Future<Result<void>> activate(
    AdminDraftOwner provisionalOwner, {
    AdminDraftSnapshot? freshSnapshot,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false) return Future.value(_unavailable());
    final previous = _state;
    if (previous != null &&
        previous.owner.lookupKey == provisionalOwner.lookupKey) {
      return initialize(ownerValid: ownerValid);
    }
    if (previous != null &&
        (previous.hasUncheckpointedChanges ||
            _pending != 0 ||
            previous.hydrationPending)) {
      return Future.value(
        _unavailable('Local work must settle before switching.'),
      );
    }
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _initializing = null;
    final fresh = freshSnapshot ?? AdminDraftSnapshot();
    _state = AdminDraftSessionState(
      owner: provisionalOwner,
      current: fresh,
      effective: fresh,
      durability: AdminDraftDurability.unknown,
    );
    return initialize(ownerValid: ownerValid);
  }

  /// Shares one complete loading/reconciliation attempt; failure permits retry.
  Future<Result<void>> initialize({bool Function()? ownerValid}) {
    if (ownerValid?.call() == false || _state == null) {
      return Future.value(_unavailable());
    }
    if (_state!.ready) return Future.value(const Result.success(null));
    final generation = _generation;
    final owner = _state!.owner;
    bool current() =>
        ownerValid?.call() != false && _matches(owner, generation);
    final existing = _initializing;
    if (existing != null) {
      if (ownerValid == null && !existing.guarded) return existing.result;
      return existing.result.then((result) {
        if (result case Error<void>(error: _RetiredInitialization())) {
          if (current()) return initialize(ownerValid: ownerValid);
        }
        return result;
      });
    }
    const retired = Result<void>.error(_RetiredInitialization());
    final attempt = _serialize<void>(() async {
      if (!current()) return retired;
      if (_state!.durability == AdminDraftDurability.durable) {
        final reconciled = await _staged.reconcileAndLoad(owner);
        if (reconciled case Error<List<AdminSubmissionStagedAsset>>(
          :final error,
        )) {
          return Result.error(error);
        }
        if (!current()) return retired;
        _state = _state!._copy(
          ready: true,
          assets:
              (reconciled as Success<List<AdminSubmissionStagedAsset>>).value,
        );
        return const Result.success(null);
      }
      final loaded = await _drafts.loadDraft(
        accountId: owner.accountId,
        submissionId: owner.submissionId,
      );
      if (loaded case Error<AdminSubmissionDraft?>(:final error)) {
        return Result.error(error);
      }
      if (!current()) return retired;
      final draft = (loaded as Success<AdminSubmissionDraft?>).value;
      if (draft == null) {
        _state = _state!._copy(
          durability: AdminDraftDurability.absent,
          ready: true,
        );
        return const Result.success(null);
      }
      final restored = await _staged.reconcileAndLoad(draft.owner);
      if (restored case Error<List<AdminSubmissionStagedAsset>>(:final error)) {
        return Result.error(error);
      }
      if (!current()) return retired;
      _state = _restoredState(
        draft,
        (restored as Success<List<AdminSubmissionStagedAsset>>).value,
      );
      return const Result.success(null);
    });
    _initializing = (result: attempt, guarded: ownerValid != null);
    // Clear only this attempt; an obsolete completion cannot clear a new one.
    unawaited(
      attempt.then<void>(
        (_) {
          if (identical(_initializing?.result, attempt)) _initializing = null;
        },
        onError: (Object _, StackTrace _) {
          if (identical(_initializing?.result, attempt)) _initializing = null;
        },
      ),
    );
    return attempt;
  }

  /// Captures the caller's editing context without granting durable ownership.
  ///
  /// Normally capture after activation/restoration completes. A provisional
  /// token becomes stale if restoration supplies a different session owner.
  /// Capture once for the editing context, never inside a delayed callback.
  AdminDraftActivation? captureActivation() {
    final owner = _state?.owner;
    return owner == null
        ? null
        : AdminDraftActivation._(this, owner, _generation);
  }

  /// Validates this boundary's own token, including private session identity.
  bool isActivationCurrent(AdminDraftActivation? activation) =>
      activation != null && _validActivation(activation);

  /// Whether this exact installed draft needs staged-asset reconciliation.
  bool needsReadinessRecovery(AdminDraftActivation? activation) =>
      activation != null &&
      identical(activation._session, this) &&
      _matches(activation.owner, activation.generation) &&
      _state!.durability == AdminDraftDurability.durable &&
      !_state!.ready;

  /// Captures initialized C/E/P/R and existing recovery identities together.
  AdminDraftExitReview? captureExitReview(AdminDraftActivation activation) {
    if (!_validActivation(activation) || _state?.ready != true) return null;
    return AdminDraftExitReview._(activation, _state!);
  }

  /// Whether no reviewed field, baseline or recovery fact was superseded.
  bool isExitReviewCurrent(AdminDraftExitReview review) {
    if (!_validActivation(review.activation) || _state?.ready != true) {
      return false;
    }
    final current = _state!;
    final captured = review._state;
    return !current.hydrationPending &&
        current.current == captured.current &&
        current.effective == captured.effective &&
        current.fieldRevision == captured.fieldRevision &&
        current.physicalCheckpoint == captured.physicalCheckpoint &&
        _sameExitBaseline(current, captured);
  }

  bool _sameExitBaseline(
    AdminDraftSessionState current,
    AdminDraftSessionState captured,
  ) =>
      current.remoteBaseline == captured.remoteBaseline &&
      current.acceptedRemoteRevision == captured.acceptedRemoteRevision;

  /// Checkpoints only reviewed C after authoritative serialized validation.
  ///
  /// Ordinary checkpoint callers retain their existing capture timing. Once
  /// this write starts, later typing survives as current, uncheckpointed work.
  Future<Result<void>> checkpointReviewed(
    AdminDraftExitReview review, {
    bool Function()? ownerValid,
  }) => _serialize(() async {
    if (ownerValid?.call() == false || !isExitReviewCurrent(review)) {
      return _unavailable();
    }
    return await _writeCheckpoint(
      review._state,
      review.activation.generation,
      requireDurableOwner: true,
    );
  });

  /// Restores only reviewed E, preserving P/R, intents and staging.
  Future<Result<void>> discardReviewed(
    AdminDraftExitReview review, {
    bool Function()? ownerValid,
  }) => _serialize(() async {
    if (ownerValid?.call() == false || !isExitReviewCurrent(review)) {
      return _unavailable();
    }
    final captured = review._state;
    if (captured.current != captured.effective) {
      _state = _state!._copy(
        current: captured.effective,
        fieldRevision: captured.fieldRevision + 1,
      );
    }
    return const Result.success(null);
  });

  /// Confirms reviewed persistence without treating newer typing as saved.
  bool isExitCheckpointConfirmed(AdminDraftExitReview review) {
    if (!_validActivation(review.activation) || hasPendingLocalWork) {
      return false;
    }
    final current = _state!;
    final captured = review._state;
    final expected = AdminSubmissionDraft(
      owner: captured.owner,
      snapshot: captured.current,
      remoteBaseline: captured.remoteBaseline,
      fieldWriteIntent: captured.physicalCheckpoint?.fieldWriteIntent,
      navigationIntent: captured.physicalCheckpoint?.navigationIntent,
    );
    return current.current == captured.current &&
        current.effective == captured.current &&
        current.fieldRevision == captured.fieldRevision &&
        current.physicalCheckpoint == expected &&
        _sameExitBaseline(current, captured);
  }

  /// Confirms field-only discard without granting authority to another review.
  bool isExitDiscardConfirmed(AdminDraftExitReview review) {
    if (!_validActivation(review.activation) || hasPendingLocalWork) {
      return false;
    }
    final current = _state!;
    final captured = review._state;
    final changed = captured.current != captured.effective;
    return current.current == captured.effective &&
        current.effective == captured.effective &&
        current.fieldRevision == captured.fieldRevision + (changed ? 1 : 0) &&
        current.physicalCheckpoint == captured.physicalCheckpoint &&
        _sameExitBaseline(current, captured);
  }

  /// Replaces immutable C only for the caller's captured activation.
  ///
  /// Stale or foreign authority returns an error without changing any state.
  /// Ordinary typing neither rotates this authority nor implicitly persists.
  Result<void> setSnapshot(
    AdminDraftSnapshot snapshot, {
    required AdminDraftActivation activation,
  }) {
    if (!identical(activation._session, this) ||
        !_matches(activation.owner, activation.generation) ||
        _state?.ready != true) {
      return _unavailable();
    }
    if (_state!.current != snapshot) {
      _state = _state!._copy(
        current: snapshot,
        fieldRevision: _state!.fieldRevision + 1,
      );
    }
    return const Result.success(null);
  }

  /// Removes runtime authority without deleting any persisted session or file.
  void revoke() {
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _state = null;
    _initializing = null;
  }

  /// Explicitly persists a captured snapshot; ownership can force first write.
  Future<Result<void>> checkpoint({bool requireDurableOwner = false}) async {
    final generation = _generation;
    final owner = _state?.owner;
    if (owner == null) return _unavailable();
    final initialized = await initialize();
    if (initialized case Error<void>()) return initialized;
    // Restoration may replace a provisional session ID, never account/target.
    if (_generation != generation) return _unavailable();
    final restoredOwner = _state!.owner;
    return await _serialize(
      () => _checkpoint(
        restoredOwner,
        generation,
        requireDurableOwner: requireDurableOwner,
      ),
    );
  }

  Future<Result<void>> _checkpoint(
    AdminDraftOwner owner,
    int generation, {
    required bool requireDurableOwner,
  }) async {
    if (!_matches(owner, generation) || !_state!.ready) return _unavailable();
    final captured = _state!;
    return await _writeCheckpoint(
      captured,
      generation,
      requireDurableOwner: requireDurableOwner,
    );
  }

  Future<Result<void>> _writeCheckpoint(
    AdminDraftSessionState captured,
    int generation, {
    required bool requireDurableOwner,
  }) async {
    final owner = captured.owner;
    if (captured.durability == AdminDraftDurability.unknown) {
      return _unavailable();
    }
    if (captured.durability == AdminDraftDurability.absent &&
        captured.remoteBaseline == null &&
        !captured.hasUncheckpointedChanges &&
        !requireDurableOwner) {
      return const Result.success(null);
    }
    final draft = AdminSubmissionDraft(
      owner: owner,
      snapshot: captured.current,
      remoteBaseline: captured.remoteBaseline,
      fieldWriteIntent: captured.physicalCheckpoint?.fieldWriteIntent,
      navigationIntent: captured.physicalCheckpoint?.navigationIntent,
    );
    final physical = captured.physicalCheckpoint;
    final equivalent = physical == draft;
    final saved = equivalent
        ? const Result<void>.success(null)
        : await _drafts.saveDraft(draft);
    if (saved is Success<void> && _matches(owner, generation)) {
      _state = _state!._copy(
        physicalCheckpoint: equivalent ? physical : draft,
        effective: captured.current,
        durability: AdminDraftDurability.durable,
      );
    }
    return saved;
  }

  /// Reads and installs exact durable evidence inside the local lane.
  ///
  /// A local-new hint may follow adoption. A navigation request also requires
  /// its exact [navigationNonce], including when reusing an initialized owner.
  Future<Result<void>> activateBySession({
    required String accountId,
    required String sessionId,
    int? expectedSubmissionId,
    String? navigationNonce,
    bool Function()? ownerValid,
  }) {
    final generation = _generation;
    bool valid() => generation == _generation && ownerValid?.call() != false;
    return _serialize(() async {
      if (!valid()) return _unavailable();
      final result = await _drafts.loadDraftBySession(
        accountId: accountId,
        sessionId: sessionId,
      );
      if (!valid()) return _unavailable();
      if (result case Error<AdminSubmissionDraft?>(:final error)) {
        return Result.error(error);
      }
      final draft = (result as Success<AdminSubmissionDraft?>).value;
      if (draft == null ||
          draft.owner.accountId != accountId ||
          draft.owner.sessionId != sessionId ||
          (expectedSubmissionId != null &&
              draft.owner.submissionId != expectedSubmissionId) ||
          (navigationNonce != null &&
              draft.navigationIntent?.requestNonce != navigationNonce)) {
        return _unavailable('Resume session unavailable.');
      }
      final previous = _state;
      if (previous?.owner == draft.owner && previous?.ready == true) {
        return const Result.success(null);
      }
      if (previous != null &&
          (previous.hasUncheckpointedChanges || previous.hydrationPending)) {
        return _unavailable('Local work must settle before switching.');
      }
      final restored = await _staged.reconcileAndLoad(draft.owner);
      if (!valid()) return _unavailable();
      if (restored case Error<List<AdminSubmissionStagedAsset>>(:final error)) {
        return Result.error(error);
      }
      if (!identical(previous, _state)) return _unavailable();
      _generation++;
      _hydrationRevision = 0;
      _activeHydration = null;
      _state = _restoredState(
        draft,
        (restored as Success<List<AdminSubmissionStagedAsset>>).value,
      );
      return const Result.success(null);
    });
  }

  /// Reserves an ordinary checkpoint for the stable retiring activation.
  ///
  /// Runtime revocation follows synchronously in the caller. The reservation
  /// owns physical settlement only, and the same lane orders later reopen.
  Future<Result<void>>? checkpointOnRetirement(
    AdminDraftActivation activation,
  ) {
    if (!_validActivation(activation) || hasPendingLocalWork) return null;
    final captured = _state!;
    if (captured.durability == AdminDraftDurability.unknown ||
        !captured.hasUncheckpointedChanges) {
      return null;
    }
    return _serialize(
      () => _writeCheckpoint(
        captured,
        activation.generation,
        requireDurableOwner: true,
      ),
    );
  }

  AdminDraftSessionState _restoredState(
    AdminSubmissionDraft draft,
    List<AdminSubmissionStagedAsset> assets,
  ) => AdminDraftSessionState(
    owner: draft.owner,
    current: draft.snapshot,
    effective: draft.snapshot,
    physicalCheckpoint: draft,
    remoteBaseline: draft.remoteBaseline,
    durability: AdminDraftDurability.durable,
    ready: true,
    assets: assets,
  );

  /// Checkpoints captured A while preserving a newer explicit checkpoint B.
  ///
  /// A newer checkpoint B cannot replace an unresolved remote request A.
  Future<Result<void>> beginFieldWrite(
    AdminFieldWriteIntent intent, {
    required AdminDraftActivation activation,
    required AdminSubmissionDraft? checkpointAtCapture,
  }) => _serialize(() async {
    if (!_validActivation(activation)) return _unavailable();
    final current = _state!;
    final previous = current.physicalCheckpoint?.fieldWriteIntent;
    if (previous != null && previous != intent) {
      return _unavailable('Unresolved field write requires settlement.');
    }
    if (previous == intent) return const Result.success(null);
    if ((intent.kind == AdminFieldWriteKind.create) !=
        (current.owner.submissionId == null)) {
      return _unavailable();
    }
    final snapshot =
        current.physicalCheckpoint?.snapshot != checkpointAtCapture?.snapshot
        ? current.physicalCheckpoint!.snapshot
        : intent.snapshot;
    final draft = AdminSubmissionDraft(
      owner: current.owner,
      snapshot: snapshot,
      remoteBaseline: current.remoteBaseline,
      fieldWriteIntent: intent,
      navigationIntent: current.physicalCheckpoint?.navigationIntent,
    );
    final saved = await _drafts.saveDraft(draft);
    if (saved is Success<void> && _validActivation(activation)) {
      _state = _state!._copy(
        physicalCheckpoint: draft,
        effective: snapshot,
        durability: AdminDraftDurability.durable,
      );
    }
    return saved;
  });

  /// Retires an exactly rejected or fenced intent.
  ///
  /// The caller owns the remote proof. Historical R remains evidence, not fresh
  /// mutation authority. An absent intent is a local no-op, never confirmation.
  Future<Result<void>> settleFieldWriteIntent({
    required AdminDraftActivation activation,
    required String attemptId,
    required AdminFieldWriteKind kind,
    bool Function()? ownerValid,
  }) => _serialize(() async {
    if (ownerValid?.call() == false || !_validActivation(activation)) {
      return _unavailable();
    }
    final physical = _state!.physicalCheckpoint;
    final intent = physical?.fieldWriteIntent;
    if (intent == null) return const Result.success(null);
    if (intent.attemptId != attemptId || intent.kind != kind) {
      return _unavailable('Field write settlement authority mismatch.');
    }
    final draft = AdminSubmissionDraft(
      owner: physical!.owner,
      snapshot: physical.snapshot,
      remoteBaseline: physical.remoteBaseline,
      navigationIntent: physical.navigationIntent,
    );
    final saved = await _drafts.saveDraft(draft);
    if (saved is Success<void> && _validActivation(activation)) {
      _activeHydration = null;
      _state = _state!._copy(
        physicalCheckpoint: draft,
        acceptedRemoteRevision: null,
        associatedCount: null,
        hydrationPending: false,
      );
    }
    return saved;
  });

  /// Captures an explicit Create correction while retaining its server UUID.
  ///
  /// This is not a non-application claim: an earlier Create can still win the
  /// first-write-wins RPC. Only the latest request snapshot is replaced.
  Future<Result<void>> replaceRejectedCreateIntent({
    required AdminDraftActivation activation,
    required String attemptId,
    required AdminFieldWriteIntent replacement,
    required AdminSubmissionDraft? checkpointAtCapture,
  }) => _serialize(() async {
    if (!_validActivation(activation)) return _unavailable();
    final current = _state!;
    final old = current.physicalCheckpoint?.fieldWriteIntent;
    if (current.owner.submissionId != null ||
        old?.kind != AdminFieldWriteKind.create ||
        old?.attemptId != attemptId ||
        replacement.kind != AdminFieldWriteKind.create ||
        replacement.attemptId == attemptId) {
      return _unavailable('Create correction authority mismatch.');
    }
    final snapshot =
        current.physicalCheckpoint?.snapshot != checkpointAtCapture?.snapshot
        ? current.physicalCheckpoint!.snapshot
        : replacement.snapshot;
    final draft = AdminSubmissionDraft(
      owner: current.owner,
      snapshot: snapshot,
      remoteBaseline: current.physicalCheckpoint?.remoteBaseline,
      fieldWriteIntent: replacement,
      navigationIntent: current.physicalCheckpoint?.navigationIntent,
    );
    final saved = await _drafts.saveDraft(draft);
    if (saved is Success<void> && _validActivation(activation)) {
      _state = _state!._copy(
        physicalCheckpoint: draft,
        effective: snapshot,
        durability: AdminDraftDurability.durable,
      );
    }
    return saved;
  });

  /// Settles only the captured Update; never replaces newer C or checkpoint B.
  Future<Result<void>> confirmFieldWrite({
    required AdminDraftActivation activation,
    required String attemptId,
    required AdminRemoteBaseline baseline,
    int? associatedCount,
  }) => _serialize(() async {
    if (!_validActivation(activation) ||
        associatedCount != null &&
            (associatedCount < 0 || associatedCount > 5)) {
      return _unavailable();
    }
    final current = _state!;
    final physical = current.physicalCheckpoint;
    if (physical == null ||
        current.owner.submissionId == null ||
        physical.fieldWriteIntent?.kind != AdminFieldWriteKind.update ||
        physical.fieldWriteIntent?.attemptId != attemptId) {
      return _unavailable();
    }
    final draft = AdminSubmissionDraft(
      owner: current.owner,
      snapshot: physical.snapshot,
      remoteBaseline: baseline,
      navigationIntent: physical.navigationIntent,
    );
    final saved = await _drafts.saveDraft(draft);
    if (saved is Success<void> && _validActivation(activation)) {
      _state = _state!._copy(
        physicalCheckpoint: draft,
        remoteBaseline: baseline,
        acceptedRemoteRevision: ++_hydrationRevision,
        associatedCount: associatedCount,
        hydrationPending: false,
        hydrationError: null,
      );
      _activeHydration = null;
    }
    return saved;
  });

  /// Atomically adopts a confirmed Create without changing the logical session.
  ///
  /// All old target-bound authority becomes stale. Capture fresh authority only
  /// for the admitted Save continuation and newly rendered editor callbacks.
  Future<Result<void>> adoptRemoteIdentity({
    required AdminDraftActivation activation,
    required String attemptId,
    required int submissionId,
    required AdminRemoteBaseline baseline,
  }) => _serialize(() async {
    if (!_validActivation(activation)) return _unavailable();
    final old = _state!;
    final result = await _drafts.adoptRemoteIdentity(
      owner: old.owner,
      submissionId: submissionId,
      attemptId: attemptId,
      remoteBaseline: baseline,
    );
    if (result case Error<AdminSubmissionDraft>(:final error)) {
      return Result.error(error);
    }
    if (!_validActivation(activation)) return _unavailable();
    final draft = (result as Success<AdminSubmissionDraft>).value;
    // Typing remains admitted while storage commits. Preserve the latest C/E
    // rather than restoring the state captured before that await.
    final latest = _state!;
    // The target change invalidates old exact tokens, while ordered session
    // resolution can still follow this adoption in the same editing session.
    _hydrationRevision = 0;
    _activeHydration = null;
    _initializing = null;
    _state = latest._copy(
      owner: draft.owner,
      physicalCheckpoint: draft,
      remoteBaseline: draft.remoteBaseline,
      hydrationPending: false,
      acceptedRemoteRevision: null,
      associatedCount: null,
      assets: latest.assets
          .map(
            (asset) => AdminSubmissionStagedAsset(
              owner: draft.owner,
              digest: asset.digest,
              relativePath: asset.relativePath,
              progress: asset.progress,
              progressInvalid: asset.progressInvalid,
            ),
          )
          .toList(),
    );
    return const Result.success(null);
  });

  /// Accepts fresh complete capacity for the confirmed field projection.
  ///
  /// This cannot replace C/E/P or authorize a different remote field version.
  Future<Result<void>> confirmAssociatedContext({
    required AdminDraftActivation activation,
    required AdminRemoteBaseline baseline,
    required int associatedCount,
  }) => _serialize(() async {
    if (!_validActivation(activation) ||
        associatedCount < 0 ||
        associatedCount > 5) {
      return _unavailable();
    }
    final confirmed = _state!.remoteBaseline;
    if (confirmed == null ||
        confirmed.modifiedAtToken == null ||
        confirmed.modifiedAtToken != baseline.modifiedAtToken ||
        confirmed.status != baseline.status ||
        !confirmed.snapshot.sameRemoteProjection(baseline.snapshot)) {
      return _unavailable('Remote context changed.');
    }
    _activeHydration = null;
    _state = _state!._copy(
      acceptedRemoteRevision: ++_hydrationRevision,
      associatedCount: associatedCount,
      hydrationPending: false,
      hydrationError: null,
    );
    return const Result.success(null);
  });

  /// Resolves only an exact current descriptor; no network work occurs here.
  Future<Result<File>> resolveAssetFile(AdminSubmissionStagedAsset asset) {
    if (_state?.owner != asset.owner ||
        !_state!.assets.any(
          (item) =>
              item.digest == asset.digest &&
              item.relativePath == asset.relativePath,
        )) {
      return Future.value(Result.error(Exception('Staged owner unavailable.')));
    }
    return _staged.resolveAbsolutePath(asset);
  }

  /// Durably advances a receipt, then publishes only into its captured session.
  Future<Result<void>> saveAssetProgress(
    AdminSubmissionStagedAsset asset,
    AdminStagedAssetProgress progress, {
    required AdminDraftActivation activation,
  }) => _serialize(() async {
    if (!_validActivation(activation) || asset.owner != _state!.owner) {
      return _unavailable();
    }
    final saved = await _staged.saveProgress(asset: asset, progress: progress);
    if (saved is Success<void> && _validActivation(activation)) {
      _state = _state!._copy(
        assets: _state!.assets
            .map(
              (item) => item.digest == asset.digest
                  ? AdminSubmissionStagedAsset(
                      owner: item.owner,
                      digest: item.digest,
                      relativePath: item.relativePath,
                      progress: progress,
                    )
                  : item,
            )
            .toList(),
      );
    }
    return saved;
  });

  /// Writes a route-only nonce after checkpointing the exact durable owner.
  Future<Result<void>> setNavigationIntent({
    required AdminDraftActivation activation,
    required String requestNonce,
    bool Function()? ownerValid,
  }) => _serialize(() async {
    bool current() =>
        ownerValid?.call() != false && _validActivation(activation);
    if (!current()) return _unavailable();
    final checkpointed = await _checkpoint(
      activation.owner,
      activation.generation,
      requireDurableOwner: true,
    );
    if (checkpointed is Error<void> || !current()) {
      return checkpointed is Error<void> ? checkpointed : _unavailable();
    }
    final saved = await _drafts.saveNavigationIntent(
      owner: activation.owner,
      requestNonce: requestNonce,
    );
    if (saved case Error<AdminSubmissionDraft>(:final error)) {
      return Result.error(error);
    }
    if (_validActivation(activation)) {
      _state = _state!._copy(
        physicalCheckpoint: (saved as Success<AdminSubmissionDraft>).value,
      );
    }
    return const Result.success(null);
  });

  /// Compares the exact nonce; cleanup A cannot consume a later request B.
  Future<Result<void>> clearNavigationIntent({
    required AdminDraftActivation activation,
    required String requestNonce,
  }) => _serialize(() async {
    if (!_validActivation(activation)) return _unavailable();
    final saved = await _drafts.clearNavigationIntent(
      owner: activation.owner,
      requestNonce: requestNonce,
    );
    if (saved case Error<AdminSubmissionDraft>(:final error)) {
      return Result.error(error);
    }
    if (_validActivation(activation)) {
      _state = _state!._copy(
        physicalCheckpoint: (saved as Success<AdminSubmissionDraft>).value,
      );
    }
    return const Result.success(null);
  });

  bool _validActivation(AdminDraftActivation activation) =>
      identical(activation._session, this) &&
      _matches(activation.owner, activation.generation) &&
      _state!.ready;

  /// Supersedes older remote requests immediately, without fetching anything.
  AdminHydrationToken? admitHydration() {
    final current = _state;
    if (current == null ||
        !current.ready ||
        current.owner.submissionId == null) {
      return null;
    }
    final token = AdminHydrationToken._(
      current.owner,
      _generation,
      ++_hydrationRevision,
    );
    _activeHydration = token;
    _state = current._copy(
      hydrationPending: true,
      hydrationError: null,
      acceptedRemoteRevision: null,
      associatedCount: null,
    );
    return token;
  }

  bool _authoritative(AdminHydrationToken token) =>
      identical(_activeHydration, token) &&
      _matches(token.owner, token.generation) &&
      token.revision == _hydrationRevision;

  /// Revokes selectable recovery callbacks when another mutation is admitted.
  ///
  /// Accepted R and physical truth are unaffected; the mutation's own captured
  /// authority still governs its later phases.
  void invalidateRecoveryObservations() {
    _activeHydration = null;
  }

  /// Captures a usable latest response without accepting its fields or token.
  ///
  /// The caller must supply the response belonging to [token]. Capture after
  /// hydration publication has settled; field edits invalidate this choice.
  AdminRecoveryObservation? captureRecoveryObservation(
    AdminHydrationToken token,
    AdminRemoteBaseline baseline, {
    required int associatedCount,
  }) {
    if (!_authoritative(token) ||
        _state?.ready != true ||
        _state!.hydrationPending ||
        _state!.hydrationError != null ||
        associatedCount < 0 ||
        associatedCount > 5 ||
        baseline.modifiedAtToken == null) {
      return null;
    }
    return AdminRecoveryObservation._(
      this,
      token,
      baseline,
      associatedCount,
      _state!.fieldRevision,
    );
  }

  /// Checks the observation's private boundary, activation and local revision.
  bool isRecoveryObservationCurrent(AdminRecoveryObservation? observation) =>
      observation != null &&
      identical(observation._session, this) &&
      _authoritative(observation._token) &&
      _state?.ready == true &&
      !_state!.hydrationPending &&
      _state!.hydrationError == null &&
      _state!.fieldRevision == observation.fieldRevision;

  /// Applies a qualified local decision, persisting explicit Accept only.
  Future<Result<void>> reconcile(
    AdminRecoveryObservation observation, {
    required bool acceptRemote,
    bool Function()? ownerValid,
  }) => _serialize(() async {
    if (ownerValid?.call() == false ||
        !isRecoveryObservationCurrent(observation) ||
        _state!.physicalCheckpoint?.fieldWriteIntent != null ||
        !acceptRemote &&
            observation.baseline.status != AdminSubmissionStatus.pending) {
      return _unavailable('Recovery observation is unavailable.');
    }
    final captured = _state!;
    final baseline = observation.baseline;
    if (acceptRemote) {
      final result = await _writeCheckpoint(
        captured._copy(current: baseline.snapshot, remoteBaseline: baseline),
        observation._token.generation,
        requireDurableOwner: true,
      );
      if (result is Error<void> ||
          !_matches(captured.owner, observation._token.generation)) {
        return result;
      }
    }

    final current = _state!;
    final sameObservation = _authoritative(observation._token);
    final useAcceptedFields =
        acceptRemote && current.fieldRevision == captured.fieldRevision;
    if (sameObservation) _activeHydration = null;
    _state = current._copy(
      current: useAcceptedFields ? baseline.snapshot : current.current,
      remoteBaseline: baseline,
      fieldRevision: current.fieldRevision + 1,
      acceptedRemoteRevision: sameObservation
          ? observation._token.revision
          : current.acceptedRemoteRevision,
      associatedCount: sameObservation
          ? observation.associatedCount
          : current.associatedCount,
    );
    return const Result.success(null);
  });

  /// Releases the exact hydration request when its presentation departs.
  void abandonHydration(AdminHydrationToken token) {
    if (!_authoritative(token)) return;
    _activeHydration = null;
    _state = _state!._copy(hydrationPending: false);
  }

  /// Publishes only the latest supplied response when local intent is safe.
  Future<Result<bool>> acceptHydration(
    AdminHydrationToken token,
    AdminRemoteBaseline baseline, {
    required int associatedCount,
    bool requireReconciliation = false,
    bool Function()? ownerValid,
  }) => _serialize(() async {
    if (ownerValid?.call() == false) {
      abandonHydration(token);
      return const Result.success(false);
    }
    if (!_authoritative(token)) return const Result.success(false);
    if (associatedCount < 0 || associatedCount > 5) {
      _state = _state!._copy(
        hydrationPending: false,
        hydrationError: Exception('Unavailable associated capacity.'),
      );
      return Result.error(Exception('Unavailable associated capacity.'));
    }
    final current = _state!;
    if (requireReconciliation || current.hasUncheckpointedChanges) {
      _state = current._copy(hydrationPending: false);
      return const Result.success(false);
    }
    final physical = current.physicalCheckpoint;
    final previous = current.remoteBaseline;
    final savedRemote = physical?.remoteBaseline;
    final unconfirmed =
        physical?.fieldWriteIntent != null ||
        physical != null &&
            (savedRemote == null ||
                !physical.snapshot.sameRemoteProjection(savedRemote.snapshot));
    if (unconfirmed &&
        !current.current.sameRemoteProjection(baseline.snapshot)) {
      if (previous == null ||
          !previous.snapshot.sameRemoteProjection(baseline.snapshot)) {
        _state = current._copy(hydrationPending: false);
        return const Result.success(false);
      }
      // Remote metadata refreshed compatibly; retain checkpointed local edits.
      _state = current._copy(
        remoteBaseline: baseline,
        hydrationPending: false,
        hydrationError: null,
        acceptedRemoteRevision: token.revision,
        associatedCount: associatedCount,
      );
    } else {
      _state = current._copy(
        current: baseline.snapshot,
        effective: baseline.snapshot,
        fieldRevision: current.fieldRevision + 1,
        remoteBaseline: baseline,
        hydrationPending: false,
        hydrationError: null,
        acceptedRemoteRevision: token.revision,
        associatedCount: associatedCount,
      );
    }
    return const Result.success(true);
  });

  /// Records a current failure; older tokens are never revived by it.
  Future<Result<bool>> rejectHydration(
    AdminHydrationToken token,
    Exception error,
  ) => _serialize(() async {
    if (!_authoritative(token)) return const Result.success(false);
    _state = _state!._copy(hydrationPending: false, hydrationError: error);
    return const Result.success(true);
  });

  /// Captures qualified local admission; historical restored R is insufficient.
  AdminAssetCapacityContext? get capacityContext {
    final current = _state;
    if (current == null || !current.ready) return null;
    if (current.owner.submissionId == null) {
      return (
        owner: current.owner,
        generation: _generation,
        associatedCount: 0,
        acceptedRemoteRevision: null,
      );
    }
    if (current.hydrationPending ||
        current.hydrationError != null ||
        current.acceptedRemoteRevision == null ||
        current.associatedCount == null) {
      return null;
    }
    return (
      owner: current.owner,
      generation: _generation,
      associatedCount: current.associatedCount!,
      acceptedRemoteRevision: current.acceptedRemoteRevision,
    );
  }

  /// Acquires already-attributed bytes without picker, upload or remote calls.
  Future<Result<AdminSubmissionStagedAsset>> acquire(
    File source, {
    required AdminAssetCapacityContext? capacity,
  }) {
    final owner = _state?.owner;
    final generation = _generation;
    return _serialize(() async {
      if (owner == null ||
          !_matches(owner, generation) ||
          !_state!.ready ||
          capacity == null ||
          capacity != capacityContext) {
        return Result.error(Exception('Unavailable associated capacity.'));
      }
      final checkpointed = await _checkpoint(
        owner,
        generation,
        requireDurableOwner: true,
      );
      if (checkpointed case Error<void>(:final error)) {
        return Result.error(error);
      }
      if (!_matches(owner, generation)) {
        return Result.error(Exception('Owner revoked.'));
      }
      final acquired = await _staged.acquire(
        owner: owner,
        source: source,
        associatedCount: capacity.associatedCount,
      );
      if (_matches(owner, generation)) {
        // Intake can repair stale descriptors even when this candidate fails.
        // Publish the complete durable survivor list instead of stale RAM.
        final reconciled = await _staged.reconcileAndLoad(owner);
        if (_matches(owner, generation)) {
          if (reconciled case Success<List<AdminSubmissionStagedAsset>>(
            :final value,
          )) {
            _state = _state!._copy(assets: value);
          } else {
            _state = _state!._copy(ready: false, assets: const []);
            if (acquired is Success<AdminSubmissionStagedAsset>) {
              return Result.error(
                (reconciled as Error<List<AdminSubmissionStagedAsset>>).error,
              );
            }
          }
        }
      }
      return acquired;
    });
  }

  /// Removes a captured exact descriptor, retaining its durable parent.
  Future<Result<void>> remove(AdminSubmissionStagedAsset asset) {
    final generation = _generation;
    return _serialize(() async {
      if (!_matches(asset.owner, generation) || !_state!.ready) {
        return _unavailable();
      }
      if (!_state!.assets.any(
        (item) =>
            item.digest == asset.digest &&
            item.relativePath == asset.relativePath,
      )) {
        return const Result.success(null);
      }
      final removed = await _staged.remove(
        owner: asset.owner,
        digest: asset.digest,
      );
      if (removed is Success<void> && _matches(asset.owner, generation)) {
        _state = _state!._copy(
          assets: _state!.assets
              .where((entry) => entry.digest != asset.digest)
              .toList(),
        );
      }
      return removed;
    });
  }

  bool _matches(AdminDraftOwner owner, int generation) =>
      _generation == generation && _state?.owner == owner;

  Result<void> _unavailable([String message = 'Local owner is unavailable.']) =>
      Result.error(Exception(message));

  Future<Result<T>> _serialize<T>(Future<Result<T>> Function() action) async {
    final previous = _tail;
    final released = Completer<void>();
    _tail = released.future;
    _pending++;
    await previous;
    try {
      return await action();
    } finally {
      _pending--;
      released.complete();
    }
  }
}

final class _RetiredInitialization implements Exception {
  const _RetiredInitialization();
}
