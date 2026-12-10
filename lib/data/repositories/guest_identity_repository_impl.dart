import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class GuestIdentityRepositoryImpl implements GuestIdentityRepository {
  GuestIdentityRepositoryImpl({
    required GoTrueClient authClient,
    required SupabaseAuthAdmission admission,
    required Logger logger,
  }) : _authClient = authClient,
       _admission = admission,
       _logger = logger;

  final GoTrueClient _authClient;
  final SupabaseAuthAdmission _admission;
  final Logger _logger;

  @override
  String? get currentIdentity => _authClient.currentSession?.user.id;

  @override
  Stream<void> get identityChanges => _authClient.onAuthStateChange;

  @override
  Future<Result<String>> obtainIdentity({
    required String? expectedIdentity,
  }) async {
    // Only the SDK's own session is accepted; another account is never adopted.
    if (expectedIdentity != null) {
      return currentIdentity == expectedIdentity
          ? Result.success(expectedIdentity)
          : const Result.error(GuestIdentityUnavailableException());
    }
    if (currentIdentity != null) {
      return const Result.error(GuestIdentityUnavailableException());
    }

    final reservation = Object();
    if (!_admission.reserve(reservation)) {
      return const Result.error(AuthAdmissionBusyException());
    }
    String? identity;
    try {
      // Reservation listeners run synchronously and may install a session.
      if (currentIdentity != null) {
        return const Result.error(GuestIdentityUnavailableException());
      }
      try {
        await _authClient.signInAnonymously();
      } on AuthException catch (error, stackTrace) {
        _logger.log(
          const SupabaseAuthAnonymousLoginFailed(),
          error: error,
          stackTrace: stackTrace,
        );
        return Result.error(error);
      }
      identity = currentIdentity;
    } finally {
      // Released only once this sign-in has settled.
      _admission.release(reservation);
    }
    return identity == null
        ? Result.error(Exception('Sessione non disponibile.'))
        : Result.success(identity);
  }
}
