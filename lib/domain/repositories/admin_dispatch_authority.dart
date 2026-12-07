import 'package:moliseis/utils/result.dart';

/// Live Admin authority consulted at the privileged dispatch boundary.
///
/// The authority value is opaque. Implementations correlate credentials with
/// the interval's authentication session. Correlation never grants authority.
///
/// These checks precede privileged invocation. The repository owns the
/// distinction between a refusal here and an outcome after invocation entry.
abstract interface class AdminDispatchAuthority {
  /// The current continuous Admin interval, or null when none is established.
  Object? get currentDispatchAuthority;

  /// Obtains usable credentials, sharing any SDK refresh already in flight.
  ///
  /// Reports expected preparation failures and returns their safe result.
  Future<Result<void>> prepareDispatchCredential();

  /// Synchronously returns the request-scoped credential of [authority], or
  /// null when it is no longer current or live evidence contradicts it.
  ///
  /// Contradicting live evidence revokes [authority] before returning.
  String? admitDispatch(Object authority);

  /// Reports an explicit server denial of Admin authorization for a request
  /// admitted with [authority] and [accessToken]. Obsolete evidence is ignored.
  void reportAdminDenied(Object authority, String accessToken);
}
