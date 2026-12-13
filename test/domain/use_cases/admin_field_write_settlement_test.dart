import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/utils/result.dart';

AdminDraftOwner _owner({int? submissionId = 7}) => AdminDraftOwner(
  accountId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  sessionId: '11111111-1111-4111-8111-111111111111',
  submissionId: submissionId,
);

void main() {
  test(
    'settlement requires the exact attempt and clears only its intent',
    () async {
      final session = AdminDraftSession()..activate(_owner());
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.update,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminDraftSnapshot(name: 'submitted A'),
        expectedModifiedAt: 'version-A',
      );
      await session.beginFieldWrite(intent, activation: activation);
      session.setSnapshot(
        AdminDraftSnapshot(name: 'newer B'),
        activation: activation,
      );

      expect(
        await session.settleFieldWriteIntent(
          activation: activation,
          attemptId: '33333333-3333-4333-8333-333333333333',
          kind: AdminFieldWriteKind.update,
        ),
        isA<Error<void>>(),
      );
      expect(session.state!.fieldWriteIntent, intent);
      expect(session.state!.current.name, 'newer B');

      expect(
        await session.settleFieldWriteIntent(
          activation: activation,
          attemptId: intent.attemptId,
          kind: intent.kind,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.fieldWriteIntent, isNull);
      expect(session.state!.current.name, 'newer B');
    },
  );

  test(
    'same ambiguous Create retains UUID for replay inside the editor',
    () async {
      final session = AdminDraftSession()..activate(_owner(submissionId: null));
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminDraftSnapshot(name: 'captured'),
      );
      expect(
        await session.beginFieldWrite(intent, activation: activation),
        isA<Success<void>>(),
      );
      expect(
        await session.beginFieldWrite(intent, activation: activation),
        isA<Success<void>>(),
      );
      expect(session.state!.fieldWriteIntent!.attemptId, intent.attemptId);
      expect(session.state!.owner.submissionId, isNull);
    },
  );

  test(
    'Update acknowledgement advances the observed baseline, not newer fields',
    () async {
      final session = AdminDraftSession()..activate(_owner());
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.update,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminDraftSnapshot(name: 'sent'),
        expectedModifiedAt: 'version-A',
      );
      await session.beginFieldWrite(intent, activation: activation);
      session.setSnapshot(
        AdminDraftSnapshot(name: 'later'),
        activation: activation,
      );
      final accepted = AdminRemoteBaseline(
        snapshot: AdminDraftSnapshot(name: 'sent'),
        status: AdminSubmissionStatus.pending,
        modifiedAt: DateTime.utc(2025),
        modifiedAtToken: 'version-B',
      );
      expect(
        await session.confirmFieldWrite(
          activation: activation,
          attemptId: intent.attemptId,
          baseline: accepted,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.current.name, 'later');
      expect(session.state!.effective.name, 'sent');
      expect(session.state!.hasUncheckpointedChanges, isTrue);
      expect(session.state!.fieldWriteIntent, isNull);
    },
  );

  test(
    'settling intent does not fabricate an existing-target capacity read',
    () async {
      final session = AdminDraftSession()..activate(_owner());
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.update,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminDraftSnapshot(name: 'sent'),
        expectedModifiedAt: 'version-A',
      );
      await session.beginFieldWrite(intent, activation: activation);
      await session.settleFieldWriteIntent(
        activation: activation,
        attemptId: intent.attemptId,
        kind: intent.kind,
      );
      expect(session.capacityContext, isNull);
    },
  );
}
