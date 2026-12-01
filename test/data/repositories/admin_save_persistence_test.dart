import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/data-sources/admin_submission_draft_entity.dart';
import 'package:moliseis/data/data-sources/admin_submission_staged_asset_entity.dart';
import 'package:moliseis/data/mappers/admin_submission_staged_asset_mapper.dart';
import 'package:moliseis/data/repositories/admin_submission_draft_repository_impl.dart';
import 'package:moliseis/data/repositories/admin_submission_staged_asset_repository_impl.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/generated/objectbox.g.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import '../../support/command_test_support.dart';
import '../../support/fake_image_picker.dart';
import '../../support/fake_repositories.dart';
import '../../support/mock_logger.dart';
import '../../support/objectbox_test_store.dart';

void main() {
  const account = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const attempt = '11111111-1111-4111-8111-111111111111';
  const nextNonce = '22222222-2222-4222-8222-222222222222';
  const token = '2026-10-27T12:00:00.123456+00:00';
  late TestObjectBoxEnvironment env;
  late Directory support;
  late AdminSubmissionDraftRepositoryImpl drafts;
  late AdminSubmissionStagedAssetRepositoryImpl staged;
  late AdminDraftSession session;
  late AdminDraftOwner owner;
  final baseline = AdminRemoteBaseline(
    snapshot: AdminDraftSnapshot(name: 'A'),
    status: AdminSubmissionStatus.pending,
    modifiedAt: DateTime.parse(token),
    modifiedAtToken: token,
  );

  setUp(() async {
    env = await TestObjectBoxEnvironment.create();
    support = await Directory.systemTemp.createTemp('admin_save_persistence_');
    drafts = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(env.store),
      logger: MockLogger(),
    );
    staged = AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: TestObjectBox(env.store),
      logger: MockLogger(),
      draftRepository: drafts,
      getSupportDirectory: () async => support,
    );
    session = AdminDraftSession(
      draftRepository: drafts,
      stagedAssetRepository: staged,
    );
    owner = AdminDraftOwner(accountId: account);
  });
  tearDown(() async {
    await env.dispose();
    await support.delete(recursive: true);
  });

  test(
    'explicit Accept creates its first exact ObjectBox checkpoint',
    () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      expect(await session.activate(owner), isA<Success<void>>());
      session.setSnapshot(
        AdminDraftSnapshot(name: 'Unsaved local'),
        activation: session.captureActivation()!,
      );
      final token = session.admitHydration()!;
      expect(
        (await session.acceptHydration(
          token,
          baseline,
          associatedCount: 0,
        )).getOrNull(),
        isFalse,
      );
      final choice = session.captureRecoveryObservation(
        token,
        baseline,
        associatedCount: 0,
      )!;
      expect(
        await session.reconcile(choice, acceptRemote: true),
        isA<Success<void>>(),
      );
      final physical = (await drafts.loadDraftBySession(
        accountId: account,
        sessionId: owner.sessionId,
      )).getOrNull()!;
      expect(physical.owner, owner);
      expect(physical.snapshot, baseline.snapshot);
      expect(physical.remoteBaseline, baseline);
      expect(session.state!.effective, baseline.snapshot);
      expect(
        await session.reconcile(choice, acceptRemote: true),
        isA<Error<void>>(),
      );
    },
  );

  test(
    'retirement reserves the first checkpoint for the original account',
    () async {
      expect(await session.activate(owner), isA<Success<void>>());
      final activation = session.captureActivation()!;
      final fields = AdminDraftSnapshot(name: 'Unsaved original');
      expect(
        session.setSnapshot(fields, activation: activation),
        isA<Success<void>>(),
      );
      final saving = session.checkpointOnRetirement(activation)!;
      session.revoke();
      expect(session.state, isNull);
      expect(session.checkpointOnRetirement(activation), isNull);

      const otherAccount = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
      expect(
        await session.activateBySession(
          accountId: otherAccount,
          sessionId: owner.sessionId,
        ),
        isA<Error<void>>(),
      );
      expect(await saving, isA<Success<void>>());
      expect(
        await session.activateBySession(
          accountId: account,
          sessionId: owner.sessionId,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.owner, owner);
      expect(session.state!.current, fields);
      expect(session.state!.effective, fields);
      expect(session.state!.physicalCheckpoint!.snapshot, fields);
      expect(session.state!.physicalCheckpoint!.remoteBaseline, isNull);
    },
  );

  for (final equivalent in [false, true]) {
    test('retired checkpoint compares R and ordered reopen sees disk '
        '(equivalent=$equivalent)', () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      final physical = AdminSubmissionDraft(
        owner: owner,
        snapshot: baseline.snapshot,
        remoteBaseline: baseline,
      );
      await drafts.saveDraft(physical);
      await session.activate(owner);
      final remoteB = AdminRemoteBaseline(
        snapshot: AdminDraftSnapshot(name: 'B'),
        status: baseline.status,
        modifiedAt: baseline.modifiedAt,
        modifiedAtToken: '2026-10-27T12:00:01.123456+00:00',
      );
      final read = session.admitHydration()!;
      expect(
        (await session.acceptHydration(
          read,
          remoteB,
          associatedCount: 0,
        )).getOrNull(),
        isTrue,
      );
      if (equivalent) {
        final next = session.admitHydration()!;
        await session.acceptHydration(
          next,
          baseline,
          associatedCount: 0,
          requireReconciliation: true,
        );
        final choice = session.captureRecoveryObservation(
          next,
          baseline,
          associatedCount: 0,
        )!;
        expect(
          await session.reconcile(choice, acceptRemote: false),
          isA<Success<void>>(),
        );
      }
      final activation = session.captureActivation()!;
      session.setSnapshot(baseline.snapshot, activation: activation);
      expect(session.state!.hasUncheckpointedChanges, isTrue);
      final saving = session.checkpointOnRetirement(activation)!;
      session.revoke();
      if (equivalent) {
        // Success with the store closed proves this case skipped IO.
        env.close();
        expect(await saving, isA<Success<void>>());
        expect(session.state, isNull);
        return;
      }

      final reopening = session.activateBySession(
        accountId: account,
        sessionId: owner.sessionId,
        expectedSubmissionId: owner.submissionId,
      );
      expect(await reopening, isA<Success<void>>());
      expect(await saving, isA<Success<void>>());
      expect(session.state!.physicalCheckpoint!.snapshot, baseline.snapshot);
      expect(session.state!.physicalCheckpoint!.remoteBaseline, remoteB);
      expect(session.state!.effective, baseline.snapshot);

      final incompatible = session.admitHydration()!;
      expect(
        (await session.acceptHydration(
          incompatible,
          AdminRemoteBaseline(
            snapshot: AdminDraftSnapshot(name: 'C'),
            status: remoteB.status,
            modifiedAt: remoteB.modifiedAt,
            modifiedAtToken: '2026-10-27T12:00:02.123456+00:00',
          ),
          associatedCount: 0,
        )).getOrNull(),
        isFalse,
      );
      expect(session.state!.current, baseline.snapshot);
    });
  }

  test(
    'retirement with closed storage leaves the last checkpoint authoritative',
    () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      final original = AdminSubmissionDraft(
        owner: owner,
        snapshot: baseline.snapshot,
        remoteBaseline: baseline,
      );
      await drafts.saveDraft(original);
      await session.activate(owner);
      final activation = session.captureActivation()!;
      session.setSnapshot(
        AdminDraftSnapshot(name: 'Unwritten'),
        activation: activation,
      );
      final saving = session.checkpointOnRetirement(activation)!;
      session.revoke();
      env.close();
      expect(await saving, isA<Error<void>>());
      expect(session.state, isNull);
      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restored = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      expect(
        (await restored.loadDraftBySession(
          accountId: account,
          sessionId: owner.sessionId,
        )).getOrNull(),
        original,
      );
    },
  );

  for (final failedWrite in ['association receipt', 'descriptor cleanup']) {
    test('$failedWrite failure reopens exact evidence without manufacturing '
        'association confirmation', () async {
      addTearDown(installCommandTestReporting(MockLogger()));
      owner = AdminDraftOwner(accountId: account, submissionId: 1);
      final fields = AdminDraftSnapshot(
        category: ContentCategory.history,
        city: 'Campobasso',
        name: 'A',
      );
      final remoteBaseline = AdminRemoteBaseline(
        snapshot: fields,
        status: AdminSubmissionStatus.pending,
        modifiedAt: DateTime.parse(token),
        modifiedAtToken: token,
      );
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: owner,
          snapshot: fields,
          remoteBaseline: remoteBaseline,
        ),
      );
      final source = await File(
        '${support.path}/source',
      ).writeAsBytes([1, 2, 3]);
      final asset = (await staged.acquire(
        owner: owner,
        source: source,
        associatedCount: 0,
      )).getOrNull()!;
      const upload = SubmissionAsset(
        secureUrl: 'https://example.com/confirmed.jpg',
        width: 10,
        height: 20,
      );
      final confirmed = AdminStagedAssetProgress(
        upload: upload,
        associationId: 77,
      );
      final durable = failedWrite == 'descriptor cleanup'
          ? confirmed
          : AdminStagedAssetProgress(upload: upload);
      expect(
        await staged.saveProgress(asset: asset, progress: durable),
        isA<Success<void>>(),
      );
      final rowId = env.store
          .box<AdminSubmissionStagedAssetEntity>()
          .getAll()
          .single
          .id;
      final privateFile = (await staged.resolveAbsolutePath(
        asset,
      )).getOrNull()!;
      env.close();
      expect(
        failedWrite == 'descriptor cleanup'
            ? await staged.remove(owner: owner, digest: asset.digest)
            : await staged.saveProgress(asset: asset, progress: confirmed),
        isA<Error<void>>(),
      );
      expect(await privateFile.readAsBytes(), [1, 2, 3]);

      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      final restoredStaged = AdminSubmissionStagedAssetRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
        draftRepository: restoredDrafts,
        getSupportDirectory: () async => support,
      );
      final restoredSession = AdminDraftSession(
        draftRepository: restoredDrafts,
        stagedAssetRepository: restoredStaged,
      );
      final remote = FakeAdminContentSubmissionRepository(
        getByIdResults: {
          1: Result.success(
            sampleAdminSubmission(
              name: 'A',
              description: null,
              modifiedAt: DateTime.parse(token),
              modifiedAtToken: token,
            ),
          ),
        },
        addAssetResult: const Result.success(
          AdminSubmissionAsset(
            id: 77,
            url: 'https://example.com/confirmed.jpg',
            width: 10,
            height: 20,
          ),
        ),
      );
      const uploadB = SubmissionAsset(
        secureUrl: 'https://example.com/new.jpg',
        width: 30,
        height: 40,
      );
      final content = FakeContentSubmissionRepository(
        uploadImageTaskResult: FakeImageUploadTask.completed(
          const Result.success(uploadB),
        ),
      );
      final editor = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: content,
        draftSession: restoredSession,
        imagePicker: FakeImagePicker(
          onPickImage: () async => XFile(source.path),
        ),
      );
      addTearDown(editor.dispose);
      await editor.activate(accountId: account, submissionId: 1);
      final restoredAsset = editor.stagedAssets.single;
      expect(restoredAsset.progress, durable);
      expect(
        editor.isStagedAssociationUnavailable(restoredAsset),
        failedWrite == 'descriptor cleanup',
      );
      expect(
        reopened.box<AdminSubmissionStagedAssetEntity>().getAll().single.id,
        rowId,
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      while (editor.loading) {
        await pumpEventQueue(times: 4);
      }
      if (failedWrite == 'descriptor cleanup') {
        remote.addAssetResult = const Result.success(
          AdminSubmissionAsset(
            id: 88,
            url: 'https://example.com/new.jpg',
            width: 30,
            height: 40,
          ),
        );
        await settleEditorRequest(
          admitted: editor.requestAddAsset(activation: editor.activation),
        );
        while (editor.operationRunning) {
          await pumpEventQueue(times: 4);
        }
        expect(editor.assets.single.id, 88);
      }
      await settleEditorRequest(
        admitted: editor.requestSave(activation: editor.activation),
      );
      while (editor.operationRunning) {
        await pumpEventQueue(times: 4);
      }
      expect(
        content.uploadedImages,
        hasLength(failedWrite == 'descriptor cleanup' ? 1 : 0),
      );
      expect(remote.updateIds, isEmpty);
      if (failedWrite == 'descriptor cleanup') {
        expect(editor.savePhase, AdminSavePhase.conflict);
        expect(editor.stagedAssets.single, restoredAsset);
        expect(
          reopened.box<AdminSubmissionStagedAssetEntity>().getAll().single.id,
          rowId,
        );
        expect(await privateFile.readAsBytes(), [1, 2, 3]);
        expect(remote.addAssetCalls, [(1, uploadB)]);
        await settleEditorRequest(
          admitted: editor.requestRemoveStagedAsset(
            restoredAsset,
            activation: editor.activation,
          ),
        );
        while (editor.operationRunning) {
          await pumpEventQueue(times: 4);
        }
      } else {
        // Only the new authorized association response permits cleanup.
        expect(editor.savePhase, AdminSavePhase.completed);
        expect(remote.addAssetCalls, [(1, upload)]);
      }
      expect(editor.stagedAssets, isEmpty);
      expect(privateFile.existsSync(), isFalse);
      expect(remote.deleteAssetCalls, isEmpty);
      expect(
        (await restoredDrafts.loadDraft(
          accountId: account,
          submissionId: 1,
        )).getOrNull()!.owner,
        owner,
      );
    });
  }

  for (final previouslyDurable in [false, true]) {
    test('explicit Accept survives real reopen and preserves staged receipts '
        '(additional checkpoint=$previouslyDurable)', () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: owner,
          snapshot: baseline.snapshot,
          remoteBaseline: baseline,
        ),
      );
      await session.activate(owner);
      final initialRead = session.admitHydration()!;
      await session.acceptHydration(initialRead, baseline, associatedCount: 0);
      final source = await File(
        '${support.path}/source',
      ).writeAsBytes([4, 5, 6]);
      final asset =
          (await session.acquire(source, capacity: session.capacityContext)
                  as Success<AdminSubmissionStagedAsset>)
              .value;
      final receipt = AdminStagedAssetProgress(
        upload: const SubmissionAsset(
          secureUrl: 'https://example.com/confirmed.jpg',
          width: 10,
          height: 10,
        ),
        associationId: 42,
      );
      await session.saveAssetProgress(
        asset,
        receipt,
        activation: session.captureActivation()!,
      );
      final fresh = AdminRemoteBaseline(
        snapshot: AdminDraftSnapshot(name: 'Remote B'),
        status: AdminSubmissionStatus.pending,
        modifiedAt: DateTime.parse('2026-10-29T00:00:00.123456Z'),
        modifiedAtToken: '2026-10-29T00:00:00.123456Z',
      );
      // Persisted local intent forces deliberate review of remote B.
      session.setSnapshot(
        AdminDraftSnapshot(name: 'local edit'),
        activation: session.captureActivation()!,
      );
      await session.checkpoint();
      final read = session.admitHydration()!;
      await session.acceptHydration(read, fresh, associatedCount: 0);
      final choice = session.captureRecoveryObservation(
        read,
        fresh,
        associatedCount: 0,
      )!;
      expect(
        await session.reconcile(choice, acceptRemote: true),
        isA<Success<void>>(),
      );
      expect(session.state!.assets.single.progress, receipt);
      final privateFile =
          (await staged.resolveAbsolutePath(asset) as Success<File>).value;
      expect(await privateFile.readAsBytes(), [4, 5, 6]);
      if (previouslyDurable) {
        expect(await session.checkpoint(), isA<Success<void>>());
        expect(
          await session.activate(
            AdminDraftOwner(accountId: account, submissionId: 8),
          ),
          isA<Success<void>>(),
        );
      }
      env.close();
      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      final restoredStaged = AdminSubmissionStagedAssetRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
        draftRepository: restoredDrafts,
        getSupportDirectory: () async => support,
      );
      final restored = AdminDraftSession(
        draftRepository: restoredDrafts,
        stagedAssetRepository: restoredStaged,
      );
      expect(await restored.activate(owner), isA<Success<void>>());
      expect(restored.state!.current.name, 'Remote B');
      expect(restored.state!.remoteBaseline, fresh);
      expect(restored.state!.acceptedRemoteRevision, isNull);
      expect(restored.state!.assets.single.progress, receipt);
      final restoredFile =
          (await restoredStaged.resolveAbsolutePath(
                    restored.state!.assets.single,
                  )
                  as Success<File>)
              .value;
      expect(await restoredFile.readAsBytes(), [4, 5, 6]);
      expect(
        await restored.remove(restored.state!.assets.single),
        isA<Success<void>>(),
      );
      expect(
        (await restoredDrafts.loadDraft(
          accountId: account,
          submissionId: 7,
        )).getOrNull(),
        isNotNull,
      );
      expect(restoredFile.existsSync(), isFalse);
    });
  }

  test(
    'failed Accept with closed storage preserves durable A and local intent',
    () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: owner,
          snapshot: baseline.snapshot,
          remoteBaseline: baseline,
        ),
      );
      await session.activate(owner);
      session.setSnapshot(
        AdminDraftSnapshot(name: 'local edit'),
        activation: session.captureActivation()!,
      );
      final fresh = AdminRemoteBaseline(
        snapshot: AdminDraftSnapshot(name: 'Remote B'),
        status: baseline.status,
        modifiedAt: baseline.modifiedAt,
        modifiedAtToken: '2026-10-29T00:00:00.123456Z',
      );
      final read = session.admitHydration()!;
      await session.acceptHydration(read, fresh, associatedCount: 0);
      final choice = session.captureRecoveryObservation(
        read,
        fresh,
        associatedCount: 0,
      )!;
      final before = session.state;
      env.close();
      expect(
        await session.reconcile(choice, acceptRemote: true),
        isA<Error<void>>(),
      );
      expect(session.state, same(before));
      expect(session.state!.physicalCheckpoint!.snapshot, baseline.snapshot);
      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restored = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      expect(
        (await restored.loadDraft(
          accountId: account,
          submissionId: 7,
        )).getOrNull()!.snapshot,
        baseline.snapshot,
      );
    },
  );

  test(
    'Keep incomplete fields records fresh R only at explicit real checkpoint',
    () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 7);
      final local = AdminDraftSnapshot(name: 'local edit', latitudeText: '-');
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: owner,
          snapshot: local,
          remoteBaseline: baseline,
        ),
      );
      await session.activate(owner);
      final fresh = AdminRemoteBaseline(
        snapshot: AdminDraftSnapshot(name: 'Remote B'),
        status: baseline.status,
        modifiedAt: baseline.modifiedAt,
        modifiedAtToken: '2026-10-29T00:00:00.123456Z',
      );
      final read = session.admitHydration()!;
      await session.acceptHydration(read, fresh, associatedCount: 0);
      final choice = session.captureRecoveryObservation(
        read,
        fresh,
        associatedCount: 0,
      )!;
      await session.reconcile(choice, acceptRemote: false);
      expect(
        (await drafts.loadDraft(
          accountId: account,
          submissionId: 7,
        )).getOrNull()!.remoteBaseline,
        baseline,
      );
      await session.checkpoint();
      env.close();
      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restored = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      final draft = (await restored.loadDraft(
        accountId: account,
        submissionId: 7,
      )).getOrNull()!;
      expect(draft.snapshot, local);
      expect(draft.remoteBaseline, fresh);
    },
  );

  test('Create adoption is atomic across retained draft and '
      'files and resumes after reopen', () async {
    await session.activate(owner);
    final activation = session.captureActivation()!;
    session.setSnapshot(AdminDraftSnapshot(name: 'A'), activation: activation);
    final source = await File('${support.path}/source').writeAsBytes([1, 2, 3]);
    final asset =
        (await session.acquire(source, capacity: session.capacityContext)
                as Success<AdminSubmissionStagedAsset>)
            .value;
    final file =
        (await staged.resolveAbsolutePath(asset) as Success<File>).value;
    final rowId = env.store
        .box<AdminSubmissionDraftEntity>()
        .getAll()
        .single
        .id;
    final assetId = env.store
        .box<AdminSubmissionStagedAssetEntity>()
        .getAll()
        .single
        .id;
    await session.beginFieldWrite(
      AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: attempt,
        snapshot: AdminDraftSnapshot(name: 'A'),
      ),
      activation: activation,
      checkpointAtCapture: session.state?.physicalCheckpoint,
    );
    session.setSnapshot(
      AdminDraftSnapshot(name: 'B', latitudeText: '-'),
      activation: activation,
    );
    await session.checkpoint();
    await session.setNavigationIntent(
      activation: activation,
      requestNonce: nextNonce,
    );
    expect(
      await session.adoptRemoteIdentity(
        activation: activation,
        attemptId: attempt,
        submissionId: 42,
        baseline: baseline,
      ),
      isA<Success<void>>(),
    );
    expect(session.state!.current.name, 'B');
    expect(session.state!.physicalCheckpoint!.snapshot.latitudeText, '-');
    expect(session.state!.physicalCheckpoint!.fieldWriteIntent, isNull);
    expect(session.state!.owner.sessionId, owner.sessionId);
    expect(
      session.setSnapshot(
        AdminDraftSnapshot(name: 'stale'),
        activation: activation,
      ),
      isA<Error<void>>(),
    );
    expect(
      env.store.box<AdminSubmissionDraftEntity>().getAll().single.id,
      rowId,
    );
    final descriptor = env.store
        .box<AdminSubmissionStagedAssetEntity>()
        .getAll()
        .single;
    expect(descriptor.id, assetId);
    expect(descriptor.submissionId, 42);
    expect(descriptor.relativePath, asset.relativePath);
    expect(await file.readAsBytes(), [1, 2, 3]);
    env.close();
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restored = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final draft = (await restored.loadDraftBySession(
      accountId: account,
      sessionId: owner.sessionId,
    )).getOrNull()!;
    expect(draft.owner.submissionId, 42);
    expect(draft.snapshot.name, 'B');
    expect(draft.remoteBaseline!.modifiedAtToken, token);
    expect(draft.navigationIntent!.requestNonce, nextNonce);
    expect((await restored.loadDraft(accountId: account)).getOrNull(), isNull);
    expect(
      (await restored.loadDraftBySession(
        accountId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        sessionId: owner.sessionId,
      )).getOrNull(),
      isNull,
    );
    expect(
      await restored.adoptRemoteIdentity(
        owner: owner,
        submissionId: 42,
        attemptId: attempt,
        remoteBaseline: baseline,
      ),
      isA<Success<AdminSubmissionDraft>>(),
    );
  });

  for (final conflict in ['destination', 'malformed descriptor']) {
    test(
      'adoption $conflict leaves all old ownership and intent intact',
      () async {
        await session.activate(owner);
        final activation = session.captureActivation()!;
        await session.beginFieldWrite(
          AdminFieldWriteIntent(
            kind: AdminFieldWriteKind.create,
            attemptId: attempt,
            snapshot: AdminDraftSnapshot(name: 'A'),
          ),
          activation: activation,
          checkpointAtCapture: session.state?.physicalCheckpoint,
        );
        final box = env.store.box<AdminSubmissionStagedAssetEntity>();
        final digest = 'a' * 40;
        box.put(
          AdminSubmissionStagedAsset(
            owner: owner,
            digest: digest,
            relativePath: '$account/${owner.sessionId}/$digest',
          ).toEntity(),
        );
        if (conflict == 'destination') {
          await drafts.saveDraft(
            AdminSubmissionDraft(
              owner: AdminDraftOwner(accountId: account, submissionId: 42),
              snapshot: AdminDraftSnapshot(name: 'other work'),
            ),
          );
        } else {
          box.put(
            AdminSubmissionStagedAssetEntity(
              accountId: account,
              sessionId: owner.sessionId,
              submissionId: null,
              digest: 'invalid',
              relativePath: 'invalid',
            ),
          );
        }
        expect(
          await session.adoptRemoteIdentity(
            activation: activation,
            attemptId: attempt,
            submissionId: 42,
            baseline: baseline,
          ),
          isA<Error<void>>(),
        );
        expect(box.getAll().every((row) => row.submissionId == null), isTrue);
        expect(
          (await drafts.loadDraft(
            accountId: account,
          )).getOrNull()!.fieldWriteIntent!.attemptId,
          attempt,
        );
        env.close();
        final reopened = await openStore(directory: env.directory.path);
        addTearDown(reopened.close);
        expect(
          reopened.box<AdminSubmissionStagedAssetEntity>().getAll().every(
            (row) => row.submissionId == null,
          ),
          isTrue,
        );
      },
    );
  }

  test('Update intent survives newer incomplete checkpoint and '
      'settlement preserves it', () async {
    owner = AdminDraftOwner(accountId: account, submissionId: 42);
    await session.activate(owner);
    final activation = session.captureActivation()!;
    final intent = AdminFieldWriteIntent(
      kind: AdminFieldWriteKind.update,
      attemptId: attempt,
      snapshot: AdminDraftSnapshot(name: 'A'),
      expectedModifiedAt: token,
    );
    await session.beginFieldWrite(
      intent,
      activation: activation,
      checkpointAtCapture: session.state?.physicalCheckpoint,
    );
    session.setSnapshot(
      AdminDraftSnapshot(name: 'B', longitudeText: '-'),
      activation: activation,
    );
    await session.checkpoint();
    expect(session.state!.physicalCheckpoint!.fieldWriteIntent, intent);
    expect(
      await session.beginFieldWrite(
        AdminFieldWriteIntent(
          kind: AdminFieldWriteKind.update,
          attemptId: nextNonce,
          snapshot: AdminDraftSnapshot(name: 'B'),
          expectedModifiedAt: token,
        ),
        activation: activation,
        checkpointAtCapture: session.state?.physicalCheckpoint,
      ),
      isA<Error<void>>(),
    );
    expect(
      await session.confirmFieldWrite(
        activation: activation,
        attemptId: attempt,
        baseline: baseline,
      ),
      isA<Success<void>>(),
    );
    expect(session.state!.current.name, 'B');
    expect(session.state!.physicalCheckpoint!.snapshot.longitudeText, '-');
    expect(session.state!.physicalCheckpoint!.fieldWriteIntent, isNull);
    env.close();
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restored = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final draft = (await restored.loadDraft(
      accountId: account,
      submissionId: 42,
    )).getOrNull()!;
    expect(draft.snapshot.name, 'B');
    expect(draft.remoteBaseline!.modifiedAtToken, token);
    expect(draft.fieldWriteIntent, isNull);
  });

  test('unresolved Create A reopens unchanged while latest '
      'checkpoint B is incomplete', () async {
    await session.activate(owner);
    final activation = session.captureActivation()!;
    final intent = AdminFieldWriteIntent(
      kind: AdminFieldWriteKind.create,
      attemptId: attempt,
      snapshot: AdminDraftSnapshot(name: 'valid A'),
    );
    await session.beginFieldWrite(
      intent,
      activation: activation,
      checkpointAtCapture: session.state?.physicalCheckpoint,
    );
    session.setSnapshot(
      AdminDraftSnapshot(name: '', latitudeText: '-'),
      activation: activation,
    );
    await session.checkpoint();
    env.close();
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restored = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final draft = (await restored.loadDraft(accountId: account)).getOrNull()!;
    expect(draft.snapshot.latitudeText, '-');
    expect(draft.fieldWriteIntent, intent);
  });

  test('upload and association confirmations are separate '
      'monotone reopened receipts', () async {
    owner = AdminDraftOwner(accountId: account, submissionId: 42);
    await drafts.saveDraft(
      AdminSubmissionDraft(owner: owner, snapshot: AdminDraftSnapshot()),
    );
    final source = await File('${support.path}/source').writeAsBytes([1, 2, 3]);
    final asset =
        (await staged.acquire(owner: owner, source: source, associatedCount: 0)
                as Success<AdminSubmissionStagedAsset>)
            .value;
    final progress = AdminStagedAssetProgress(
      upload: const SubmissionAsset(
        secureUrl: 'https://example.test/a.jpg',
        width: 10,
        height: 20,
      ),
    );
    expect(
      await staged.saveProgress(asset: asset, progress: progress),
      isA<Success<void>>(),
    );
    final rowId = env.store
        .box<AdminSubmissionStagedAssetEntity>()
        .getAll()
        .single
        .id;
    final file =
        (await staged.resolveAbsolutePath(asset) as Success<File>).value;
    await file.delete();
    final confirmed = AdminStagedAssetProgress(
      upload: progress.upload,
      associationId: 7,
    );
    expect(
      await staged.saveProgress(asset: asset, progress: confirmed),
      isA<Success<void>>(),
    );
    expect(
      await staged.saveProgress(asset: asset, progress: progress),
      isA<Error<void>>(),
    );
    env.close();
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final restored = AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
      draftRepository: restoredDrafts,
      getSupportDirectory: () async => support,
    );
    final assets = (await restored.reconcileAndLoad(owner)).getOrNull()!;
    expect(assets.single.progress, confirmed);
    expect(
      reopened.box<AdminSubmissionStagedAssetEntity>().getAll().single.id,
      rowId,
    );
  });

  test('captured upload source is revalidated after staging', () async {
    await session.activate(owner);
    final source = await File('${support.path}/source').writeAsBytes([1, 2]);
    final asset =
        (await session.acquire(source, capacity: session.capacityContext)
                as Success<AdminSubmissionStagedAsset>)
            .value;
    final file = (await session.resolveAssetFile(asset)).getOrNull()!;
    await file.writeAsBytes([9]);
    expect(await session.resolveAssetFile(asset), isA<Error<File>>());
    expect(env.store.box<AdminSubmissionStagedAssetEntity>().count(), 1);
  });

  test(
    'malformed receipt blocks retry while retaining verified private bytes',
    () async {
      owner = AdminDraftOwner(accountId: account, submissionId: 42);
      await drafts.saveDraft(
        AdminSubmissionDraft(owner: owner, snapshot: AdminDraftSnapshot()),
      );
      final source = await File('${support.path}/source').writeAsBytes([1]);
      final asset =
          (await staged.acquire(
                    owner: owner,
                    source: source,
                    associatedCount: 0,
                  )
                  as Success<AdminSubmissionStagedAsset>)
              .value;
      final box = env.store.box<AdminSubmissionStagedAssetEntity>();
      final row = box.getAll().single;
      box.put(
        AdminSubmissionStagedAssetEntity(
          id: row.id,
          accountId: row.accountId,
          sessionId: row.sessionId,
          submissionId: row.submissionId,
          digest: row.digest,
          relativePath: row.relativePath,
          progressPayload: '{',
        ),
      );
      final restored = (await staged.reconcileAndLoad(
        owner,
      )).getOrNull()!.single;
      expect(restored.progressInvalid, isTrue);
      expect(
        (await staged.resolveAbsolutePath(restored)).getOrNull()!.existsSync(),
        isTrue,
      );
      expect(
        await staged.saveProgress(
          asset: asset,
          progress: AdminStagedAssetProgress(
            upload: const SubmissionAsset(
              secureUrl: 'https://example.test/a.jpg',
              width: 1,
              height: 1,
            ),
          ),
        ),
        isA<Error<void>>(),
      );
    },
  );

  test(
    'navigation replacement is account-scoped and old nonce cannot consume B',
    () async {
      await session.activate(owner);
      final activation = session.captureActivation()!;
      expect(
        await session.setNavigationIntent(
          activation: activation,
          requestNonce: attempt,
        ),
        isA<Success<void>>(),
      );
      expect(
        await session.setNavigationIntent(
          activation: activation,
          requestNonce: nextNonce,
        ),
        isA<Success<void>>(),
      );
      await session.clearNavigationIntent(
        activation: activation,
        requestNonce: attempt,
      );
      expect(
        (await drafts.loadNavigationDraft(
          accountId: account,
        )).getOrNull()!.navigationIntent!.requestNonce,
        nextNonce,
      );
      final other = AdminDraftOwner(accountId: account, submissionId: 42);
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: other,
          snapshot: AdminDraftSnapshot(name: 'retained'),
        ),
      );
      await drafts.saveNavigationIntent(owner: other, requestNonce: attempt);
      expect(
        (await drafts.loadDraft(
          accountId: account,
        )).getOrNull()!.navigationIntent,
        isNull,
      );
      expect(
        (await drafts.loadNavigationDraft(
          accountId: account,
        )).getOrNull()!.owner,
        other,
      );
      expect(
        (await drafts.loadDraft(accountId: account)).getOrNull()!.owner,
        owner,
      );
      expect(
        (await drafts.loadNavigationDraft(
          accountId: 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
        )).getOrNull(),
        isNull,
      );
    },
  );
  for (final kind in AdminFieldWriteKind.values) {
    test('settled ${kind.name} intent stays absent after ObjectBox reopen '
        'without losing newer fields, receipts or files', () async {
      if (kind == AdminFieldWriteKind.update) {
        owner = AdminDraftOwner(accountId: account, submissionId: 7);
      }
      final a = AdminDraftSnapshot(name: 'request A');
      await drafts.saveDraft(
        AdminSubmissionDraft(
          owner: owner,
          snapshot: a,
          remoteBaseline: kind == AdminFieldWriteKind.update ? baseline : null,
        ),
      );
      final source = await File(
        '${support.path}/settlement-source',
      ).writeAsBytes([7, 8, 9]);
      final acquired = (await staged.acquire(
        owner: owner,
        source: source,
        associatedCount: 0,
      )).getOrNull()!;
      final progress = AdminStagedAssetProgress(
        upload: const SubmissionAsset(
          secureUrl: 'https://example.test/settled.jpg',
          width: 20,
          height: 30,
        ),
        associationId: kind == AdminFieldWriteKind.update ? 90 : null,
      );
      if (kind == AdminFieldWriteKind.update) {
        expect(
          await staged.saveProgress(asset: acquired, progress: progress),
          isA<Success<void>>(),
        );
      }
      await session.activate(owner);
      final activation = session.captureActivation()!;
      final asset = session.state!.assets.single;
      final file = (await staged.resolveAbsolutePath(asset)).getOrNull()!;
      await session.beginFieldWrite(
        AdminFieldWriteIntent(
          kind: kind,
          attemptId: attempt,
          snapshot: a,
          expectedModifiedAt: kind == AdminFieldWriteKind.update ? token : null,
        ),
        activation: activation,
        checkpointAtCapture: session.state!.physicalCheckpoint,
      );
      final b = AdminDraftSnapshot(
        name: 'newer checkpoint B',
        latitudeText: '41,',
      );
      session.setSnapshot(b, activation: activation);
      await session.checkpoint();
      await session.setNavigationIntent(
        activation: activation,
        requestNonce: nextNonce,
      );
      session.setSnapshot(
        b.copyWith(name: 'uncheckpointed C'),
        activation: activation,
      );
      final draftRowId = env.store
          .box<AdminSubmissionDraftEntity>()
          .getAll()
          .single
          .id;
      final stagedRowId = env.store
          .box<AdminSubmissionStagedAssetEntity>()
          .getAll()
          .single
          .id;
      expect(
        await session.settleFieldWriteIntent(
          activation: activation,
          attemptId: attempt,
          kind: kind,
        ),
        isA<Success<void>>(),
      );
      expect(session.state!.current.name, 'uncheckpointed C');
      expect(session.state!.physicalCheckpoint!.snapshot, b);
      expect(
        session.state!.assets.single.progress,
        kind == AdminFieldWriteKind.update ? progress : null,
      );
      env.close();
      final reopened = await openStore(directory: env.directory.path);
      addTearDown(reopened.close);
      final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
      );
      final restoredStaged = AdminSubmissionStagedAssetRepositoryImpl(
        objectBoxI: TestObjectBox(reopened),
        logger: MockLogger(),
        draftRepository: restoredDrafts,
        getSupportDirectory: () async => support,
      );
      final restored = AdminDraftSession(
        draftRepository: restoredDrafts,
        stagedAssetRepository: restoredStaged,
      );
      expect(
        await restored.activateBySession(
          accountId: account,
          sessionId: owner.sessionId,
        ),
        isA<Success<void>>(),
      );
      expect(restored.state!.owner, owner);
      expect(restored.state!.current, b);
      expect(restored.state!.physicalCheckpoint!.fieldWriteIntent, isNull);
      expect(
        restored.state!.physicalCheckpoint!.remoteBaseline,
        kind == AdminFieldWriteKind.update ? baseline : null,
      );
      expect(
        restored.state!.physicalCheckpoint!.navigationIntent!.requestNonce,
        nextNonce,
      );
      expect(
        restored.state!.assets.single.progress,
        kind == AdminFieldWriteKind.update ? progress : null,
      );
      expect(restored.state!.assets.single.relativePath, asset.relativePath);
      expect(
        reopened.box<AdminSubmissionDraftEntity>().getAll().single.id,
        draftRowId,
      );
      expect(
        reopened.box<AdminSubmissionStagedAssetEntity>().getAll().single.id,
        stagedRowId,
      );
      expect(await file.readAsBytes(), [7, 8, 9]);
      if (kind == AdminFieldWriteKind.update) {
        expect(restored.capacityContext, isNull);
      }
    });
  }

  test('closed-store settlement cannot claim removal and reopen permits '
      'exact local retry', () async {
    owner = AdminDraftOwner(accountId: account, submissionId: 7);
    await drafts.saveDraft(
      AdminSubmissionDraft(
        owner: owner,
        snapshot: AdminDraftSnapshot(name: 'server'),
        remoteBaseline: baseline,
      ),
    );
    await session.activate(owner);
    final activation = session.captureActivation()!;
    await session.beginFieldWrite(
      AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.update,
        attemptId: attempt,
        snapshot: AdminDraftSnapshot(name: 'request A'),
        expectedModifiedAt: token,
      ),
      activation: activation,
      checkpointAtCapture: session.state!.physicalCheckpoint,
    );
    final b = AdminDraftSnapshot(name: 'checkpoint B', latitudeText: '-');
    session.setSnapshot(b, activation: activation);
    await session.checkpoint();
    env.close();
    expect(
      await session.settleFieldWriteIntent(
        activation: activation,
        attemptId: attempt,
        kind: AdminFieldWriteKind.update,
      ),
      isA<Error<void>>(),
    );
    expect(
      session.state!.physicalCheckpoint!.fieldWriteIntent!.attemptId,
      attempt,
    );
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final restoredStaged = AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
      draftRepository: restoredDrafts,
      getSupportDirectory: () async => support,
    );
    final restored = AdminDraftSession(
      draftRepository: restoredDrafts,
      stagedAssetRepository: restoredStaged,
    );
    await restored.activate(owner);
    expect(
      restored.state!.physicalCheckpoint!.fieldWriteIntent!.attemptId,
      attempt,
    );
    expect(restored.state!.current, b);
    expect(
      await restored.settleFieldWriteIntent(
        activation: restored.captureActivation()!,
        attemptId: attempt,
        kind: AdminFieldWriteKind.update,
      ),
      isA<Success<void>>(),
    );
    expect(
      (await restoredDrafts.loadDraft(
        accountId: account,
        submissionId: 7,
      )).getOrNull()!.fieldWriteIntent,
      isNull,
    );
    expect(
      (await restoredDrafts.loadDraft(
        accountId: account,
        submissionId: 7,
      )).getOrNull()!.snapshot,
      b,
    );
  });

  test('corrected Create intent reopens under the same UUID with newer B2 '
      'and unchanged private file', () async {
    await session.activate(owner);
    final activation = session.captureActivation()!;
    final a = AdminDraftSnapshot(name: 'rejected request A');
    await session.beginFieldWrite(
      AdminFieldWriteIntent(
        kind: AdminFieldWriteKind.create,
        attemptId: attempt,
        snapshot: a,
      ),
      activation: activation,
      checkpointAtCapture: null,
    );
    final source = await File(
      '${support.path}/correction-source',
    ).writeAsBytes([4, 5, 6]);
    final asset = (await session.acquire(
      source,
      capacity: session.capacityContext,
    )).getOrNull()!;
    final checkpointAtCapture = session.state!.physicalCheckpoint;
    final b2 = AdminDraftSnapshot(name: 'newer durable B2', latitudeText: '-');
    session.setSnapshot(b2, activation: activation);
    await session.checkpoint();
    await session.setNavigationIntent(
      activation: activation,
      requestNonce: nextNonce,
    );
    final correction = AdminFieldWriteIntent(
      kind: AdminFieldWriteKind.create,
      attemptId: nextNonce,
      snapshot: AdminDraftSnapshot(name: 'valid corrected B'),
    );
    final rowId = env.store
        .box<AdminSubmissionDraftEntity>()
        .getAll()
        .single
        .id;
    final descriptorId = env.store
        .box<AdminSubmissionStagedAssetEntity>()
        .getAll()
        .single
        .id;
    expect(
      await session.replaceRejectedCreateIntent(
        activation: activation,
        attemptId: attempt,
        replacement: correction,
        checkpointAtCapture: checkpointAtCapture,
      ),
      isA<Success<void>>(),
    );
    expect(session.state!.owner, owner);
    expect(session.state!.physicalCheckpoint!.snapshot, b2);
    env.close();
    final reopened = await openStore(directory: env.directory.path);
    addTearDown(reopened.close);
    final restoredDrafts = AdminSubmissionDraftRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
    );
    final restoredStaged = AdminSubmissionStagedAssetRepositoryImpl(
      objectBoxI: TestObjectBox(reopened),
      logger: MockLogger(),
      draftRepository: restoredDrafts,
      getSupportDirectory: () async => support,
    );
    final restored = AdminDraftSession(
      draftRepository: restoredDrafts,
      stagedAssetRepository: restoredStaged,
    );
    await restored.activate(owner);
    expect(restored.state!.owner.sessionId, owner.sessionId);
    expect(restored.state!.owner.submissionId, isNull);
    expect(restored.state!.current, b2);
    expect(restored.state!.physicalCheckpoint!.fieldWriteIntent, correction);
    expect(
      restored.state!.physicalCheckpoint!.navigationIntent!.requestNonce,
      nextNonce,
    );
    expect(restored.state!.assets.single.progress, isNull);
    expect(restored.state!.assets.single.relativePath, asset.relativePath);
    expect(
      reopened.box<AdminSubmissionDraftEntity>().getAll().single.id,
      rowId,
    );
    expect(
      reopened.box<AdminSubmissionStagedAssetEntity>().getAll().single.id,
      descriptorId,
    );
    expect(
      await (await restoredStaged.resolveAbsolutePath(
        restored.state!.assets.single,
      )).getOrNull()!.readAsBytes(),
      [4, 5, 6],
    );
  });
}
