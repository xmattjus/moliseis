import 'dart:io' show File;

import 'package:moliseis/domain/models/content_submission.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/utils/result.dart';

abstract interface class ContentSubmissionRepository {
  /// Submits under [identity]'s session; a different or missing session
  /// fails before sending.
  Future<Result<void>> submit({
    required String clientSubmissionId,
    required ContentSubmission contentSubmission,
    required List<SubmissionAsset> submissionAssets,
    required String identity,
  });

  /// Uploads [image]. With [identity], upload preparation carries that
  /// account's session or fails before sending; with null, the current
  /// session is used. Callers choose explicitly.
  ImageUploadTask uploadImageTask(File image, {required String? identity});

  /// Releases resources owned by this repository.
  void dispose();
}
