import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';

AdminEditorOwner _owner({int? submissionId}) => AdminEditorOwner(
  accountId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  sessionId: '11111111-1111-4111-8111-111111111111',
  submissionId: submissionId,
);

void main() {
  test(
    'a new editor cannot adopt state or identity from a previous editor',
    () async {
      final previous = AdminEditorSession()..activate(_owner(submissionId: 7));
      final oldActivation = previous.captureActivation()!;
      previous
        ..setSnapshot(
          AdminEditorSnapshot(name: 'private work'),
          activation: oldActivation,
        )
        ..revoke();

      final next = AdminEditorSession()..activate(_owner());
      expect(next.state!.owner.submissionId, isNull);
      expect(next.state!.current, AdminEditorSnapshot());
      expect(next.state!.assets, isEmpty);
      expect(next.isActivationCurrent(oldActivation), isFalse);
    },
  );
}
