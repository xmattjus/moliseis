import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/utils/result.dart';

/// Proof that this Update or photo change never entered the privileged
/// endpoint invocation.
final class AdminChangeNotDispatched implements Exception {
  const AdminChangeNotDispatched(this.cause);

  /// The local cause of refusal, with reporting owned by its source.
  final Exception cause;
}

/// Administration access to content submissions.
///
/// Transport details remain in the data layer; account identity and write
/// predicates are enforced by the authenticated backend.
abstract class AdminContentSubmissionRepository {
  /// Lists submissions for moderation.
  Future<Result<List<AdminSubmission>>> list();

  /// Loads one submission for editing.
  Future<Result<AdminSubmission>> getById(int id);

  /// Creates a submission from the editable [input].
  ///
  /// The same stable UUID-v4 [clientSubmissionId] replays the original write.
  /// Missing identity fails closed; contributor identity is server-derived.
  Future<Result<AdminSubmissionCreateResult>> create(
    AdminSubmissionInput input, {
    String? clientSubmissionId,
  });

  /// Updates the editable fields of submission [id].
  ///
  /// [expectedModifiedAt] must be the exact backend token, including precision.
  /// Missing tokens fail closed; stale writes return a typed API conflict.
  /// [AdminChangeNotDispatched] describes this call only and proves nothing
  /// about earlier attempts using the same persisted write intent.
  Future<Result<AdminSubmission>> update(
    int id,
    AdminSubmissionInput input, {
    String? expectedModifiedAt,
  });

  /// Rejects the pending submission [id].
  ///
  /// Rejection is the only non-promotion moderation transition; acceptance is
  /// reachable only through [promote], so this interface cannot express a
  /// direct pending-to-accepted operation.
  Future<Result<void>> reject(int id);

  /// Publishes the clean, pending submission [id] as the kind of entity named
  /// by [target].
  ///
  /// [assetIds] are the photos that the operator reviewed. The server publishes
  /// nothing and answers `PROMOTION_ASSETS_CHANGED` if it has others, because
  /// a photo change without an answer can still be applied later.
  ///
  /// Returns the durable promotion pointing at the created place or event;
  /// an idempotent same-target retry reports the original promotion exactly
  /// like a first success.
  Future<Result<AdminSubmissionPromotion>> promote(
    int id,
    AdminPromotionTarget target, {
    required List<int> assetIds,
  });

  /// Persists an uploaded [asset] association for submission [submissionId].
  Future<Result<AdminSubmissionAsset>> addAsset(
    int submissionId,
    SubmissionAsset asset,
  );

  /// Replays an upload receipt without creating duplicate associations.
  ///
  /// The name mirrors the Edge Function operation, so it is kept.
  Future<Result<AdminSubmissionAsset>> associateStagedAsset(
    int submissionId,
    SubmissionAsset asset,
  );

  /// Removes the persisted asset association [assetId] from [submissionId].
  Future<Result<void>> deleteAsset(int submissionId, int assetId);
}
