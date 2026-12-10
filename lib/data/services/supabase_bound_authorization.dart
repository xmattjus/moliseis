import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
