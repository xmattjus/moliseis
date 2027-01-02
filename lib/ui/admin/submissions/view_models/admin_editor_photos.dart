import 'dart:async';
import 'dart:io' show File;

import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

/// The one upload that can run, for Save or for a photo added directly.
final class AdminEditorUpload {
  /// Sends files through [repository].
  AdminEditorUpload(ContentSubmissionRepository repository)
    : _repository = repository;

  final ContentSubmissionRepository _repository;
  ImageUploadTask? _last;

  /// Uploads [file] with the current Admin session, never as a guest.
  Future<Result<SubmissionAsset>> send(File file) =>
      (_last = _repository.uploadImageTask(file, identity: null)).result;

  /// Asks the last upload to stop. It may still finish, or be finished.
  void cancel() => _last?.cancel();
}

/// Picking, adding and removing photos, and how many still fit.
class AdminEditorPhotos {
  /// Works on the photos of [session] for the presentation that [isCurrent].
  AdminEditorPhotos({
    required AdminEditorSession session,
    required AdminEditorOperations operations,
    required AdminContentSubmissionRepository repository,
    required AdminEditorUpload upload,
    required ImagePicker imagePicker,
    required bool Function(AdminEditorActivation?) isCurrent,
    required VoidCallback notify,
  }) : _session = session,
       _operations = operations,
       _repository = repository,
       _upload = upload,
       _imagePicker = imagePicker,
       _isCurrent = isCurrent,
       _notify = notify;

  final AdminEditorSession _session;
  final AdminEditorOperations _operations;
  final AdminContentSubmissionRepository _repository;
  final AdminEditorUpload _upload;
  final ImagePicker _imagePicker;
  final bool Function(AdminEditorActivation?) _isCurrent;
  final VoidCallback _notify;
  ({Object? source, Completer<void> retired})? _nativePicker;

  /// Persisted photos of the last detail and of confirmed changes.
  List<AdminSubmissionAsset> get remote =>
      _session.state?.detail?.assets ?? const [];

  /// Live selected files awaiting remote acknowledgement.
  List<AdminSelectedAsset> get selected => _session.state?.assets ?? const [];

  /// Remote associations and unfinished files.
  ///
  /// Each confirmed receipt occupies one capacity slot.
  int get count {
    final associated = remote.map((asset) => asset.id).toSet();
    var unconfirmed = 0;
    for (final asset in selected) {
      final id = asset.progress?.associationId;
      id == null ? unconfirmed++ : associated.add(id);
    }
    return associated.length + unconfirmed;
  }

  /// Whether another photo fits, or null while the remote count is unverified.
  bool? get hasCapacity =>
      (_session.state?.changesBlocked ?? true) ||
          _session.capacityContext == null
      ? null
      : count < kMaximumSubmissionAssetCount;

  /// Whether this editor is awaiting its original native callback.
  bool get pickerWaiting => _nativePicker != null;

  /// Ends the pending native result reservation of a departing presentation.
  void retirePickerOf(Object source) {
    if (identical(_nativePicker?.source, source)) abandonPicker();
  }

  /// Settles only the local reservation. Native work may still finish.
  void abandonPicker() {
    final request = _nativePicker;
    _nativePicker = null;
    request?.retired.complete();
  }

  /// Whether the server no longer lists a photo that was already associated.
  bool isAssociationMissing(AdminSelectedAsset asset) =>
      _session.state?.isAssociationMissing(asset) ?? false;

  /// Resolves the picker file for an owner-checked preview.
  Future<Result<File>> selectedFile(AdminSelectedAsset asset) =>
      Future.value(_session.resolveAssetFile(asset));

  /// Removes only a captured selected image while no mutation owns it.
  bool requestRemoveSelected(
    AdminSelectedAsset asset, {
    required AdminEditorActivation? activation,
  }) =>
      _isCurrent(activation) &&
      _operations.admit<void>(
        _operations.deleteAsset,
        () async => _isCurrent(activation)
            ? _session.remove(asset)
            : editorUnavailable<void>(),
      );

  Exception? _refusal({required bool add}) {
    final state = _session.state;
    if (state == null || state.changesBlocked) {
      return Exception(
        'Verifica il salvataggio remoto prima di modificare le foto.',
      );
    }
    final isNew = state.owner.submissionId == null;
    if (isNew && !add) return Exception('Contributo non disponibile.');
    if (!isNew && state.detail == null) {
      return Exception(
        add
            ? 'Carica il contributo prima di aggiungere foto.'
            : 'Carica il contributo prima di rimuovere foto.',
      );
    }
    if (!isNew && state.detail!.status != AdminSubmissionStatus.pending) {
      return Exception(
        'Puoi modificare le foto solo dei contributi in attesa.',
      );
    }
    if (!add) return null;
    return switch (hasCapacity) {
      null => Exception(
        'Ricarica il contributo per verificare il numero di foto.',
      ),
      false => Exception('Hai raggiunto il limite di foto.'),
      true => null,
    };
  }

