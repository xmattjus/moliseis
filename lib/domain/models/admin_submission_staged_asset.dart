import 'package:meta/meta.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/submission_asset.dart';

/// A private, verified file selected by one live Admin editor.
@immutable
final class AdminSubmissionStagedAsset {
  /// Creates a descriptor for a selected image.
  AdminSubmissionStagedAsset({
    required this.owner,
    required this.digest,
    this.progress,
  }) {
    if (!isValidDigest(digest)) {
      throw ArgumentError('Invalid Admin staged descriptor.');
    }
  }

  /// The account, session and target that own this selection.
  final AdminDraftOwner owner;

  /// Lowercase SHA-1 used for accidental content deduplication only.
  final String digest;

  /// Confirmed upload and, separately, confirmed database association.
  final AdminStagedAssetProgress? progress;

  /// Whether a digest has the established SHA-1 representation.
  static bool isValidDigest(String digest) =>
      RegExp(r'^[0-9a-f]{40}$').hasMatch(digest);

  @override
  bool operator ==(Object other) =>
      other is AdminSubmissionStagedAsset &&
      owner == other.owner &&
      digest == other.digest &&
      progress == other.progress;

  @override
  int get hashCode => Object.hash(owner, digest, progress);
}

/// Confirmed remote progress for the live selection.
@immutable
final class AdminStagedAssetProgress {
  /// Requires an HTTPS upload receipt and a positive optional association ID.
  AdminStagedAssetProgress({required this.upload, this.associationId}) {
    final uri = Uri.tryParse(upload.secureUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        upload.width <= 0 ||
        upload.height <= 0 ||
        (associationId != null && associationId! <= 0)) {
      throw ArgumentError('Invalid staged upload receipt.');
    }
  }

  /// Confirmed Cloudinary response, independent of database association.
  final SubmissionAsset upload;

  /// Confirmed database row, absent until association is acknowledged.
  final int? associationId;

  @override
  bool operator ==(Object other) =>
      other is AdminStagedAssetProgress &&
      upload == other.upload &&
      associationId == other.associationId;

  @override
  int get hashCode => Object.hash(upload, associationId);
}
