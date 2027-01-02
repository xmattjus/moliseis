import 'dart:io' show File;

import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/utils/result.dart';

/// Runtime-only editor facts. Every instance belongs to one open editor.
final class AdminEditorSessionState {
  AdminEditorSessionState({
    required this.owner,
    required this.current,
    required this.effective,
    this.remoteBaseline,
    this.hydrationPending = false,
    this.acceptedRemoteRevision,
    this.detail,
    this.block,
    this.choiceDue = false,
    this.fieldRevision = 0,
    this.fieldWriteIntent,
    List<AdminSelectedAsset> assets = const [],
  }) : assets = List.unmodifiable(assets);

  final AdminEditorOwner owner;
  final AdminEditorSnapshot current;
  final AdminEditorSnapshot effective;
  final AdminRemoteBaseline? remoteBaseline;
  final bool hydrationPending;
  final int? acceptedRemoteRevision;

  /// The last remote detail read, also when its fields were not accepted.
  /// Confirmed decisions and photo changes are part of it.
  final AdminSubmission? detail;

  /// Why remote changes are not allowed, or null. Only the session writes it.
  final AdminEditorBlock? block;

  /// A choice between local and remote fields is due. It outlives a failed
  /// read, which must not turn an undecided version into write authority.
  final bool choiceDue;
  final int fieldRevision;
  final AdminFieldWriteIntent? fieldWriteIntent;
  final List<AdminSelectedAsset> assets;

  /// Whether Save, photos and moderation must wait.
  ///
  /// An unresolved Create is not in the way of its own correction or replay.
  bool get changesBlocked => switch (fieldWriteIntent?.kind) {
    AdminFieldWriteKind.update => true,
    AdminFieldWriteKind.create =>
      block != null && block is! AdminEditorUnknownOutcome,
    null => block != null,
  };

  bool get hasDiscardableWork =>
      current != effective || fieldWriteIntent != null || assets.isNotEmpty;

  /// Whether anything still has to be saved remotely.
  bool get isDirty =>
      remoteBaseline == null ||
      !current.sameRemoteProjection(remoteBaseline!.snapshot) ||
      assets.isNotEmpty ||
      fieldWriteIntent != null;

  /// Whether the server no longer lists a photo that was already associated.
  bool isAssociationMissing(AdminSelectedAsset asset) {
    final association = asset.progress?.association;
    return association != null &&
        !(detail?.assets.contains(association) ?? false);
  }

  static const _unset = Object();

  AdminEditorSessionState _copy({
    AdminEditorOwner? owner,
    AdminEditorSnapshot? current,
    AdminEditorSnapshot? effective,
    Object? remoteBaseline = _unset,
    bool? hydrationPending,
    Object? acceptedRemoteRevision = _unset,
    AdminSubmission? detail,
    Object? block = _unset,
    bool? choiceDue,
    int? fieldRevision,
    Object? fieldWriteIntent = _unset,
    List<AdminSelectedAsset>? assets,
  }) => AdminEditorSessionState(
    owner: owner ?? this.owner,
    current: current ?? this.current,
    effective: effective ?? this.effective,
    remoteBaseline: identical(remoteBaseline, _unset)
        ? this.remoteBaseline
        : remoteBaseline as AdminRemoteBaseline?,
    hydrationPending: hydrationPending ?? this.hydrationPending,
    acceptedRemoteRevision: identical(acceptedRemoteRevision, _unset)
        ? this.acceptedRemoteRevision
        : acceptedRemoteRevision as int?,
    detail: detail ?? this.detail,
    block: identical(block, _unset) ? this.block : block as AdminEditorBlock?,
    choiceDue: choiceDue ?? this.choiceDue,
    fieldRevision: fieldRevision ?? this.fieldRevision,
    fieldWriteIntent: identical(fieldWriteIntent, _unset)
        ? this.fieldWriteIntent
        : fieldWriteIntent as AdminFieldWriteIntent?,
    assets: assets ?? this.assets,
  );
}

/// Authority token captured by callbacks belonging to this editor activation.
final class AdminEditorActivation {
  AdminEditorActivation._(this._session, this.owner, this.generation);
  final AdminEditorSession _session;
  final AdminEditorOwner owner;
  final int generation;
}

