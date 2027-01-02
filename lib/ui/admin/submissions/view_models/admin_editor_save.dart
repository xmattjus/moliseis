import 'dart:io' show File;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_fields.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_photos.dart';
import 'package:moliseis/utils/result.dart';

/// What one Save was asked to send, whatever is typed later.
typedef _Draft = ({
  AdminEditorActivation activation,
  AdminEditorSnapshot fields,
  Exception? error,
  Set<String> photos,
  AdminRemoteBaseline? baseline,
  int? remoteRevision,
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

/// Saves the fields and then the photos, and settles an unknown outcome.
final class AdminEditorSave {
  /// Saves the work of [session] for the presentation that [isCurrent].
  AdminEditorSave({
    required AdminEditorSession session,
    required AdminEditorOperations operations,
    required AdminEditorFields fields,
    required AdminContentSubmissionRepository repository,
    required AdminEditorUpload upload,
    required bool Function(AdminEditorActivation?) isCurrent,
    required VoidCallback notify,
  }) : _session = session,
       _operations = operations,
       _fields = fields,
       _repository = repository,
       _upload = upload,
       _isCurrent = isCurrent,
       _notify = notify;

  final AdminEditorSession _session;
  final AdminEditorOperations _operations;
  final AdminEditorFields _fields;
  final AdminContentSubmissionRepository _repository;
  final AdminEditorUpload _upload;
  final bool Function(AdminEditorActivation?) _isCurrent;
  final VoidCallback _notify;

  AdminSaveProgress _progress = AdminSaveProgress.notStarted;

  /// Photos of the last valid Save. Its fields are not kept: only a pending
  /// write may send captured fields again, and the session holds those.
  Set<String>? _capturedPhotos;

  /// How far the last Save went, separate from its admission.
  AdminSaveProgress get progress => _progress;

  /// Forgets the Save of a closed editor.
  void reset() {
    _progress = AdminSaveProgress.notStarted;
    _capturedPhotos = null;
  }

  AdminFieldWriteIntent? get _pending => _session.state?.fieldWriteIntent;

  bool get _retryAllowed => switch (_session.state?.block) {
    AdminEditorUnknownOutcome(:final retryAllowed) => retryAllowed,
    _ => false,
  };

  /// Whether the current fields and photos can be saved now.
  bool get canRequest =>
      _operations.canAdmit && !(_session.state?.changesBlocked ?? true);

  /// Whether an earlier Save can go on with what it captured.
  bool get canResume {
    final pending = _pending;
    if (pending?.kind == AdminFieldWriteKind.update) {
      return _operations.canAdmit && _retryAllowed;
    }
    if (!canRequest) return false;
    if (pending != null) return true;
    final state = _session.state!;
    final captured = _capturedPhotos;
    return state.remoteBaseline?.modifiedAtToken != null &&
        state.assets.any((photo) => captured?.contains(photo.digest) ?? true);
  }

  /// Captures the work to save before notifying or deferred entry.
  bool request({
    required AdminEditorActivation? activation,
    bool resumeCaptured = false,
  }) {
    if (!_isCurrent(activation) || !(resumeCaptured ? canResume : canRequest)) {
      return false;
    }
    final state = _session.state!;
    final detail = state.detail;
    final now = (
      activation: activation!,
      fields: state.current,
      error: detail != null && detail.status != AdminSubmissionStatus.pending
          ? Exception(
              'I contributi pubblicati o rifiutati non sono modificabili.',
            )
          : _fields.saveError,
      photos: {for (final photo in state.assets) photo.digest},
      baseline: state.remoteBaseline,
      remoteRevision: state.acceptedRemoteRevision,
    );
    final draft = resumeCaptured ? _resumed(now) : now;
    // A Create refused before dispatch may go on with the corrected fields.
    final correcting =
        !resumeCaptured &&
        _pending != null &&
        _retryAllowed &&
        draft.error == null;
    if (draft.error == null) _capturedPhotos = draft.photos;
    _progress = AdminSaveProgress.fields;
    return _operations.admit(
      _operations.save,
      () => _run(draft, correcting: correcting),
    );
  }

  /// The captured work that is still unfinished, against the current version.
  ///
  /// Without a pending write the fields are settled, and the accepted version
  /// may be a later one. Taking its own fields leaves only photos to send.
  _Draft _resumed(_Draft now) => (
    activation: now.activation,
    fields: _pending?.snapshot ?? now.baseline!.snapshot,
    error: null,
    photos: _capturedPhotos?.intersection(now.photos) ?? now.photos,
    baseline: now.baseline,
    remoteRevision: now.remoteRevision,
  );

  Future<Result<void>> _run(_Draft draft, {required bool correcting}) async {
    var end = AdminSaveProgress.failed;
    try {
      final written = await _writeFields(draft, correcting: correcting);
      if (written case Error<AdminEditorActivation>(:final error)) {
        return Result.error(error);
      }
      end = AdminSaveProgress.partial;
      final activation = (written as Success<AdminEditorActivation>).value;
      for (final digest in draft.photos) {
        final sent = await _sendPhoto(digest, activation);
        if (sent is Error<void>) return sent;
      }
      final read = await _readAgain(activation);
      if (read is Success<void>) end = AdminSaveProgress.completed;
      return read;
    } finally {
      // Also after an unexpected error, which keeps its own reporting.
      if (_operations.save.isOwned) {
        _progress = end;
        if (_pending != null && _session.state?.block == null) {
          _session.leaveWriteUnknown();
        }
      }
    }
  }

  /// Shows [step] and says whether the work may still go on.
  bool _enter(AdminSaveProgress step, AdminEditorActivation activation) {
    if (!_isCurrent(activation)) return false;
    _progress = step;
    _notify();
    return _isCurrent(activation);
  }

  /// Creates or updates the submission, and returns its activation.
  Future<Result<AdminEditorActivation>> _writeFields(
    _Draft draft, {
    bool correcting = false,
  }) async {
    final activation = draft.activation;
    if (!_enter(AdminSaveProgress.fields, activation)) {
      return editorUnavailable();
    }
    final pending = _pending;
    final isNew = activation.owner.submissionId == null;
    if (pending == null) {
      if (draft.error case final error?) return Result.error(error);
      if (!isNew && !_isReviewed(draft)) return editorUnavailable();
    } else if (!isNew && !_retryAllowed) {
      return editorUnavailable();
    }
    final version = draft.baseline?.modifiedAtToken;
    if (pending == null && !isNew) {
      if (version == null) {
        return Result.error(
          Exception('Ricarica il contributo prima di salvare.'),
        );
      }
      if (draft.fields.sameRemoteProjection(draft.baseline!.snapshot)) {
        return Result.success(activation);
      }
    }
    final intent = pending == null || correcting
        ? AdminFieldWriteIntent(
            kind: isNew
                ? AdminFieldWriteKind.create
                : AdminFieldWriteKind.update,
            attemptId: AdminEditorOwner(
              accountId: activation.owner.accountId,
            ).sessionId,
            snapshot: draft.fields,
            expectedModifiedAt: isNew ? null : version,
          )
        : pending;
    final begun = correcting
        ? _session.replaceRejectedCreateIntent(
            activation: activation,
            attemptId: pending!.attemptId,
            replacement: intent,
          )
        : _session.beginFieldWrite(intent, activation: activation);
    if (begun case Error<void>(:final error)) return Result.error(error);
    final reply = await _send(intent, activation);
    if (!_isCurrent(activation)) return editorUnavailable();
    if (reply case Error<AdminSubmission>(:final error)) {
      _recordRefusal(intent, error, activation, firstRequest: pending == null);
      return Result.error(error);
    }
    final detail = (reply as Success<AdminSubmission>).value;
    if (!_enter(AdminSaveProgress.adoption, activation)) {
      return editorUnavailable();
    }
    return await _adopt(draft, intent, detail);
  }

  /// Whether the version accepted at admission is still the accepted one.
  bool _isReviewed(_Draft draft) {
    final state = _session.state!;
    return state.block == null &&
        state.acceptedRemoteRevision == draft.remoteRevision &&
        state.remoteBaseline == draft.baseline &&
        draft.baseline?.status == AdminSubmissionStatus.pending;
  }

  Future<Result<AdminSubmission>> _send(
    AdminFieldWriteIntent intent,
    AdminEditorActivation activation,
  ) async {
    final request = _fields.requestFor(intent.snapshot);
    if (activation.owner.submissionId case final id?) {
      return await _repository.update(
        id,
        request,
        expectedModifiedAt: intent.expectedModifiedAt,
      );
    }
    final created = await _repository.create(
      request,
      clientSubmissionId: activation.owner.sessionId,
    );
    return created.map((value) => value.submission);
  }

  /// Binds the editor to the saved row, without replacing newer typing.
  Future<Result<AdminEditorActivation>> _adopt(
    _Draft draft,
    AdminFieldWriteIntent intent,
    AdminSubmission detail,
  ) async {
    final isNew = intent.kind == AdminFieldWriteKind.create;
    final settled = isNew
        ? _session.adoptRemoteIdentity(
            activation: draft.activation,
            attemptId: intent.attemptId,
            detail: detail,
          )
        : _session.confirmFieldWrite(
            activation: draft.activation,
            attemptId: intent.attemptId,
            detail: detail,
            photosRead: false,
          );
    if (settled case Error<void>(:final error)) return Result.error(error);
    final state = _session.state!;
    final activation = _session.captureActivation()!;
    if (state.block != null) {
      return Result.error(
        Exception('Il contributo remoto è cambiato. Confronta le modifiche.'),
      );
    }
    if (isNew &&
        draft.error == null &&
        !draft.fields.sameRemoteProjection(intent.snapshot)) {
      // Replay of Create establishes the same target. The separate fields
      // captured at this Save admission now require a conditional Update.
      return await _writeFields((
        activation: activation,
        fields: draft.fields,
        error: null,
        photos: draft.photos,
        baseline: state.remoteBaseline,
        remoteRevision: state.acceptedRemoteRevision,
      ));
    }
    return Result.success(activation);
  }

  // These codes are proven by this endpoint's validation/zero-row branches.
  // They describe one request, never all requests for an unresolved intent.
  static bool _refusedBeforeDispatch(Exception error) => switch (error) {
    AdminContentSubmissionApiException(
      statusCode: 400,
      code: 'VALIDATION_ERROR',
    ) ||
    AdminContentSubmissionApiException(
      statusCode: 422,
      code: 'ADMIN_PROFILE_INCOMPLETE',
    ) => true,
    _ => false,
  };

  static bool _updateNotApplied(Exception error) => switch (error) {
    AdminChangeNotDispatched() ||
    AdminContentSubmissionApiException(
      statusCode: 409,
      code: 'SUBMISSION_CHANGED' || 'INVALID_STATUS_TRANSITION',
    ) ||
    AdminContentSubmissionApiException(
      statusCode: 422,
      code: 'START_DATE_REQUIRED',
    ) ||
    AdminContentSubmissionApiException(
      statusCode: 404,
      code: 'NOT_FOUND',
    ) => true,
    _ => false,
  };

  /// Only the first request of an intent can prove that nothing was applied:
  /// an earlier one can still have reached the server.
  void _recordRefusal(
    AdminFieldWriteIntent intent,
    Exception error,
    AdminEditorActivation activation, {
    required bool firstRequest,
  }) {
    final isNew = intent.kind == AdminFieldWriteKind.create;
    final beforeDispatch = _refusedBeforeDispatch(error);
    if (firstRequest &&
        (beforeDispatch || !isNew && _updateNotApplied(error))) {
      _settleRefused(
        intent,
        activation,
        block: switch (editorBlockFor(error)) {
          // The fields of a new submission can be corrected at once.
          _ when isNew => null,
          final AdminEditorRemoteMissing missing => missing,
          _ when error is AdminChangeNotDispatched => const AdminEditorUnread(),
          _ => const AdminEditorRemoteChanged(),
        },
      );
    } else {
      // A refused Create may go on with corrected fields, under its UUID.
      _session.leaveWriteUnknown(retryAllowed: isNew && beforeDispatch);
    }
  }

  void _settleRefused(
    AdminFieldWriteIntent intent,
    AdminEditorActivation activation, {
    required AdminEditorBlock? block,
  }) {
    _session.settleFieldWriteIntent(
      activation: activation,
      attemptId: intent.attemptId,
      kind: intent.kind,
      block: block,
    );
    _capturedPhotos = null;
  }

  /// Uploads and associates one captured photo, keeping each receipt.
  Future<Result<void>> _sendPhoto(
    String digest,
    AdminEditorActivation activation,
  ) async {
    if (!_isCurrent(activation)) return editorUnavailable();
    final photo = _session.state!.assets
        .where((item) => item.digest == digest)
        .firstOrNull;
    if (photo == null) {
      return Result.error(
        Exception('La foto selezionata non è più disponibile.'),
      );
    }
    if (_session.state!.isAssociationMissing(photo)) {
      _session.blockChanges(const AdminEditorRemoteChanged());
      return Result.error(
        Exception(
          'La presenza remota della foto confermata non è verificata. '
          'Ricarica il contributo o rimuovi la copia locale.',
        ),
      );
    }
    var upload = photo.progress?.upload;
    var associated = photo.progress?.association != null;
    var uploadedAgain = false;
    while (!associated) {
      if (upload == null) {
        final uploaded = await _uploadPhoto(photo, activation);
        if (uploaded case Error<SubmissionAsset>(:final error)) {
          return Result.error(error);
        }
        upload = (uploaded as Success<SubmissionAsset>).value;
      }
      if (!_enter(AdminSaveProgress.association, activation)) {
        return editorUnavailable();
      }
      final reply = await settlePhotoChange(
        _repository.associateStagedAsset(
          activation.owner.submissionId!,
          upload,
        ),
        onUnknown: () => _session.leaveAssociationUnknown(photo),
      );
      if (!_isCurrent(activation)) return editorUnavailable();
      switch (reply) {
        case Error<AdminSubmissionAsset>(:final error):
          final code = error is AdminContentSubmissionApiException
              ? error.code
              : null;
          if (code != 'ASSET_UNAVAILABLE' || uploadedAgain) {
            if (const {
              'NOT_FOUND',
              'INVALID_STATUS_TRANSITION',
              'ASSET_LIMIT_REACHED',
              'ASSET_METADATA_CONFLICT',
            }.contains(code)) {
              _session.blockChanges(const AdminEditorRemoteChanged());
            }
            return Result.error(error);
          }
          // The server found the upload gone: only this image starts again.
          uploadedAgain = true;
          upload = null;
          final cleared = _session.clearAssetProgress(
            photo,
            activation: activation,
          );
          if (cleared is Error<void>) return cleared;
        case Success<AdminSubmissionAsset>(:final value):
          associated = true;
          _session.recordPhoto(value);
          final recorded = _session.saveAssetProgress(
            photo,
            AdminSelectedAssetProgress(upload: upload, association: value),
            activation: activation,
          );
          if (recorded is Error<void>) return recorded;
      }
    }
    return _session.remove(photo);
  }

  Future<Result<SubmissionAsset>> _uploadPhoto(
    AdminSelectedAsset photo,
    AdminEditorActivation activation,
  ) async {
    if (!_enter(AdminSaveProgress.upload, activation)) {
      return editorUnavailable();
    }
    final file = _session.resolveAssetFile(photo);
    if (file case Error<File>(:final error)) return Result.error(error);
    final uploaded = await _upload.send((file as Success<File>).value);
    if (!_isCurrent(activation)) return editorUnavailable();
    if (uploaded case Success<SubmissionAsset>(:final value)) {
      final recorded = _session.saveAssetProgress(
        photo,
        AdminSelectedAssetProgress(upload: value),
        activation: activation,
      );
      if (recorded case Error<void>(:final error)) return Result.error(error);
    }
    return uploaded;
  }

  /// Confirms the saved version and its photos. Never overwrites fields.
  Future<Result<void>> _readAgain(AdminEditorActivation activation) async {
    if (!_isCurrent(activation)) return editorUnavailable();
    try {
      final read = await readEditorDetail(
        _repository,
        activation.owner.submissionId!,
      );
      if (!_isCurrent(activation)) return editorUnavailable();
      switch (read) {
        case Error<AdminSubmission>(:final error):
          _session.blockChanges(switch (editorBlockFor(error)) {
            final AdminEditorDetailUnusable unusable => unusable,
            _ => const AdminEditorUnread(afterSave: true),
          });
          return Result.error(error);
        case Success<AdminSubmission>(:final value):
          return _session.confirmSavedDetail(value, activation: activation);
      }
    } on Object {
      // The saved version stays unconfirmed. The error is reported as it is.
      if (_isCurrent(activation) && _session.state!.block == null) {
        _session.blockChanges(const AdminEditorUnread(afterSave: true));
      }
      rethrow;
    }
  }

  /// Whether an Update with an unknown outcome can be looked up.
  bool get canRequestReadBack =>
      _operations.canAdmit && _pending?.kind == AdminFieldWriteKind.update;

  /// Looks for the captured fields without sending the Update again.
  bool requestReadBack({required AdminEditorActivation? activation}) =>
      _isCurrent(activation) &&
      canRequestReadBack &&
      _operations.admit(_operations.load, () => _readBack(activation!));

  Future<Result<void>> _readBack(AdminEditorActivation activation) async {
    final intent = _pending;
    if (!_isCurrent(activation) || intent == null) return editorUnavailable();
    final read = await readEditorDetail(
      _repository,
      activation.owner.submissionId!,
    );
    if (!_isCurrent(activation)) return editorUnavailable();
    if (read case Error<AdminSubmission>(:final error)) {
      _session.blockChanges(editorBlockFor(error));
      return Result.error(error);
    }
    final detail = (read as Success<AdminSubmission>).value;
    _session.observeDetail(detail);
    if (detail.status != AdminSubmissionStatus.pending) {
      _session.blockChanges(const AdminEditorRemoteFinal());
      return Result.error(Exception('Il contributo non è più modificabile.'));
    }
    final startMissing =
        detail.imported && intent.snapshot.eventDates.startInstantUtc == null;
    if (detail.modifiedAtToken == intent.expectedModifiedAt) {
      if (startMissing) {
        _session.blockChanges(const AdminEditorDetailUnusable());
        return Result.error(
          Exception('Esito remoto non confermato. Ricarica il contributo.'),
        );
      }
      // The captured version is still current. Equality at that version
      // does not prove that the earlier request committed.
      _session.leaveWriteUnknown(retryAllowed: true);
      return const Result.success(null);
    }
    if (startMissing ||
        !intent.snapshot.sameRemoteProjection(
          AdminEditorSnapshot.fromSubmission(detail),
        )) {
      // A newer version fences the original exact-version attempt. It
      // gives no permission to overwrite the observation.
      _settleRefused(
        intent,
        activation,
        block: const AdminEditorRemoteChanged(),
      );
      _session.acceptHydration(
        _session.admitHydration()!,
        detail,
        requireReconciliation: true,
      );
      return Result.error(
        Exception('Il contributo remoto è cambiato. Confronta le modifiche.'),
      );
    }
    final confirmed = _session.confirmFieldWrite(
      activation: activation,
      attemptId: intent.attemptId,
      detail: detail,
      photosRead: true,
    );
    if (confirmed is Success<void>) {
      _capturedPhotos = null;
      _progress = _session.state!.assets.isEmpty
          ? AdminSaveProgress.completed
          : AdminSaveProgress.partial;
    }
    return confirmed;
  }
}
