import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'command_test_support.dart';
import 'fake_repositories.dart';
import 'submission_image_fixtures.dart';

/// A Save of a new submission whose photos the server replaces with copies.
final class AdminServerCopyHarness {
  AdminServerCopyHarness({
    required this.editor,
    required this.remote,
    required this.content,
    required this.pick,
    required this.accountId,
    required this.modifiedAtToken,
  });

  final AdminSubmissionEditorViewModel editor;
  final FakeAdminContentSubmissionRepository remote;
  final FakeContentSubmissionRepository content;
  final Future<void> Function(XFile photo) pick;
  final String accountId;
  final String modifiedAtToken;

  static const _name = 'Create A';

  /// Opens a new submission, ready to be saved with these [photos].
  Future<void> openCreateWithPhotos(List<XFile> photos) async {
    editor.activate(accountId: accountId);
    final activation = editor.activation;
    editor
      ..fields.setName(_name, activation: activation)
      ..fields.setCity('Campobasso', activation: activation)
      ..fields.setCategory(ContentCategory.history, activation: activation);
    for (final photo in photos) {
      await pick(photo);
    }
    remote.createResult = _submissionWith(const []);
  }

  /// What the server answers when the submission is read again.
  void readBack(List<AdminSubmissionAsset> assets) =>
      remote.getByIdResults[1] = _submissionWith(assets);

  void queueUploads(List<SubmissionAsset> uploads) =>
      content.uploadImageTaskResults.addAll([
        for (final upload in uploads)
          FakeImageUploadTask.completed(Result.success(upload)),
      ]);

  Future<void> save() => settleEditorRequest(
    admitted: editor.save.request(activation: editor.activation),
  );

  /// Goes on with the work that the last Save captured.
  Future<void> resume() => settleEditorRequest(
    admitted: editor.save.request(
      activation: editor.activation,
      resumeCaptured: true,
    ),
  );

  Future<void> reload() => settleEditorRequest(
    admitted: editor.requestLoad(activation: editor.activation),
  );

  /// Opens the saved submission, which has one photo.
  Future<void> openSaved() async {
    editor.activate(accountId: accountId, submissionId: 1);
    readBack([submissionCopy(1)]);
    await reload();
  }

  /// Saves a new submission with [photo], whose association ends with [reply].
  Future<void> saveWithAssociation(
    XFile photo,
    Result<AdminSubmissionAsset> reply,
  ) async {
    await openCreateWithPhotos([photo]);
    queueUploads([submissionUpload(1)]);
    remote.addAssetResults.add(reply);
    await save();
  }

  /// Saves the fields and uploads [photo], which is not associated yet.
  Future<void> savePartly(XFile photo) => saveWithAssociation(
    photo,
    refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
  );

  /// Saves the fields and [photo], and ends the final read with [error].
  Future<void> crashFinalRead(Object error, XFile photo) async {
    remote.onGetById = (_) =>
        Future.error(error, StackTrace.fromString('originalFinalRead:7:3'));
    await saveWithAssociation(photo, Result.success(submissionCopy(1)));
  }

  /// The submission with the fields that somebody else saved.
  AdminSubmission remoteB(
    String modifiedAtToken, [
    List<AdminSubmissionAsset> assets = const [],
  ]) => sampleAdminSubmission(
    name: 'Remote B',
    description: null,
    modifiedAtToken: modifiedAtToken,
    assets: assets,
  );

  /// Takes one side of the comparison shown.
  Future<void> choose({required bool acceptRemote}) => settleEditorRequest(
    admitted: editor.requestReconcile(
      editor.block!.comparison!,
      acceptRemote: acceptRemote,
      activation: editor.activation,
    ),
  );

  /// Removes the only selected photo from the editor.
  Future<void> removeSelected() => settleEditorRequest(
    admitted: editor.photos.requestRemoveSelected(
      editor.photos.selected.single,
      activation: editor.activation,
    ),
  );

  /// Sends a photo change to the saved submission: adds [photo], or deletes
  /// the photo of [openSaved].
  Future<void> changePhotos({XFile? photo}) async {
    if (photo != null) {
      queueUploads([submissionUpload(2)]);
      return await pick(photo);
    }
    await settleEditorRequest(
      admitted: editor.photos.requestDelete(1, activation: editor.activation),
    );
  }

  /// Asks for Reject, which the server refuses, and then for Publish. Says
  /// which of them reached the server.
  Future<({bool publish, bool reject})> moderate() async {
    remote.rejectResult = Result.error(Exception('Controlled refusal'));
    await settleEditorRequest(
      admitted: editor.moderation.requestReject(activation: editor.activation),
    );
    await settleEditorRequest(
      admitted: editor.moderation.requestPromote(
        AdminPromotionTarget.place,
        activation: editor.activation,
      ),
    );
    return (
      publish: remote.promoteCalls.isNotEmpty,
      reject: remote.rejectIds.isNotEmpty,
    );
  }

  Result<AdminSubmission> _submissionWith(List<AdminSubmissionAsset> assets) =>
      Result.success(
        sampleAdminSubmission(
          name: _name,
          description: null,
          modifiedAtToken: modifiedAtToken,
          assets: assets,
        ),
      );
}
