import 'dart:io' show FileSystemException;

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter/services.dart' show PlatformException;
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';

/// A selected image paired with the existing content-addressed SHA-1 digest.
typedef SubmissionImageCandidate = ({XFile file, String digest});

/// Ordered result of applying the shared submission image intake rules.
final class SubmissionImageIntakeResult {
  SubmissionImageIntakeResult._({
    required List<SubmissionImageCandidate> accepted,
    required List<String> oversizedNames,
    required this.rejectedForCapacityCount,
    required this.fileError,
  }) : accepted = List.unmodifiable(accepted),
       oversizedNames = List.unmodifiable(oversizedNames);

  /// New unique files accepted in picker order.
  final List<SubmissionImageCandidate> accepted;

  /// Names retained for diagnostics; callers must not show them to users.
  final List<String> oversizedNames;

  /// Number of eligible, unique files beyond available capacity.
  final int rejectedForCapacityCount;

  /// First unreadable candidate in a batch that still yielded useful results.
  final Exception? fileError;
}

/// Applies the common size, SHA-1 deduplication and ordered capacity rules.
///
/// Returns `null` when [isCurrent] reports that the operation lost its owner
/// while awaiting file metadata or content. Expected file access failures are
/// returned as `Result.error`, so each editor can preserve its command
/// boundary. Candidate order is preserved and duplicates never consume a
/// capacity slot.
Future<Result<SubmissionImageIntakeResult>?> intakeSubmissionImages({
  required Iterable<XFile> candidates,
  required Iterable<String> existingDigests,
  required int availableCapacity,
  bool Function()? isCurrent,
  void Function(Exception error, StackTrace stackTrace)? onFailure,
}) async {
  if (availableCapacity < 0) {
    return Result.error(Exception('Image intake capacity cannot be negative.'));
  }

  bool current() => isCurrent?.call() ?? true;

  final seenDigests = existingDigests.toSet();
  final accepted = <SubmissionImageCandidate>[];
  final oversizedNames = <String>[];
  var rejectedForCapacityCount = 0;

  Exception? fileError;
  for (final file in candidates) {
    if (!current()) return null;
    try {
      final length = await file.length();
      if (!current()) return null;
      if (length > kCloudinaryMaxUploadBytes) {
        oversizedNames.add(file.name);
        continue;
      }

      final digest = (await sha1.bind(file.openRead()).first).toString();
      if (!current()) return null;
      if (!seenDigests.add(digest)) continue;

      if (accepted.length == availableCapacity) {
        rejectedForCapacityCount++;
      } else {
        accepted.add((file: file, digest: digest));
      }
    } on FileSystemException catch (error, stackTrace) {
      if (!current()) return null;
      onFailure?.call(error, stackTrace);
      fileError ??= error;
    } on PlatformException catch (error, stackTrace) {
      if (!current()) return null;
      onFailure?.call(error, stackTrace);
      fileError ??= error;
    }
  }

  if (!current()) return null;
  if (fileError != null && accepted.isEmpty) return Result.error(fileError);
  return Result.success(
    SubmissionImageIntakeResult._(
      accepted: accepted,
      oversizedNames: oversizedNames,
      rejectedForCapacityCount: rejectedForCapacityCount,
      fileError: fileError,
    ),
  );
}