/// Fields and revision shown by one exit decision.
final class AdminEditorExitReview {
  AdminEditorExitReview._(this.activation, this._state);
  final AdminEditorActivation activation;
  final AdminEditorSessionState _state;
  AdminEditorSnapshot get snapshot => _state.current;
  AdminEditorSnapshot get effective => _state.effective;
  int get fieldRevision => _state.fieldRevision;
}

/// Token ordering one in-flight remote detail observation.
final class AdminHydrationToken {
  AdminHydrationToken._(this.owner, this.generation, this.revision);
  final AdminEditorOwner owner;
  final int generation;
  final int revision;
}

typedef AdminAssetCapacityContext = ({
  AdminEditorOwner owner,
  int generation,
  int associatedCount,
  int? acceptedRemoteRevision,
});

/// In-memory state owner for a single open private Admin editor.
///
/// It performs no local persistence. Remote reads and writes remain caller
/// responsibilities; this boundary only qualifies their captured intent and
/// retains the live files and acknowledged receipts for this editor.
final class AdminEditorSession {
  AdminEditorSession();

  AdminEditorSessionState? _value;
  int _revision = 0;
  int _generation = 0;
  int _hydrationRevision = 0;
  AdminEditorActivation? _activation;
  AdminHydrationToken? _activeHydration;
  final Map<String, File> _filesByDigest = {};

  /// Selected photos that the server may have associated without an answer.
  final Set<String> _unknownAssociations = {};

  AdminEditorSessionState? get _state => _value;
  set _state(AdminEditorSessionState? value) {
    _value = value;
    _revision++;
  }

  AdminEditorSessionState? get state => _state;

  /// Changes with every fact of this session, to expire open confirmations.
  int get revision => _revision;
  bool get hasPendingLocalWork => _state?.hydrationPending ?? true;

  Result<void> activate(AdminEditorOwner owner) {
    if (_state?.owner == owner) return const Result.success(null);
    if (_state?.hasDiscardableWork == true) {
      return _unavailable('Local work must settle before switching.');
    }
    _install(owner);
    return const Result.success(null);
  }

  void _install(AdminEditorOwner owner) {
    final snapshot = AdminEditorSnapshot();
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _filesByDigest.clear();
    _unknownAssociations.clear();
    _state = AdminEditorSessionState(
      owner: owner,
      current: snapshot,
      effective: snapshot,
    );
  }

  /// The same token for as long as this activation lasts.
  AdminEditorActivation? captureActivation() {
    final owner = _state?.owner;
    if (owner == null) return null;
    final current = _activation;
    return current != null && _validActivation(current)
        ? current
        : _activation = AdminEditorActivation._(this, owner, _generation);
  }

  bool isActivationCurrent(AdminEditorActivation? activation) =>
      activation != null && _validActivation(activation);

  AdminEditorExitReview? captureExitReview(AdminEditorActivation activation) =>
      _validActivation(activation)
      ? AdminEditorExitReview._(activation, _state!)
      : null;

  bool isExitReviewCurrent(AdminEditorExitReview review) =>
      _validActivation(review.activation) &&
      _state!.current == review._state.current &&
      _state!.effective == review._state.effective &&
      _state!.fieldRevision == review._state.fieldRevision;

  Result<void> setSnapshot(
    AdminEditorSnapshot snapshot, {
    required AdminEditorActivation activation,
  }) {
    if (!_validActivation(activation)) return _unavailable();
    if (_state!.current != snapshot) {
      _state = _state!._copy(
        current: snapshot,
        fieldRevision: _state!.fieldRevision + 1,
        block: _blockWithoutComparison,
      );
      _activeHydration = null;
    }
    return const Result.success(null);
  }

  void revoke() {
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _state = null;
    _filesByDigest.clear();
    _unknownAssociations.clear();
  }

  Result<void> beginFieldWrite(
    AdminFieldWriteIntent intent, {
    required AdminEditorActivation activation,
  }) {
    if (!_validActivation(activation)) return _unavailable();
    final prior = _state!.fieldWriteIntent;
    if (prior != null && prior != intent) {
      return _unavailable('Unresolved field write requires settlement.');
    }
    if ((intent.kind == AdminFieldWriteKind.create) !=
        (_state!.owner.submissionId == null)) {
      return _unavailable();
    }
    _state = _state!._copy(
      fieldWriteIntent: intent,
      // The permission to send the same Update again is used once.
      block: intent.kind == AdminFieldWriteKind.update && _state!.block != null
          ? const AdminEditorUnknownOutcome()
          : _blockWithoutComparison,
    );
    _activeHydration = null;
    return const Result.success(null);
  }

