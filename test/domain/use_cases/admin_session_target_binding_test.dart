import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';

AdminDraftOwner _owner({int? submissionId}) => AdminDraftOwner(
  accountId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  sessionId: '11111111-1111-4111-8111-111111111111',
  submissionId: submissionId,
);

void main() {
  test(
    'a new editor cannot adopt state or identity from a previous editor',
    () async {
      final previous = AdminDraftSession()..activate(_owner(submissionId: 7));
      final oldActivation = previous.captureActivation()!;
      previous
        ..setSnapshot(
          AdminDraftSnapshot(name: 'private work'),
          activation: oldActivation,
        )
        ..revoke();

      final next = AdminDraftSession()..activate(_owner());
      expect(next.state!.owner.submissionId, isNull);
      expect(next.state!.current, AdminDraftSnapshot());
      expect(next.state!.assets, isEmpty);
      expect(next.isActivationCurrent(oldActivation), isFalse);
    },
  );
}
