import 'package:meta/meta.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';

/// One remote version next to the exact local fields it was read against.
///
/// It can be chosen only while it belongs to the current block.
final class AdminRemoteComparison {
  /// Pairs unsaved [local] fields with the observed [remote] version.
  const AdminRemoteComparison({required this.local, required this.remote});

  /// Exact local fields, including invalid or incomplete input.
  final AdminEditorSnapshot local;

  /// Observed fields, status and version, without a merge.
  final AdminRemoteBaseline remote;
}

/// Why the editor cannot change the remote submission.
@immutable
sealed class AdminEditorBlock {
  const AdminEditorBlock([this.comparison]);

  /// The choice that can end the block, while it is current.
  final AdminRemoteComparison? comparison;
}

/// The remote submission is being read, or could not be read.
final class AdminEditorUnread extends AdminEditorBlock {
  const AdminEditorUnread({this.afterSave = false});

  /// Whether the missing read had to confirm fields that are already saved.
  final bool afterSave;
}

/// A photo change may have been applied, or may still be. A new read shows
/// the photos to review.
final class AdminEditorPhotosUnknown extends AdminEditorBlock {
  const AdminEditorPhotosUnknown();
}

/// The remote submission is not the accepted version any more.
final class AdminEditorRemoteChanged extends AdminEditorBlock {
  const AdminEditorRemoteChanged([super.comparison]);
}

/// The remote submission is published or rejected.
final class AdminEditorRemoteFinal extends AdminEditorBlock {
  const AdminEditorRemoteFinal([super.comparison]);
}

/// The remote submission does not exist.
final class AdminEditorRemoteMissing extends AdminEditorBlock {
  const AdminEditorRemoteMissing();
}

/// The server refused this administrator.
final class AdminEditorAccessDenied extends AdminEditorBlock {
  const AdminEditorAccessDenied();
}

/// The server answered with a detail that cannot be used.
final class AdminEditorDetailUnusable extends AdminEditorBlock {
  const AdminEditorDetailUnusable();
}

/// A field write may have been applied. The session still holds its intent.
final class AdminEditorUnknownOutcome extends AdminEditorBlock {
  const AdminEditorUnknownOutcome({
    this.retryAllowed = false,
    AdminRemoteComparison? comparison,
  }) : super(comparison);

  /// For an Update, whether a read proved that its version is still current.
  /// For a Create, whether corrected fields may replace the refused ones.
  final bool retryAllowed;
}