  /// Records why remote changes are not allowed.
  void blockChanges(AdminEditorBlock reason) =>
      _state = _state?._copy(block: reason);

  /// Keeps a field write without a usable answer. [retryAllowed] never loses
  /// what an earlier refusal of the same Create proved.
  void leaveWriteUnknown({bool retryAllowed = false}) {
    final previous = _state?.block;
    blockChanges(
      AdminEditorUnknownOutcome(
        retryAllowed:
            retryAllowed ||
            previous is AdminEditorUnknownOutcome && previous.retryAllowed,
      ),
    );
  }

  /// Ends a refused write, which leaves [block] in place.
  Result<void> settleFieldWriteIntent({
    required AdminEditorActivation activation,
    required String attemptId,
    required AdminFieldWriteKind kind,
    AdminEditorBlock? block,
  }) {
    if (!_validActivation(activation)) return _unavailable();
    final intent = _state!.fieldWriteIntent;
    if (intent == null) return const Result.success(null);
    if (intent.attemptId != attemptId || intent.kind != kind) {
      return _unavailable('Field write settlement authority mismatch.');
    }
    _state = _state!._copy(fieldWriteIntent: null, block: block);
    return const Result.success(null);
  }

  Result<void> replaceRejectedCreateIntent({
    required AdminEditorActivation activation,
    required String attemptId,
    required AdminFieldWriteIntent replacement,
  }) {
    final intent = _state?.fieldWriteIntent;
    if (!_validActivation(activation) ||
        _state!.owner.submissionId != null ||
        intent?.kind != AdminFieldWriteKind.create ||
        intent?.attemptId != attemptId ||
        replacement.kind != AdminFieldWriteKind.create ||
        replacement.attemptId == attemptId) {
      return _unavailable();
    }
    _state = _state!._copy(
      fieldWriteIntent: replacement,
      block: const AdminEditorUnknownOutcome(),
    );
    _activeHydration = null;
    return const Result.success(null);
  }

  /// Records a saved Update. Its reply, unlike a read, does not prove which
  /// photos the submission has.
  Result<void> confirmFieldWrite({
    required AdminEditorActivation activation,
    required String attemptId,
    required AdminSubmission detail,
    required bool photosRead,
  }) {
    final intent = _state?.fieldWriteIntent;
    if (!_validActivation(activation) ||
        intent?.kind != AdminFieldWriteKind.update ||
        intent?.attemptId != attemptId ||
        (photosRead && detail.assets.length > 5)) {
      return _unavailable();
    }
    final state = _state!;
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    final same = intent!.snapshot.sameRemoteProjection(baseline.snapshot);
    _activeHydration = null;
    _state = state._copy(
      fieldWriteIntent: null,
      remoteBaseline: baseline,
      effective: same ? intent.snapshot : baseline.snapshot,
      block: _blockAfterWrite(same: same, status: detail.status),
      choiceDue: !same || detail.status != AdminSubmissionStatus.pending,
      acceptedRemoteRevision: photosRead ? ++_hydrationRevision : null,
      detail: photosRead
          ? detail
          : detail.copyWith(assets: state.detail?.assets ?? const []),
      hydrationPending: false,
    );
    return const Result.success(null);
  }

  /// Moves this editor, with its files and newer typing, to the created row.
  Result<void> adoptRemoteIdentity({
    required AdminEditorActivation activation,
    required String attemptId,
    required AdminSubmission detail,
  }) {
    final intent = _state?.fieldWriteIntent;
    if (!_validActivation(activation) ||
        detail.id <= 0 ||
        intent?.kind != AdminFieldWriteKind.create ||
        intent?.attemptId != attemptId ||
        detail.assets.length > 5) {
      return _unavailable();
    }
    final state = _state!;
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    final same = intent!.snapshot.sameRemoteProjection(baseline.snapshot);
    final newOwner = AdminEditorOwner(
      accountId: state.owner.accountId,
      sessionId: state.owner.sessionId,
      submissionId: detail.id,
    );
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _state = state._copy(
      owner: newOwner,
      fieldWriteIntent: null,
      remoteBaseline: baseline,
      effective: same ? intent.snapshot : baseline.snapshot,
      block: _blockAfterWrite(same: same, status: detail.status),
      choiceDue: !same || detail.status != AdminSubmissionStatus.pending,
      acceptedRemoteRevision: ++_hydrationRevision,
      detail: detail,
      hydrationPending: false,
      assets: state.assets
          .map(
            (asset) => _selectedAsset(newOwner, asset.digest, asset.progress),
          )
          .toList(),
    );
    return const Result.success(null);
  }

