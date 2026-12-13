import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/utils/result.dart';

AdminEditorOwner _owner({int? submissionId}) => AdminEditorOwner(
  accountId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  sessionId: '11111111-1111-4111-8111-111111111111',
  submissionId: submissionId,
);

AdminRemoteBaseline _baseline(String name, String version) =>
    AdminRemoteBaseline(
      snapshot: AdminEditorSnapshot(name: name),
      status: AdminSubmissionStatus.pending,
      modifiedAt: DateTime.utc(2025),
      modifiedAtToken: version,
    );

void main() {
  test(
    'Create adoption binds this live editor to the confirmed remote target',
    () async {
      final session = AdminEditorSession()..activate(_owner());
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminEditorSnapshot(name: 'captured Create'),
      );
      session.beginFieldWrite(intent, activation: activation);
      final baseline = _baseline('server accepted Create', 'v1');

      expect(
        session.adoptRemoteIdentity(
          activation: activation,
          attemptId: intent.attemptId,
          submissionId: 55,
          baseline: baseline,
          associatedCount: 0,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.owner.submissionId, 55);
      expect(session.state!.remoteBaseline, baseline);
      expect(session.state!.effective, baseline.snapshot);
      expect(session.state!.fieldWriteIntent, isNull);
      expect(session.capacityContext!.associatedCount, 0);
      expect(session.isActivationCurrent(activation), isFalse);
      expect(session.isActivationCurrent(session.captureActivation()), isTrue);
    },
  );

  test(
    'Update confirmation uses the captured version and leaves new typing dirty',
    () async {
      final session = AdminEditorSession()..activate(_owner(submissionId: 55));
      final activation = session.captureActivation()!;
      final intent = AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.update,
        attemptId: '22222222-2222-4222-8222-222222222222',
        snapshot: AdminEditorSnapshot(name: 'captured Update'),
        expectedModifiedAt: 'v1',
      );
      session
        ..beginFieldWrite(intent, activation: activation)
        ..setSnapshot(
          AdminEditorSnapshot(name: 'typed while saving'),
          activation: activation,
        );
      final accepted = _baseline('captured Update', 'v2');
      expect(
        session.confirmFieldWrite(
          activation: activation,
          attemptId: intent.attemptId,
          baseline: accepted,
          associatedCount: 1,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.current.name, 'typed while saving');
      expect(session.state!.effective.name, 'captured Update');
      expect(session.state!.remoteBaseline, accepted);
      expect(session.state!.hasDiscardableWork, isTrue);
    },
  );

  test(
    'Keep my fields reviews one remote version for the next separate Save',
    () async {
      final session = AdminEditorSession()..activate(_owner(submissionId: 55));
      final activation = session.captureActivation()!;
      session.setSnapshot(
        AdminEditorSnapshot(name: 'mine'),
        activation: activation,
      );
      final token = session.admitHydration()!;
      final observed = _baseline('the reviewed server fields', 'v2');
      session.acceptHydration(
        token,
        observed,
        associatedCount: 2,
        requireReconciliation: true,
      );
      final choice = session.captureRecoveryObservation(
        token,
        observed,
        associatedCount: 2,
      )!;
      session.reconcile(choice, acceptRemote: false);

      expect(session.state!.current.name, 'mine');
      expect(session.state!.effective.name, observed.snapshot.name);
      expect(session.state!.remoteBaseline!.modifiedAtToken, 'v2');
      expect(session.state!.fieldWriteIntent, isNull);
      expect(session.capacityContext!.associatedCount, 2);
    },
  );
}
