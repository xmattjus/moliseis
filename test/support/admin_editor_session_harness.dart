import 'package:moliseis/domain/use_cases/admin_editor_session.dart';

/// Live Admin session with stable test identities.
final class AdminEditorSessionHarness {
  final session = AdminEditorSession();

  static const accountA = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  static const accountB = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
}