  /// The photos must be read again after a change without an answer.
  void _blockUntilRead(AdminEditorActivation activation) {
    if (_isCurrent(activation)) {
      _session.blockChanges(const AdminEditorPhotosUnknown());
    }
  }

  /// Reserves removal of the exact captured persisted association.
  bool requestDelete(int id, {required AdminEditorActivation? activation}) {
    if (!_isCurrent(activation)) return false;
    final refusal =
        _refusal(add: false) ??
        (!remote.any((asset) => asset.id == id)
            ? Exception('La foto non appartiene al contributo.')
            : null);
    return _operations.admit<void>(_operations.deleteAsset, () async {
      if (refusal != null) return Result.error(refusal);
      final result = await settlePhotoChange(
        _repository.deleteAsset(activation!.owner.submissionId!, id),
        onUnknown: () => _blockUntilRead(activation),
      );
      if (!_isCurrent(activation)) return editorUnavailable();
      if (result is Success<void>) _session.recordPhotoRemoval(id);
      return result;
    });
  }

  /// Reserves picker, upload and persisted association as one attempt.
  bool requestAdd({
    required AdminEditorActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) {
    bool current() => ownerValid?.call() != false && _isCurrent(activation);
    if (!current()) return false;
    final refusal = _refusal(add: true);
    return _operations.admit<void>(_operations.addAsset, () async {
      if (refusal != null) return Result.error(refusal);
      try {
        return await _add(activation!, source, current);
      } on PlatformException catch (error) {
        return current() ? Result.error(error) : editorUnavailable();
      }
    });
  }

  Future<Result<void>> _add(
    AdminEditorActivation activation,
    Object? source,
    bool Function() current,
  ) async {
    final capacity = _session.capacityContext;
    if (!current() || capacity == null) return editorUnavailable();
    final id = activation.owner.submissionId;
    final picked = await _pick(source, current, several: id == null);
    if (picked == null) return editorUnavailable();
    _notify();
    if (!current()) return editorUnavailable();
    if (picked.isEmpty) return const Result.success(null);
    if (_session.capacityContext != capacity) return editorUnavailable();
    final inspected = await intakeSubmissionImages(
      candidates: picked,
      existingDigests: selected.map((asset) => asset.digest),
      availableCapacity: kMaximumSubmissionAssetCount - count,
      isCurrent: current,
    );
    if (!current() ||
        inspected == null ||
        _session.capacityContext != capacity) {
      return editorUnavailable();
    }
    if (inspected case Error<SubmissionImageIntakeResult>(:final error)) {
      return Result.error(error);
    }
    final selection = (inspected as Success<SubmissionImageIntakeResult>).value;
    if (id == null) {
      for (final candidate in selection.accepted) {
        final admitted = _session.acquire(
          File(candidate.file.path),
          digest: candidate.digest,
          activation: activation,
          capacity: capacity,
        );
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
    final uploaded = await _upload.send(file);
    if (!current()) return editorUnavailable();
    return await uploaded.asyncFlatMap((upload) async {
      final persisted = await settlePhotoChange(
        _repository.addAsset(id, upload),
        onUnknown: () => _blockUntilRead(activation),
      );
      // The submission has the photo, also if the page that asked is gone.
      if (!_isCurrent(activation)) return editorUnavailable<void>();
      return persisted.map(_session.recordPhoto);
    });
  }

  /// Waits for the native picker, or returns null if it was abandoned.
  Future<List<XFile>?> _pick(
    Object? source,
    bool Function() current, {
    required bool several,
  }) async {
    final abandoned = Completer<void>();
    _nativePicker = (source: source, retired: abandoned);
    bool owned() => current() && identical(_nativePicker?.retired, abandoned);
    _notify();
    try {
      if (!owned()) return null;
      final picked = await Future.any<List<XFile>?>([
        if (several)
          _imagePicker.pickMultiImage(limit: kMaximumSubmissionAssetCount)
        else
          _imagePicker
              .pickImage(source: ImageSource.gallery)
              .then((image) => <XFile>[?image]),
        abandoned.future.then((_) => null),
      ]);
      return owned() ? picked : null;
    } finally {
      if (identical(_nativePicker?.retired, abandoned)) _nativePicker = null;
    }
  }
}
