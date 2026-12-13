import 'package:moliseis/domain/use_cases/admin_draft_session.dart';

/// Live Admin session with stable test identities.
final class AdminDraftSessionHarness {
  final session = AdminDraftSession();

  static const accountA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  static const accountB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
}
