import 'package:moliseis/domain/repositories/admin_dispatch_authority.dart';
import 'package:moliseis/utils/result.dart';

/// Controllable privileged-dispatch authority for repository tests.
final class FakeAdminDispatchAuthority implements AdminDispatchAuthority {
  /// Current interval; null models no established authority.
  Object? authority = Object();

  /// Credential returned for the current interval.
  String? token = 'test-staff-access-token';

  /// Held or failing credential preparation.
  Future<void> Function()? onPrepare;

  /// Denials reported by the repository, in order.
  final denials = <({Object authority, String token})>[];
  int prepareCalls = 0;
  int admitCalls = 0;

  @override
  Object? get currentDispatchAuthority => authority;

  @override
  Future<Result<void>> prepareDispatchCredential() async {
    prepareCalls++;
    try {
      await onPrepare?.call();
      return const Result.success(null);
    } on Exception catch (error) {
      return Result.error(error);
    }
  }

  @override
  String? admitDispatch(Object authority) {
    admitCalls++;
    return identical(this.authority, authority) ? token : null;
  }

  @override
  void reportAdminDenied(Object authority, String accessToken) =>
      denials.add((authority: authority, token: accessToken));
}