  /// The server may keep other fields, or answer about a later status.
  AdminEditorBlock? _blockAfterWrite({
    required bool same,
    required AdminSubmissionStatus status,
  }) => status != AdminSubmissionStatus.pending
      ? const AdminEditorRemoteFinal()
      : same
      ? null
      : const AdminEditorRemoteChanged();

  /// Records a detail that is not a baseline for the fields yet.
  void observeDetail(AdminSubmission detail) =>
      _state = _state?._copy(detail: detail);

  /// Records a confirmed moderation decision.
  void recordDecision(
    AdminSubmissionStatus status, [
    AdminSubmissionPromotion? promotion,
  ]) => _state = _state?._copy(
    detail: _state?.detail?.copyWith(status: status, promotion: promotion),
  );

  /// Adds or replaces one confirmed photo. Other absences stay known.
  void recordPhoto(AdminSubmissionAsset photo) => _setPhotos([
    ...?_state?.detail?.assets.where((item) => item.id != photo.id),
    photo,
  ]);

  void recordPhotoRemoval(int id) =>
      _setPhotos([...?_state?.detail?.assets.where((item) => item.id != id)]);

  void _setPhotos(List<AdminSubmissionAsset> photos) =>
      _state = _state?._copy(detail: _state?.detail?.copyWith(assets: photos));

  /// Accepts the photos of the read that follows a Save, if the fields are
  /// still the saved ones. Current fields are never replaced.
  Result<void> confirmSavedDetail(
    AdminSubmission detail, {
    required AdminEditorActivation activation,
  }) {
    if (!_validActivation(activation)) return _unavailable();
    observeDetail(detail);
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    final accepted = _state!.remoteBaseline;
    if (detail.assets.length > 5 ||
        accepted == null ||
        accepted.modifiedAtToken != baseline.modifiedAtToken ||
        accepted.status != baseline.status ||
        !accepted.snapshot.sameRemoteProjection(baseline.snapshot)) {
      blockChanges(
        baseline.status == AdminSubmissionStatus.pending
            ? const AdminEditorRemoteChanged()
            : const AdminEditorRemoteFinal(),
      );
      return _unavailable('Remote context changed.');
    }
    _activeHydration = null;
    _state = _state!._copy(
      acceptedRemoteRevision: ++_hydrationRevision,
      hydrationPending: false,
    );
    return const Result.success(null);
  }

  Result<File> resolveAssetFile(AdminSelectedAsset asset) {
    final state = _state;
    if (state?.owner != asset.owner ||
        !state!.assets.any((item) => item.digest == asset.digest) ||
        !_filesByDigest.containsKey(asset.digest)) {
      return Result.error(Exception('Selected file is unavailable.'));
    }
    return Result.success(_filesByDigest[asset.digest]!);
  }

  Result<void> saveAssetProgress(
    AdminSelectedAsset asset,
    AdminSelectedAssetProgress progress, {
    required AdminEditorActivation activation,
  }) => _setAssetProgress(asset, progress, activation);

  /// Discards the upload receipt of a selected image without association.
  ///
  /// The file and the selection stay, so the image can be uploaded again.
  Result<void> clearAssetProgress(
    AdminSelectedAsset asset, {
    required AdminEditorActivation activation,
  }) => _setAssetProgress(asset, null, activation);

  Result<void> _setAssetProgress(
    AdminSelectedAsset asset,
    AdminSelectedAssetProgress? progress,
    AdminEditorActivation activation,
  ) {
    if (!_validActivation(activation) || activation.owner != asset.owner) {
      return _unavailable();
    }
    final index = _state!.assets.indexWhere(
      (item) => item.digest == asset.digest,
    );
    if (index < 0) return _unavailable('Selected file is unavailable.');
    if (progress == null &&
        _state!.assets[index].progress?.association != null) {
      return _unavailable('Selected file is already associated.');
    }
    final updated = [..._state!.assets];
    updated[index] = _selectedAsset(asset.owner, asset.digest, progress);
    _state = _state!._copy(assets: updated);
    return const Result.success(null);
  }

