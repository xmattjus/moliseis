import 'package:moliseis/utils/result.dart';

/// The authenticated identity a public contribution attempt runs under.
abstract interface class GuestIdentityRepository {
  /// Account of the current session, or null when no session exists.
  String? get currentIdentity;

  /// Resolves the identity a public attempt may use.
  ///
  /// With [boundIdentity], it never signs in: it succeeds only while that
  /// account's session is current, and otherwise fails with
  /// [GuestIdentityUnavailableException]. Without it, it reuses any current
  /// session, including a permanent one, or creates an anonymous identity.
  /// Sign-in failures and refusals are expected, retryable failures.
  Future<Result<String>> obtainIdentity({String? boundIdentity});
}

/// The identity a draft is bound to is no longer available on this device:
/// another account is current, or no session for it remains.
final class GuestIdentityUnavailableException implements Exception {
  const GuestIdentityUnavailableException();

  @override
  String toString() => 'GuestIdentityUnavailableException';
}
