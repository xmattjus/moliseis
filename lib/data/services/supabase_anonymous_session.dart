import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Ensures that Supabase has a session, creating an anonymous one if needed.
///
/// A current session is reused as-is. Otherwise anonymous sign-in is attempted
/// once; an expected Supabase Auth failure is logged and returned.
Future<Result<void>> ensureAnonymousSupabaseSession({
  required GoTrueClient authClient,
  required Logger logger,
}) async {
  if (authClient.currentUser != null) return const Result.success(null);

  try {
    await authClient.signInAnonymously();
    return const Result.success(null);
  } on AuthException catch (error, stackTrace) {
    logger.log(
      const SupabaseAuthAnonymousLoginFailed(),
      error: error,
      stackTrace: stackTrace,
    );
    return Result.error(error);
  }
}

/// Headers that pin a public contribution request to [identity]'s session.
///
/// Shares any SDK refresh of [identity]'s session first. Throws
/// [GuestIdentityUnavailableException] before anything is sent when no
/// session of [identity] remains; other refresh failures propagate as
/// [AuthException].
Future<Map<String, String>> boundAuthorization(
  GoTrueClient authClient,
  String identity,
) async {
  // Another account's session is refused untouched, never refreshed.
  if (authClient.currentSession?.user.id != identity) {
    throw const GuestIdentityUnavailableException();
  }
  try {
    await authClient.getSession();
  } on AuthException {
    if (authClient.currentSession?.user.id == identity) rethrow;
  }
  final session = authClient.currentSession;
  if (session == null || session.user.id != identity) {
    throw const GuestIdentityUnavailableException();
  }
  // The SDK HTTP wrapper only fills an absent Authorization header.
  return {'Authorization': 'Bearer ${session.accessToken}'};
}