  /// Keeps an association of [asset] without a usable answer. Only its
  /// receipt ends the doubt: a later refusal is about another request.
  void leaveAssociationUnknown(AdminSelectedAsset asset) {
    if (_state?.owner == asset.owner) _unknownAssociations.add(asset.digest);
  }

  AdminHydrationToken? admitHydration() {
    final current = _state;
    if (current == null || current.owner.submissionId == null) {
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
      acceptedRemoteRevision: null,
      block: const AdminEditorUnread(),
    );
    return token;
  }

  bool _authoritative(AdminHydrationToken token) =>
      identical(_activeHydration, token) && _latest(token);

  bool _latest(AdminHydrationToken token) =>
      _matches(token.owner, token.generation) &&
      token.revision == _hydrationRevision;

  /// An edit or a write makes the comparison obsolete, not the block.
  AdminEditorBlock? get _blockWithoutComparison => switch (_state?.block) {
    AdminEditorRemoteChanged() => const AdminEditorRemoteChanged(),
    AdminEditorRemoteFinal() => const AdminEditorRemoteFinal(),
    AdminEditorUnknownOutcome(:final retryAllowed) => AdminEditorUnknownOutcome(
      retryAllowed: retryAllowed,
    ),
    final other => other,
  };

  /// Whether [comparison] still describes these fields and the last read.
  bool isComparisonCurrent(AdminRemoteComparison comparison) =>
      identical(_state?.block?.comparison, comparison);

  /// Takes one side of the comparison shown, without saving anything.
  Result<void> reconcile(
    AdminRemoteComparison comparison, {
    required bool acceptRemote,
  }) {
    final remote = comparison.remote;
    final pending = remote.status == AdminSubmissionStatus.pending;
    if (!isComparisonCurrent(comparison) ||
        _state!.fieldWriteIntent != null ||
        (!acceptRemote && !pending)) {
      return _unavailable('The comparison is obsolete.');
    }
    _state = _state!._copy(
      current: acceptRemote ? remote.snapshot : null,
      effective: remote.snapshot,
      remoteBaseline: remote,
      fieldRevision: _state!.fieldRevision + (acceptRemote ? 1 : 0),
      acceptedRemoteRevision: _hydrationRevision,
      block: pending ? null : const AdminEditorRemoteFinal(),
      choiceDue: false,
    );
    return const Result.success(null);
  }

  /// Ends the pending mark of the read that [token] started.
  ///
  /// Local edits may already have invalidated its observation, so this never
  /// asks for, grants or removes that authority. Retired and older reads do
  /// not match and change nothing.
  void settleHydration(AdminHydrationToken token) {
    if (!_latest(token) || !_state!.hydrationPending) return;
    _state = _state!._copy(hydrationPending: false);
  }

  /// Applies a read, or leaves it as a comparison when a choice is needed.
  Result<bool> acceptHydration(
    AdminHydrationToken token,
    AdminSubmission detail, {
    bool requireReconciliation = false,
  }) {
    if (!_authoritative(token)) return const Result.success(false);
    _activeHydration = null;
    if (detail.assets.length > 5) {
      _state = _state!._copy(hydrationPending: false);
      return Result.error(Exception('Unavailable associated capacity.'));
    }
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    final previous = _state!;
    final hasEdits = previous.current != previous.effective;
    final compatible =
        previous.remoteBaseline?.snapshot.sameRemoteProjection(
          baseline.snapshot,
        ) ==
        true;
    final choiceDue = requireReconciliation || previous.choiceDue;
    final writePending = previous.fieldWriteIntent != null;
    final finalized = detail.status != AdminSubmissionStatus.pending;
    if (choiceDue || (hasEdits && !compatible) || writePending) {
      final comparison = AdminRemoteComparison(
        local: previous.current,
        remote: baseline,
      );
      _state = previous._copy(
        hydrationPending: false,
        detail: detail,
        block: finalized
            ? AdminEditorRemoteFinal(comparison)
            : writePending
            ? AdminEditorUnknownOutcome(comparison: comparison)
            : AdminEditorRemoteChanged(comparison),
        choiceDue: choiceDue || !compatible,
      );
      return const Result.success(false);
    }
    _state = previous._copy(
      current: hasEdits ? null : baseline.snapshot,
      effective: hasEdits ? null : baseline.snapshot,
      fieldRevision: previous.fieldRevision + (hasEdits ? 0 : 1),
      remoteBaseline: baseline,
      detail: detail,
      hydrationPending: false,
      acceptedRemoteRevision: token.revision,
      block: finalized ? const AdminEditorRemoteFinal() : null,
    );
    return const Result.success(true);
  }

