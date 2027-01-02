import 'dart:io';

import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_photos.dart';
import 'package:moliseis/utils/result.dart';

/// The real photos of the editor, with a controlled preview file.
class PreviewingPhotos implements AdminEditorPhotos {
  PreviewingPhotos(this._photos, this._resolve);

  final AdminEditorPhotos _photos;
  final Future<Result<File>> Function(AdminSelectedAsset) _resolve;

  @override
  Future<Result<File>> selectedFile(AdminSelectedAsset asset) =>
      _resolve(asset);

  @override
  List<AdminSubmissionAsset> get remote => _photos.remote;
  @override
  List<AdminSelectedAsset> get selected => _photos.selected;
  @override
  int get count => _photos.count;
  @override
  bool? get hasCapacity => _photos.hasCapacity;
  @override
  bool get pickerWaiting => _photos.pickerWaiting;
  @override
  void retirePickerOf(Object source) => _photos.retirePickerOf(source);
  @override
  void abandonPicker() => _photos.abandonPicker();
  @override
  bool isAssociationMissing(AdminSelectedAsset asset) =>
      _photos.isAssociationMissing(asset);
  @override
  bool requestRemoveSelected(
    AdminSelectedAsset asset, {
    required AdminEditorActivation? activation,
  }) => _photos.requestRemoveSelected(asset, activation: activation);
  @override
  bool requestDelete(int id, {required AdminEditorActivation? activation}) =>
      _photos.requestDelete(id, activation: activation);
  @override
  bool requestAdd({
    required AdminEditorActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) => _photos.requestAdd(
    activation: activation,
    source: source,
    ownerValid: ownerValid,
  );
}
