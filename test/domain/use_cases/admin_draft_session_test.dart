import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/utils/result.dart';

const _account = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
const _session = '11111111-1111-4111-8111-111111111111';

AdminDraftOwner _owner({int? submissionId, String account = _account}) =>
    AdminDraftOwner(
      accountId: account,
      sessionId: _session,
      submissionId: submissionId,
    );

AdminRemoteBaseline _remote(String name, {String token = 'v1'}) =>
    AdminRemoteBaseline(
      snapshot: AdminDraftSnapshot(name: name),
      status: AdminSubmissionStatus.pending,
      modifiedAt: DateTime.utc(2025),
      modifiedAtToken: token,
    );

void main() {
  group('per-editor memory ownership', () {
    test(
      'ordinary editor activations have independent owners and identity',
      () async {
        final first = AdminDraftSession();
        final owner = _owner(submissionId: 7);
        expect(first.activate(owner), isA<Success<void>>());
        final firstActivation = first.captureActivation()!;
        first
          ..setSnapshot(
            AdminDraftSnapshot(name: 'local'),
            activation: firstActivation,
          )
          ..revoke();
        final second = AdminDraftSession();
        expect(second.activate(owner), isA<Success<void>>());
        expect(second.state!.current, AdminDraftSnapshot());
        expect(second.state!.owner, owner);
        expect(second.isActivationCurrent(firstActivation), isFalse);
      },
    );

    test(
      'exit review preserves work but expires on edit and revocation',
      () async {
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        session.setSnapshot(
          AdminDraftSnapshot(name: 'typed'),
          activation: activation,
        );
        final review = session.captureExitReview(activation)!;
        expect(session.isExitReviewCurrent(review), isTrue);
        expect(review.snapshot.name, 'typed');
        session.setSnapshot(
          AdminDraftSnapshot(name: 'newer'),
          activation: activation,
        );
        expect(session.isExitReviewCurrent(review), isFalse);
        session.revoke();
        expect(session.isActivationCurrent(activation), isFalse);
      },
    );
  });

  group('captured Save intent and baselines', () {
    test(
      'ambiguous intent stays in editor memory until explicit settlement',
      () async {
        final session = AdminDraftSession()..activate(_owner());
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
        expect(session.state!.fieldWriteIntent, intent);
        expect(session.state!.effective, AdminDraftSnapshot());
        expect(
          await session.beginFieldWrite(
            AdminFieldWriteIntent(
              kind: AdminFieldWriteKind.create,
              attemptId: '33333333-3333-4333-8333-333333333333',
              snapshot: AdminDraftSnapshot(name: 'different'),
            ),
            activation: activation,
          ),
          isA<Error<void>>(),
        );
        expect(
          await session.settleFieldWriteIntent(
            activation: activation,
            attemptId: intent.attemptId,
            kind: AdminFieldWriteKind.create,
          ),
          isA<Success<void>>(),
        );
        expect(session.state!.fieldWriteIntent, isNull);
        expect(session.state!.effective, AdminDraftSnapshot());
      },
    );

    test(
      'field acknowledgement advances baseline without replacing newer edits',
      () async {
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        final intent = AdminFieldWriteIntent(
          kind: AdminFieldWriteKind.update,
          attemptId: '22222222-2222-4222-8222-222222222222',
          snapshot: AdminDraftSnapshot(name: 'submitted'),
          expectedModifiedAt: 'v1',
        );
        await session.beginFieldWrite(intent, activation: activation);
        session.setSnapshot(
          AdminDraftSnapshot(name: 'later typing'),
          activation: activation,
        );
        final baseline = _remote('submitted', token: 'v2');
        expect(
          await session.confirmFieldWrite(
            activation: activation,
            attemptId: intent.attemptId,
            baseline: baseline,
            associatedCount: 2,
          ),
          isA<Success<void>>(),
        );
        expect(session.state!.current.name, 'later typing');
        expect(session.state!.effective, baseline.snapshot);
        expect(session.state!.fieldWriteIntent, isNull);
        expect(session.state!.hasUncheckpointedChanges, isTrue);
      },
    );

    test(
      'rejected Create replacement keeps the same target identity in memory',
      () async {
        final session = AdminDraftSession()..activate(_owner());
        final activation = session.captureActivation()!;
        final first = AdminFieldWriteIntent(
          kind: AdminFieldWriteKind.create,
          attemptId: '22222222-2222-4222-8222-222222222222',
          snapshot: AdminDraftSnapshot(name: 'first'),
        );
        final retry = AdminFieldWriteIntent(
          kind: AdminFieldWriteKind.create,
          attemptId: '33333333-3333-4333-8333-333333333333',
          snapshot: AdminDraftSnapshot(name: 'retry'),
        );
        await session.beginFieldWrite(first, activation: activation);
        expect(
          await session.replaceRejectedCreateIntent(
            activation: activation,
            attemptId: first.attemptId,
            replacement: retry,
          ),
          isA<Success<void>>(),
        );
        expect(session.state!.owner.submissionId, isNull);
        expect(session.state!.fieldWriteIntent, retry);
      },
    );
  });

  group('remote comparison observation', () {
    test(
      'Keep my fields qualifies the reviewed remote baseline and capacity',
      () async {
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        session.setSnapshot(
          AdminDraftSnapshot(name: 'local'),
          activation: activation,
        );
        final token = session.admitHydration()!;
        expect(
          await session.acceptHydration(
            token,
            _remote('server'),
            associatedCount: 3,
            requireReconciliation: true,
          ),
          const Result<bool>.success(false),
        );
        final observation = session.captureRecoveryObservation(
          token,
          _remote('server'),
          associatedCount: 3,
        )!;
        expect(session.isRecoveryObservationCurrent(observation), isTrue);
        expect(
          await session.reconcile(observation, acceptRemote: false),
          isA<Success<void>>(),
        );
        expect(session.state!.current.name, 'local');
        expect(session.state!.effective.name, 'server');
        expect(session.capacityContext!.associatedCount, 3);
        expect(session.isRecoveryObservationCurrent(observation), isFalse);
      },
    );

    test(
      'accepting remote fields adopts current and effective together',
      () async {
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        session.setSnapshot(
          AdminDraftSnapshot(name: 'local'),
          activation: activation,
        );
        final token = session.admitHydration()!;
        await session.acceptHydration(
          token,
          _remote('server'),
          associatedCount: 1,
          requireReconciliation: true,
        );
        final observation = session.captureRecoveryObservation(
          token,
          _remote('server'),
          associatedCount: 1,
        )!;
        expect(
          await session.reconcile(observation, acceptRemote: true),
          isA<Success<void>>(),
        );
        expect(session.state!.current.name, 'server');
        expect(session.state!.effective.name, 'server');
        expect(session.state!.hasUncheckpointedChanges, isFalse);
      },
    );

    test(
      'edits invalidate a comparison choice and old requests cannot publish',
      () async {
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        session.setSnapshot(
          AdminDraftSnapshot(name: 'local'),
          activation: activation,
        );
        final stale = session.admitHydration()!;
        final current = session.admitHydration()!;
        expect(
          await session.acceptHydration(
            stale,
            _remote('stale'),
            associatedCount: 0,
          ),
          const Result<bool>.success(false),
        );
        await session.acceptHydration(
          current,
          _remote('remote'),
          associatedCount: 1,
          requireReconciliation: true,
        );
        final observation = session.captureRecoveryObservation(
          current,
          _remote('remote'),
          associatedCount: 1,
        )!;
        session.setSnapshot(
          AdminDraftSnapshot(name: 'edited'),
          activation: activation,
        );
        expect(session.isRecoveryObservationCurrent(observation), isFalse);
        expect(
          await session.reconcile(observation, acceptRemote: false),
          isA<Error<void>>(),
        );
      },
    );

    test('failed hydration can be retried and accepted only once', () async {
      final session = AdminDraftSession()..activate(_owner(submissionId: 7));
      final failed = session.admitHydration()!;
      expect(
        await session.rejectHydration(failed, Exception('offline')),
        const Result<bool>.success(true),
      );
      expect(session.capacityContext, isNull);
      final retry = session.admitHydration()!;
      expect(
        await session.acceptHydration(
          retry,
          _remote('fresh'),
          associatedCount: 2,
        ),
        const Result<bool>.success(true),
      );
      expect(
        await session.acceptHydration(
          retry,
          _remote('stale'),
          associatedCount: 4,
        ),
        const Result<bool>.success(false),
      );
      expect(session.capacityContext!.associatedCount, 2);
    });
  });

  group('live selected files and receipts', () {
    test(
      'deduplicates in order, holds the live File, and separates receipt state',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'admin-editor-test',
        );
        addTearDown(() => directory.delete(recursive: true));
        final first = File('${directory.path}/first.jpg')
          ..writeAsBytesSync([1, 2, 3]);
        final duplicate = File('${directory.path}/copy.jpg')
          ..writeAsBytesSync([1, 2, 3]);
        final session = AdminDraftSession()..activate(_owner());
        final activation = session.captureActivation()!;
        final capacity = session.capacityContext;
        final digest = 'a' * 40;
        final one = (await session.acquire(
          first,
          capacity: capacity,
          activation: activation,
          digest: digest,
        )).getOrNull()!;
        final again = (await session.acquire(
          duplicate,
          capacity: capacity,
          activation: activation,
          digest: digest,
        )).getOrNull()!;
        expect(again, one);
        expect(session.state!.assets, [one]);
        expect((await session.resolveAssetFile(one)).getOrNull(), first);

        final progress = AdminStagedAssetProgress(
          upload: const SubmissionAsset(
            secureUrl: 'https://cdn.example/image',
            width: 10,
            height: 20,
          ),
        );
        await session.saveAssetProgress(one, progress, activation: activation);
        expect(session.state!.assets.single.progress, progress);
        expect(session.state!.assets.single.progress!.associationId, isNull);
        expect(await session.remove(one), isA<Success<void>>());
        expect(session.state!.assets, isEmpty);
        expect(await session.resolveAssetFile(one), isA<Error<File>>());
      },
    );

    test('existing-target capacity is qualified and capped at five', () async {
      final directory = await Directory.systemTemp.createTemp(
        'admin-capacity-test',
      );
      addTearDown(() => directory.delete(recursive: true));
      final session = AdminDraftSession()..activate(_owner(submissionId: 7));
      final activation = session.captureActivation()!;
      expect(
        await session.acquire(
          File('${directory.path}/0')..writeAsBytesSync([0]),
          capacity: null,
          activation: activation,
          digest: '0' * 40,
        ),
        isA<Error<AdminSubmissionStagedAsset>>(),
      );
      final token = session.admitHydration()!;
      await session.acceptHydration(
        token,
        _remote('server'),
        associatedCount: 4,
      );
      for (var index = 0; index < 5; index++) {
        final file = File('${directory.path}/$index')
          ..writeAsBytesSync([index]);
        final result = await session.acquire(
          file,
          capacity: session.capacityContext,
          activation: activation,
          digest: index.toString().padLeft(40, '0'),
        );
        if (index == 0) {
          expect(result, isA<Success<AdminSubmissionStagedAsset>>());
        } else {
          expect(result, isA<Error<AdminSubmissionStagedAsset>>());
        }
      }
      expect(session.state!.assets, hasLength(1));
    });

    test(
      'an acknowledged association is not counted twice against capacity',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'admin-associated-capacity',
        );
        addTearDown(() => directory.delete(recursive: true));
        final session = AdminDraftSession()..activate(_owner(submissionId: 7));
        final activation = session.captureActivation()!;
        final token = session.admitHydration()!;
        await session.acceptHydration(
          token,
          _remote('server'),
          associatedCount: 4,
        );
        final existing = (await session.acquire(
          File('${directory.path}/associated')..writeAsBytesSync([1]),
          capacity: session.capacityContext,
          activation: activation,
          digest: '1' * 40,
        )).getOrNull()!;
        await session.saveAssetProgress(
          existing,
          AdminStagedAssetProgress(
            upload: const SubmissionAsset(
              secureUrl: 'https://cdn.example/associated',
              width: 10,
              height: 20,
            ),
            associationId: 101,
          ),
          activation: activation,
        );

        final next = await session.acquire(
          File('${directory.path}/next')..writeAsBytesSync([2]),
          capacity: session.capacityContext,
          activation: activation,
          digest: '2' * 40,
        );
        expect(next, isA<Success<AdminSubmissionStagedAsset>>());
        expect(session.state!.assets, hasLength(2));
      },
    );

    test(
      'Create adoption retains files while changing remote target owner',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'admin-adopt-test',
        );
        addTearDown(() => directory.delete(recursive: true));
        final session = AdminDraftSession()..activate(_owner());
        final activation = session.captureActivation()!;
        final create = AdminFieldWriteIntent(
          kind: AdminFieldWriteKind.create,
          attemptId: '22222222-2222-4222-8222-222222222222',
          snapshot: AdminDraftSnapshot(name: 'new'),
        );
        await session.beginFieldWrite(create, activation: activation);
        final file = File('${directory.path}/photo')..writeAsBytesSync([9]);
        final asset = (await session.acquire(
          file,
          capacity: session.capacityContext,
          activation: activation,
          digest: '9' * 40,
        )).getOrNull()!;
        final baseline = _remote('new');
        expect(
          await session.adoptRemoteIdentity(
            activation: activation,
            attemptId: create.attemptId,
            submissionId: 99,
            baseline: baseline,
            associatedCount: 0,
          ),
          isA<Success<void>>(),
        );
        expect(session.state!.owner.submissionId, 99);
        expect(session.state!.assets.single.owner, session.state!.owner);
        expect(
          (await session.resolveAssetFile(
            session.state!.assets.single,
          )).getOrNull(),
          file,
        );
        expect(session.state!.fieldWriteIntent, isNull);
        expect(session.capacityContext!.associatedCount, 0);
        expect(asset.digest, session.state!.assets.single.digest);
      },
    );
  });
}
