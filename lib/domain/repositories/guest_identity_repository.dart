import 'package:moliseis/utils/result.dart';

/// The authenticated identity a public contribution attempt runs under.
abstract interface class GuestIdentityRepository {
  /// Account of the current session, or null when no session exists.
  String? get currentIdentity;

  /// Emits whenever the current session's account may have changed.
  Stream<void> get identityChanges;

  /// Resolves the identity a public attempt may use.
  ///
  /// [expectedIdentity] is the draft's binding or, for an unbound draft, the
  /// account current when the attempt was admitted. It never adopts another
  /// account: with an expected identity it succeeds only while that
  /// account's session is current, and otherwise fails with
  /// [GuestIdentityUnavailableException]. With none, it creates an anonymous
  /// identity, and fails with [GuestIdentityUnavailableException] if a
  /// session appeared since admission, or with [AuthAdmissionBusyException]
  /// while another session-changing operation is admitted. Sign-in failures
  /// and refusals are expected, retryable failures.
  Future<Result<String>> obtainIdentity({required String? expectedIdentity});
}

/// Another session-changing operation holds the shared Auth admission; a
/// later retry may succeed.
final class AuthAdmissionBusyException implements Exception {
  const AuthAdmissionBusyException();

  @override
  String toString() => 'AuthAdmissionBusyException';
}

/// The identity an attempt expects is not current on this device: another
/// account is current, or no session for it remains.
final class GuestIdentityUnavailableException implements Exception {
  const GuestIdentityUnavailableException();

  @override
  String toString() => 'GuestIdentityUnavailableException';
}