  /// Ends the last read without a detail. Later edits do not change why.
  Result<bool> rejectHydration(
    AdminHydrationToken token,
    AdminEditorBlock reason,
  ) {
    if (!_latest(token)) return const Result.success(false);
    _activeHydration = null;
    _state = _state!._copy(hydrationPending: false, block: reason);
    return const Result.success(true);
  }

  AdminAssetCapacityContext? get capacityContext {
    final current = _state;
    if (current == null) return null;
    if (current.owner.submissionId == null) {
      return (
        owner: current.owner,
        generation: _generation,
        associatedCount: 0,
        acceptedRemoteRevision: null,
      );
    }
    final detail = current.detail;
    if (current.acceptedRemoteRevision == null || detail == null) return null;
    return (
      owner: current.owner,
      generation: _generation,
      associatedCount: detail.assets.length,
      acceptedRemoteRevision: current.acceptedRemoteRevision,
    );
  }

  Result<AdminSelectedAsset> acquire(
    File source, {
    required AdminAssetCapacityContext? capacity,
    required AdminEditorActivation activation,
    required String digest,
  }) {
    final state = _state;
    if (state == null ||
        !_validActivation(activation) ||
        capacity == null ||
        capacity != capacityContext) {
      return Result.error(Exception('Unavailable associated capacity.'));
    }
    try {
      if (!AdminSelectedAsset.isValidDigest(digest)) {
        return Result.error(Exception('Invalid selected file digest.'));
      }
      final existing = state.assets.where((asset) => asset.digest == digest);
      if (existing.isNotEmpty) {
        _filesByDigest[digest] ??= source;
        return Result.success(existing.first);
      }
      final pendingLocalAssets = state.assets
          .where((asset) => asset.progress?.associationId == null)
          .length;
      if (capacity.associatedCount + pendingLocalAssets >= 5) {
        return Result.error(Exception('Unavailable associated capacity.'));
      }
      final selected = _selectedAsset(state.owner, digest);
      _filesByDigest[digest] = source;
      _state = state._copy(assets: [...state.assets, selected]);
      return Result.success(selected);
    } on Exception catch (error) {
      return Result.error(error);
    }
  }

  /// Forgets a selected photo. If the server may have it without a receipt,
  /// changes stay blocked until its photos are read again.
  Result<void> remove(AdminSelectedAsset asset) {
    final state = _state;
    if (state == null || state.owner != asset.owner) return _unavailable();
    final selected = state.assets
        .where((item) => item.digest == asset.digest)
        .firstOrNull;
    if (selected == null) return const Result.success(null);
    _filesByDigest.remove(asset.digest);
    final unknown =
        _unknownAssociations.remove(asset.digest) &&
        selected.progress?.association == null;
    _state = state._copy(
      assets: state.assets
          .where((item) => item.digest != asset.digest)
          .toList(),
      block: unknown
          ? _blockWithoutComparison ?? const AdminEditorPhotosUnknown()
          : state.block,
    );
    return const Result.success(null);
  }

  AdminSelectedAsset _selectedAsset(
    AdminEditorOwner owner,
    String digest, [
    AdminSelectedAssetProgress? progress,
  ]) => AdminSelectedAsset(owner: owner, digest: digest, progress: progress);

  bool _validActivation(AdminEditorActivation activation) =>
      identical(activation._session, this) &&
      _matches(activation.owner, activation.generation);
  bool _matches(AdminEditorOwner owner, int generation) =>
      _generation == generation && _state?.owner == owner;
  Result<void> _unavailable([String message = 'Local owner is unavailable.']) =>
      Result.error(Exception(message));
}
