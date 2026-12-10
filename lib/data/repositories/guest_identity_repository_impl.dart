import 'package:moliseis/data/services/supabase_anonymous_session.dart';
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
  Future<Result<String>> obtainIdentity({String? boundIdentity}) async {
    final current = currentIdentity;
    if (boundIdentity != null) {
      // A bound draft is recovered only through the SDK's own session.
      return current == boundIdentity
          ? Result.success(boundIdentity)
          : const Result.error(GuestIdentityUnavailableException());
    }
    if (current != null) return Result.success(current);

    final reservation = Object();
    if (!_admission.reserve(reservation)) {
      return Result.error(Exception('Accesso in corso. Riprova tra poco.'));
    }
    String? identity;
    try {
      final signedIn = await ensureAnonymousSupabaseSession(
        authClient: _authClient,
        logger: _logger,
      );
      if (signedIn case Error<void>(:final error)) return Result.error(error);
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
