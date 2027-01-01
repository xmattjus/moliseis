import 'dart:io' show File;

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
    this.hydrationError,
    this.acceptedRemoteRevision,
    this.detail,
    this.fieldRevision = 0,
    this.fieldWriteIntent,
    List<AdminSelectedAsset> assets = const [],
  }) : assets = List.unmodifiable(assets);

  final AdminEditorOwner owner;
  final AdminEditorSnapshot current;
  final AdminEditorSnapshot effective;
  final AdminRemoteBaseline? remoteBaseline;
  final bool hydrationPending;
  final Exception? hydrationError;
  final int? acceptedRemoteRevision;

  /// The last remote detail read, also when its fields were not accepted.
  /// Confirmed decisions and photo changes are part of it.
  final AdminSubmission? detail;
  final int fieldRevision;
  final AdminFieldWriteIntent? fieldWriteIntent;
  final List<AdminSelectedAsset> assets;

  bool get hasDiscardableWork =>
      current != effective || fieldWriteIntent != null || assets.isNotEmpty;

  static const _unset = Object();

  AdminEditorSessionState _copy({
    AdminEditorOwner? owner,
    AdminEditorSnapshot? current,
    AdminEditorSnapshot? effective,
    Object? remoteBaseline = _unset,
    bool? hydrationPending,
    Object? hydrationError = _unset,
    Object? acceptedRemoteRevision = _unset,
    AdminSubmission? detail,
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
    hydrationError: identical(hydrationError, _unset)
        ? this.hydrationError
        : hydrationError as Exception?,
    acceptedRemoteRevision: identical(acceptedRemoteRevision, _unset)
        ? this.acceptedRemoteRevision
        : acceptedRemoteRevision as int?,
    detail: detail ?? this.detail,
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

/// One remote observation qualified against the exact local field revision.
final class AdminRecoveryObservation {
  AdminRecoveryObservation._(
    this._session,
    this._token,
    this.baseline,
    this.fieldRevision,
  );
  final AdminEditorSession _session;
  final AdminHydrationToken _token;
  final AdminRemoteBaseline baseline;
  final int fieldRevision;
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

  AdminEditorSessionState? _state;
  int _generation = 0;
  int _hydrationRevision = 0;
  AdminHydrationToken? _activeHydration;
  final Map<String, File> _filesByDigest = {};

  AdminEditorSessionState? get state => _state;
  bool get hasPendingLocalWork => _state?.hydrationPending ?? true;

  Result<void> activate(AdminEditorOwner owner, {bool Function()? ownerValid}) {
    if (ownerValid?.call() == false) return _unavailable();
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
    _state = AdminEditorSessionState(
      owner: owner,
      current: snapshot,
      effective: snapshot,
    );
  }

  AdminEditorActivation? captureActivation() {
    final owner = _state?.owner;
    return owner == null
        ? null
        : AdminEditorActivation._(this, owner, _generation);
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
      );
      invalidateRecoveryObservations();
    }
    return const Result.success(null);
  }

  void revoke() {
    _generation++;
    _hydrationRevision = 0;
    _activeHydration = null;
    _state = null;
    _filesByDigest.clear();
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
    _state = _state!._copy(fieldWriteIntent: intent);
    invalidateRecoveryObservations();
    return const Result.success(null);
  }

  Result<void> settleFieldWriteIntent({
    required AdminEditorActivation activation,
    required String attemptId,
    required AdminFieldWriteKind kind,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false || !_validActivation(activation)) {
      return _unavailable();
    }
    final intent = _state!.fieldWriteIntent;
    if (intent == null) return const Result.success(null);
    if (intent.attemptId != attemptId || intent.kind != kind) {
      return _unavailable('Field write settlement authority mismatch.');
    }
    _state = _state!._copy(fieldWriteIntent: null);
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
    _state = _state!._copy(fieldWriteIntent: replacement);
    invalidateRecoveryObservations();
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
    _activeHydration = null;
    _state = state._copy(
      fieldWriteIntent: null,
      remoteBaseline: baseline,
      effective: intent!.snapshot.sameRemoteProjection(baseline.snapshot)
          ? intent.snapshot
          : baseline.snapshot,
      acceptedRemoteRevision: photosRead ? ++_hydrationRevision : null,
      detail: photosRead
          ? detail
          : detail.copyWith(assets: state.detail?.assets ?? const []),
      hydrationPending: false,
      hydrationError: null,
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
      effective: intent!.snapshot.sameRemoteProjection(baseline.snapshot)
          ? intent.snapshot
          : baseline.snapshot,
      acceptedRemoteRevision: ++_hydrationRevision,
      detail: detail,
      hydrationPending: false,
      hydrationError: null,
      assets: state.assets
          .map(
            (asset) => _selectedAsset(newOwner, asset.digest, asset.progress),
          )
          .toList(),
    );
    return const Result.success(null);
  }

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
    if (detail.assets.length > 5) return _unavailable();
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    final accepted = _state!.remoteBaseline;
    if (accepted == null ||
        accepted.modifiedAtToken != baseline.modifiedAtToken ||
        accepted.status != baseline.status ||
        !accepted.snapshot.sameRemoteProjection(baseline.snapshot)) {
      return _unavailable('Remote context changed.');
    }
    _activeHydration = null;
    _state = _state!._copy(
      acceptedRemoteRevision: ++_hydrationRevision,
      hydrationPending: false,
      hydrationError: null,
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
      hydrationError: null,
      acceptedRemoteRevision: null,
    );
    return token;
  }

  bool _authoritative(AdminHydrationToken token) =>
      identical(_activeHydration, token) &&
      _matches(token.owner, token.generation) &&
      token.revision == _hydrationRevision;

  void invalidateRecoveryObservations() => _activeHydration = null;

  AdminRecoveryObservation? captureRecoveryObservation(
    AdminHydrationToken token,
  ) {
    final detail = _state?.detail;
    if (!_authoritative(token) ||
        _state!.hydrationPending ||
        _state!.hydrationError != null ||
        detail?.modifiedAtToken == null) {
      return null;
    }
    return AdminRecoveryObservation._(
      this,
      token,
      AdminRemoteBaseline.fromSubmission(detail!),
      _state!.fieldRevision,
    );
  }

  bool isRecoveryObservationCurrent(AdminRecoveryObservation? observation) =>
      observation != null &&
      identical(observation._session, this) &&
      _authoritative(observation._token) &&
      !_state!.hydrationPending &&
      _state!.hydrationError == null &&
      _state!.fieldRevision == observation.fieldRevision;

  /// Qualifies one local choice against exactly the remote version reviewed.
  Result<void> reconcile(
    AdminRecoveryObservation observation, {
    required bool acceptRemote,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false ||
        !isRecoveryObservationCurrent(observation) ||
        _state!.fieldWriteIntent != null ||
        (!acceptRemote &&
            observation.baseline.status != AdminSubmissionStatus.pending)) {
      return _unavailable('Recovery observation is unavailable.');
    }
    final captured = _state!;
    final same = _authoritative(observation._token);
    final adoptFields =
        acceptRemote && captured.fieldRevision == observation.fieldRevision;
    if (same) _activeHydration = null;
    _state = captured._copy(
      current: adoptFields ? observation.baseline.snapshot : captured.current,
      effective: observation.baseline.snapshot,
      remoteBaseline: observation.baseline,
      fieldRevision: captured.fieldRevision + (adoptFields ? 1 : 0),
      acceptedRemoteRevision: same
          ? observation._token.revision
          : captured.acceptedRemoteRevision,
    );
    return const Result.success(null);
  }

  void abandonHydration(AdminHydrationToken token) {
    if (!_authoritative(token)) return;
    _activeHydration = null;
    _state = _state!._copy(hydrationPending: false);
  }

  /// Ends the pending mark of the read that [token] started.
  ///
  /// Local edits may already have invalidated its observation, so this never
  /// asks for, grants or removes that authority. Retired and older reads do
  /// not match and change nothing.
  void settleHydration(AdminHydrationToken token) {
    if (!_matches(token.owner, token.generation) ||
        token.revision != _hydrationRevision ||
        !_state!.hydrationPending) {
      return;
    }
    _state = _state!._copy(hydrationPending: false);
  }

  Result<bool> acceptHydration(
    AdminHydrationToken token,
    AdminSubmission detail, {
    bool requireReconciliation = false,
    bool Function()? ownerValid,
  }) {
    if (ownerValid?.call() == false) {
      abandonHydration(token);
      return const Result.success(false);
    }
    if (!_authoritative(token)) return const Result.success(false);
    if (detail.assets.length > 5) {
      final error = Exception('Unavailable associated capacity.');
      _state = _state!._copy(hydrationPending: false, hydrationError: error);
      return Result.error(error);
    }
    final baseline = AdminRemoteBaseline.fromSubmission(detail);
    observeDetail(detail);
    final current = _state!;
    final hasEdits = current.current != current.effective;
    final compatible =
        current.remoteBaseline?.snapshot.sameRemoteProjection(
          baseline.snapshot,
        ) ==
        true;
    if (requireReconciliation ||
        (hasEdits && !compatible) ||
        current.fieldWriteIntent != null) {
      _state = current._copy(hydrationPending: false);
      return const Result.success(false);
    }
    _state = current._copy(
      current: hasEdits ? current.current : baseline.snapshot,
      effective: hasEdits && compatible ? current.effective : baseline.snapshot,
      fieldRevision: current.fieldRevision + (hasEdits ? 0 : 1),
      remoteBaseline: baseline,
      hydrationPending: false,
      hydrationError: null,
      acceptedRemoteRevision: token.revision,
    );
    _activeHydration = null;
    return const Result.success(true);
  }

  Result<bool> rejectHydration(AdminHydrationToken token, Exception error) {
    if (!_authoritative(token)) return const Result.success(false);
    _state = _state!._copy(hydrationPending: false, hydrationError: error);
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
    if (current.hydrationPending ||
        current.hydrationError != null ||
        current.acceptedRemoteRevision == null ||
        detail == null) {
      return null;
    }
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

  Result<void> remove(AdminSelectedAsset asset) {
    final state = _state;
    if (state == null || state.owner != asset.owner) return _unavailable();
    if (!state.assets.any((item) => item.digest == asset.digest)) {
      return const Result.success(null);
    }
    _filesByDigest.remove(asset.digest);
    _state = state._copy(
      assets: state.assets
          .where((item) => item.digest != asset.digest)
          .toList(),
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
