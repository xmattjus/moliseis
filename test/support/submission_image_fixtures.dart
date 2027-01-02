import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/utils/result.dart';

/// The receipt of an upload.
SubmissionAsset submissionUpload(int index) => SubmissionAsset(
  secureUrl: 'https://example.test/upload-$index.jpg',
  width: 10,
  height: 10,
);

/// A server copy, with another URL and other dimensions than any receipt.
AdminSubmissionAsset submissionCopy(int id) => AdminSubmissionAsset(
  id: id,
  url: 'https://example.test/copy-$id.webp',
  width: 8,
  height: 6,
);

/// An answer of the Admin endpoint other than success.
AdminContentSubmissionApiException adminRefusal(
  int statusCode, [
  String? code,
]) => AdminContentSubmissionApiException(
  statusCode: statusCode,
  code: code,
  message: 'Controlled endpoint response',
);

/// An association that the server refused.
Result<AdminSubmissionAsset> refusedAssociation(int statusCode, String code) =>
    Result.error(adminRefusal(statusCode, code));
