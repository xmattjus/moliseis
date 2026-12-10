import 'package:flutter/foundation.dart';

/// The application's single reservation for every operation that can install,
/// replace or end the shared Supabase session. Today these are Admin login
/// with its rejected-login cleanup, Admin logout and guest sign-in.
///
/// A reservation is taken synchronously and released only by its holder,
/// after that holder's safe settlement. Authentication events never release
/// it. Reads and token refreshes do not need it.
final class SupabaseAuthAdmission extends ChangeNotifier {
  Object? _holder;

  /// Whether no session-changing operation currently holds the reservation.
  bool get isAvailable => _holder == null;

  /// Reserves for [holder]; false, without queuing, when already reserved.
  bool reserve(Object holder) {
    if (_holder != null) return false;
    _holder = holder;
    notifyListeners();
    return true;
  }

  /// Releases the reservation only when [holder] owns it.
  void release(Object holder) {
    if (!identical(_holder, holder)) return;
    _holder = null;
    notifyListeners();
  }
}
