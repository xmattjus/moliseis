import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'command_test_support.dart';
import 'fake_repositories.dart';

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
