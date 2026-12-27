import 'package:meta/meta.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/submission_asset.dart';

/// A private, verified file selected by one live Admin editor.
@immutable
final class AdminSelectedAsset {
  /// Creates the live record of a selected image.
  AdminSelectedAsset({
    required this.owner,
    required this.digest,
    this.progress,
  }) {
    if (!isValidDigest(digest)) {
      throw ArgumentError('Invalid Admin selected asset.');
    }
  }

  /// The account, session and target that own this selection.
  final AdminEditorOwner owner;

  /// Lowercase SHA-1 used for accidental content deduplication only.
  final String digest;

  /// Confirmed upload and, separately, confirmed database association.
  final AdminSelectedAssetProgress? progress;

  /// Whether a digest has the established SHA-1 representation.
  static bool isValidDigest(String digest) =>
      RegExp(r'^[0-9a-f]{40}$').hasMatch(digest);

  @override
  bool operator ==(Object other) =>
      other is AdminSelectedAsset &&
      owner == other.owner &&
      digest == other.digest &&
      progress == other.progress;

  @override
  int get hashCode => Object.hash(owner, digest, progress);
}

/// Confirmed remote progress for the live selection.
@immutable
final class AdminSelectedAssetProgress {
  /// Requires an HTTPS upload receipt and a positive ID in any [association].
  AdminSelectedAssetProgress({required this.upload, this.association}) {
    final uri = Uri.tryParse(upload.secureUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        upload.width <= 0 ||
        upload.height <= 0 ||
        (association != null && association!.id <= 0)) {
      throw ArgumentError('Invalid upload receipt.');
    }
  }

  /// Confirmed Cloudinary response, independent of database association.
  final SubmissionAsset upload;

  /// Confirmed database row, absent until association is acknowledged. Its URL
  /// and dimensions are those of the server copy, not of [upload].
  final AdminSubmissionAsset? association;

  /// Identifier of the confirmed [association].
  int? get associationId => association?.id;

  @override
  bool operator ==(Object other) =>
      other is AdminSelectedAssetProgress &&
      upload == other.upload &&
      association == other.association;

  @override
  int get hashCode => Object.hash(upload, association);
}
