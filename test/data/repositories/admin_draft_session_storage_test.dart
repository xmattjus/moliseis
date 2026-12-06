import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/data-sources/admin_submission_draft_entity.dart';
import 'package:moliseis/data/repositories/admin_submission_draft_repository_impl.dart';
import 'package:moliseis/data/repositories/admin_submission_staged_asset_repository_impl.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/utils/result.dart';

import '../../support/admin_draft_repositories.dart';
import '../../support/mock_logger.dart';
import '../../support/objectbox_test_store.dart';

void main() {
  test('retiring physical checkpoint stays with its exact owner', () async {
    final env = await TestObjectBoxEnvironment.create();
    final support = await Directory.systemTemp.createTemp('admin_retirement_');
    addTearDown(() async {
      await env.dispose();
      await support.delete(recursive: true);
    });
    final objectbox = TestObjectBox(env.store);
    final drafts = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: objectbox,
      logger: MockLogger(),
    );
    final staged = AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: objectbox,
      logger: MockLogger(),
      draftRepository: drafts,
      getSupportDirectory: () async => support,
    );
    final fixture = AdminDraftSessionHarness();
    final ownerA = fixture.owner;
    final ownerB = AdminDraftOwner(
      accountId: AdminDraftSessionHarness.accountB,
      submissionId: ownerA.submissionId,
    );
    final baselineA = fixture.remote('Original A');
    final initialA = AdminSubmissionDraft(
      owner: ownerA,
      snapshot: baselineA.snapshot,
      remoteBaseline: baselineA,
    );
    final initialB = AdminSubmissionDraft(
      owner: ownerB,
      snapshot: AdminDraftSnapshot(name: 'Original B', city: 'Isernia'),
    );
    expect(await drafts.saveDraft(initialA), isA<Success<void>>());
    expect(await drafts.saveDraft(initialB), isA<Success<void>>());
    final source = await File(
      '${support.path}/source-a',
    ).writeAsBytes([1, 2, 3]);
    final asset =
        (await staged.acquire(owner: ownerA, source: source, associatedCount: 0)
                as Success<AdminSubmissionStagedAsset>)
            .value;

    final entered = Completer<AdminSubmissionDraft>();
    final release = Completer<void>();
    final boundary = FakeAdminDraftRepository()
      ..onLoad = (accountId, submissionId) {
        return drafts.loadDraft(
          accountId: accountId,
          submissionId: submissionId,
        );
      }
      ..onSave = (draft) async {
        if (draft.owner == ownerA) {
          entered.complete(draft);
          await release.future;
        }
        return await drafts.saveDraft(draft);
      };
    final session = AdminDraftSession(
      draftRepository: boundary,
      stagedAssetRepository: staged,
    );
    expect(await session.activate(ownerA), isA<Success<void>>());
    final a = session.captureActivation()!;
    expect(a.owner, ownerA);
    expect(session.state!.assets, [asset]);
    final dirtyA = AdminDraftSnapshot(name: 'Private A', city: 'Campobasso');
    expect(session.setSnapshot(dirtyA, activation: a), isA<Success<void>>());
    final expectedA = AdminSubmissionDraft(
      owner: ownerA,
      snapshot: dirtyA,
      remoteBaseline: baselineA,
    );

    final retirement = session.checkpointOnRetirement(a);
    late final Future<Result<void>> openingB;
    late final AdminDraftActivation b;
    try {
      expect(retirement, isNotNull);
      final checkpoint = await Future.any([
        entered.future,
        retirement!.then<AdminSubmissionDraft>((result) {
          if (result case Error<void>(:final error)) throw error;
          fail('Retirement completed before entering the checkpoint write');
        }),
      ]).timeout(const Duration(seconds: 5));
      expect(checkpoint, expectedA);
      expect(
        (await drafts.loadDraftBySession(
          accountId: ownerA.accountId,
          sessionId: ownerA.sessionId,
        )).getOrNull(),
        initialA,
      );
      session.revoke();
      openingB = session.activate(ownerB, freshSnapshot: initialB.snapshot);
      b = session.captureActivation()!;
      expect(b.owner, ownerB);
      expect(b.generation, isNot(a.generation));
      expect(session.state!.ready, isFalse);
      expect(session.state!.durability, AdminDraftDurability.unknown);
      expect(session.state!.effective, initialB.snapshot);
      expect(boundary.loadCalls, 1, reason: 'B is waiting behind A');
    } finally {
      release.complete();
    }

    expect(await retirement, isA<Success<void>>());
    expect(await openingB, isA<Success<void>>());
    expect(
      session.state!.effective,
      initialB.snapshot,
      reason: 'retiring A must not publish its effective fields into B',
    );
    expect(session.isActivationCurrent(b), isTrue);
    expect(session.isActivationCurrent(a), isFalse);
    expect(session.state!.owner, ownerB);
    expect(session.state!.current, initialB.snapshot);
    expect(session.state!.physicalCheckpoint, initialB);
    expect(session.state!.remoteBaseline, isNull);
    expect(session.state!.acceptedRemoteRevision, isNull);
    expect(session.state!.durability, AdminDraftDurability.durable);
    expect(session.state!.assets, isEmpty);
    expect(boundary.saves, [expectedA]);

    final editedB = initialB.snapshot.copyWith(name: 'Edited B');
    expect(session.setSnapshot(editedB, activation: b), isA<Success<void>>());
    expect(await session.checkpoint(), isA<Success<void>>());
    expect(
      (await drafts.loadDraftBySession(
        accountId: ownerB.accountId,
        sessionId: ownerB.sessionId,
      )).getOrNull(),
      AdminSubmissionDraft(owner: ownerB, snapshot: editedB),
    );
    expect(
      (await drafts.loadDraftBySession(
        accountId: ownerA.accountId,
        sessionId: ownerA.sessionId,
      )).getOrNull(),
      expectedA,
    );
    expect((await staged.reconcileAndLoad(ownerA)).getOrNull(), [asset]);
    expect((await staged.reconcileAndLoad(ownerB)).getOrNull(), isEmpty);
  });

  for (final corruption in ['missing', 'corrupt', 'failed intake']) {
    test('session publishes durable survivors after $corruption', () async {
      final env = await TestObjectBoxEnvironment.create();
      final support = await Directory.systemTemp.createTemp('admin_session_');
      addTearDown(() async {
        await env.dispose();
        await support.delete(recursive: true);
      });
      final objectbox = TestObjectBox(env.store);
      final drafts = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: objectbox,
        logger: MockLogger(),
      );
      final staged = AdminSubmissionStagedAssetRepositoryImpl(
        objectBoxI: objectbox,
        logger: MockLogger(),
        draftRepository: drafts,
        getSupportDirectory: () async => support,
      );
      final session = AdminDraftSession(
        draftRepository: drafts,
        stagedAssetRepository: staged,
      );
      final owner = AdminDraftOwner(
        accountId: 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      );
      expect(await session.activate(owner), isA<Success<void>>());
      final firstSource = File('${support.path}/source-a');
      await firstSource.writeAsBytes([1, 2, 3]);
      final first =
          (await session.acquire(firstSource, capacity: session.capacityContext)
                  as Success<AdminSubmissionStagedAsset>)
              .value;
      final file =
          (await staged.resolveAbsolutePath(first) as Success<File>).value;
      if (corruption == 'corrupt') {
        await file.writeAsBytes([9]);
      } else {
        await file.delete();
      }
      final secondSource = File('${support.path}/source-b');
      if (corruption != 'failed intake') {
        await secondSource.writeAsBytes([4, 5]);
      }
      final result = await session.acquire(
        secondSource,
        capacity: session.capacityContext,
      );
      expect(
        session.state!.assets.any((asset) => asset.digest == first.digest),
        isFalse,
      );
      expect(
        await staged.reconcileAndLoad(owner),
        isA<Success<List<AdminSubmissionStagedAsset>>>(),
      );
      if (corruption == 'failed intake') {
        expect(result, isA<Error<AdminSubmissionStagedAsset>>());
        expect(session.state!.assets, isEmpty);
      } else {
        expect(result, isA<Success<AdminSubmissionStagedAsset>>());
        expect(session.state!.assets, [
          (result as Success<AdminSubmissionStagedAsset>).value,
        ]);
      }
      expect(env.store.box<AdminSubmissionDraftEntity>().count(), 1);
      final expectedAssets = session.state!.assets;
      session.revoke();
      final reopened = AdminDraftSession(
        draftRepository: drafts,
        stagedAssetRepository: staged,
      );
      expect(await reopened.activate(owner), isA<Success<void>>());
      expect(reopened.state!.assets, expectedAssets);
    });
  }
}
