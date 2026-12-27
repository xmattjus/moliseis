import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';
import '../../../../support/submission_image_fixtures.dart';
import '../../../../support/test_image_files.dart';

const String _account = AdminEditorSessionHarness.accountA;
const _v1 = '2026-10-27T12:30:00.123456+00:00';
const _v2 = '2026-10-27T12:30:01.123456+00:00';
const _v3 = '2026-10-27T12:30:02.123456+00:00';

void main() {
  late FakeAdminContentSubmissionRepository remote;
  late AdminSubmissionEditorViewModel editor;
  late AdminEditorSession session;
  late ControllableAdminAuth auth;
  late FakeContentSubmissionRepository content;
  late FakeImagePicker picker;
  late List<XFile> selections;
  late TestImageFiles files;
  late int lostDataCalls;

  setUp(() async {
    addTearDown(installCommandTestReporting(MockLogger()));
    remote = FakeAdminContentSubmissionRepository();
    session = AdminEditorSessionHarness().session;
    auth = startAdminEditorAuth();
    content = FakeContentSubmissionRepository();
    selections = [];
    lostDataCalls = 0;
    files = TestImageFiles.create();
    addTearDown(files.dispose);
    picker = FakeImagePicker(
      onPickImage: () async =>
          selections.isEmpty ? null : selections.removeAt(0),
      onRetrieveLostData: () async {
        lostDataCalls++;
        return LostDataResponse.empty();
      },
    );
    editor = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: content,
      imagePicker: picker,
      editorSession: session,
      auth: auth.viewModel,
    );
    addTearDown(editor.dispose);
    await auth.settle();
  });

  Future<void> pick(XFile file) async {
    selections.add(file);
    await settleEditorRequest(
      admitted: editor.requestAddAsset(activation: editor.activation),
    );
  }

  Future<void> openExisting() async {
    expect(
      editor.activate(accountId: _account, submissionId: 1),
      isA<Success<void>>(),
    );
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Original', modifiedAtToken: _v1),
    );
    await settleEditorRequest(
      admitted: editor.requestLoad(activation: editor.activation),
    );
    expect(editor.loadSnapshot.completed, isTrue);
  }

  test('activation and its target are installed in the same turn', () async {
    editor.activate(accountId: _account);
    final first = editor.activation;
    var sourceActive = true;
    final opening = editor.activate(
      accountId: _account,
      submissionId: 7,
      ownerValid: () => sourceActive,
    );
    expect(editor.submissionId, 7);
    expect(editor.activation, isNot(same(first)));
    scheduleMicrotask(() => sourceActive = false);
    expect(opening, isA<Success<void>>());
    expect(editor.isActivationCurrent(first), isFalse);
  });

  for (final ambiguous in [false, true]) {
    test(
      'Keep Local qualifies a separate Save (ambiguous: $ambiguous)',
      () async {
        await openExisting();
        editor.setName('My fields', activation: editor.activation);
        if (ambiguous) {
          remote.updateResult = Result.error(TimeoutException('response lost'));
          await settleEditorRequest(
            admitted: editor.requestSave(activation: editor.activation),
          );
        }
        remote.getByIdResults[1] = Result.success(
          sampleAdminSubmission(name: 'Other fields', modifiedAtToken: _v2),
        );
        await settleEditorRequest(
          admitted: ambiguous
              ? editor.requestSaveReadBack(activation: editor.activation)
              : editor.requestLoad(activation: editor.activation),
        );
        final observation = editor.recoveryObservation!;
        expect(editor.canRequestSave, isFalse);
        final before = remote.updateIds.length;
        await settleEditorRequest(
          admitted: editor.requestReconcile(
            observation,
            acceptRemote: false,
            activation: editor.activation,
          ),
        );
        expect(remote.updateIds, hasLength(before));
        expect(editor.name, 'My fields');
        expect(editor.hasDiscardableWork, isTrue);
        remote.updateResult = Result.success(
          sampleAdminSubmission(name: 'My fields', modifiedAtToken: _v3),
        );
        remote.getByIdResults[1] = remote.updateResult;
        await settleEditorRequest(
          admitted: editor.requestSave(activation: editor.activation),
        );
        expect(remote.updateExpectedModifiedAt.last, _v2);
        expect(remote.updateInputs.last.name, 'My fields');
        expect(editor.saveSnapshot.completed, isTrue);
      },
    );
  }

  test(
    'failed refresh retires the comparison and retry preserves edits',
    () async {
      await openExisting();
      editor.setName('My fields', activation: editor.activation);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'Other fields', modifiedAtToken: _v2),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      final obsolete = editor.recoveryObservation!;
      remote.getByIdResults[1] = Result.error(Exception('offline'));
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      expect(
        editor.requestReconcile(
          obsolete,
          acceptRemote: true,
          activation: editor.activation,
        ),
        isFalse,
      );
      expect(editor.name, 'My fields');
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'New remote', modifiedAtToken: _v3),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      expect(editor.name, 'My fields');
      await settleEditorRequest(
        admitted: editor.requestReconcile(
          editor.recoveryObservation!,
          acceptRemote: true,
          activation: editor.activation,
        ),
      );
      expect(editor.name, 'New remote');
      expect(editor.hasDiscardableWork, isFalse);
      await settleEditorRequest(
        admitted: editor.requestSave(activation: editor.activation),
      );
      expect(remote.updateIds, isEmpty);
    },
  );

  test(
    'lost Create replays the UUID before updating newly submitted fields',
    () async {
      editor.activate(accountId: _account);
      final activation = editor.activation;
      final id = editor.sessionId;
      editor
        ..setName('Create A', activation: activation)
        ..setCity('Campobasso', activation: activation)
        ..setCategory(ContentCategory.history, activation: activation);
      remote.createResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.requestSave(activation: activation),
      );
      editor.setName('Edited B', activation: activation);
      remote.createResult = Result.success(
        sampleAdminSubmission(
          name: 'Create A',
          description: null,
          modifiedAtToken: _v1,
        ),
      );
      final update = Result.success(
        sampleAdminSubmission(
          name: 'Edited B',
          description: null,
          modifiedAtToken: _v2,
        ),
      );
      remote
        ..updateResult = update
        ..getByIdResults[1] = update;
      await settleEditorRequest(
        admitted: editor.requestSave(activation: activation),
      );
      expect(remote.createInputs.map((input) => input.name), [
        'Create A',
        'Create A',
      ]);
      expect(remote.createClientSubmissionIds, [id, id]);
      expect(remote.updateExpectedModifiedAt, [_v1]);
      expect(remote.updateInputs.single.name, 'Edited B');
      expect(editor.saveSnapshot.completed, isTrue);
    },
  );

  test(
    'explicit Create retry leaves later fields and photos unsaved',
    () async {
      editor.activate(accountId: _account);
      final activation = editor.activation;
      editor
        ..setName('Create A', activation: activation)
        ..setCity('Campobasso', activation: activation)
        ..setCategory(ContentCategory.history, activation: activation);
      final first = files.createPng();
      await pick(first);
      remote.createResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.requestSave(activation: activation),
      );

      editor.setName('Edited B', activation: activation);
      final later = files.createPng();
      await pick(later);
      const uploaded = SubmissionAsset(
        secureUrl: 'https://example.test/first.jpg',
        width: 1,
        height: 1,
      );
      const associated = AdminSubmissionAsset(
        id: 1,
        url: 'https://example.test/first.jpg',
        width: 1,
        height: 1,
      );
      content.uploadImageTaskResults.add(
        FakeImageUploadTask.completed(const Result.success(uploaded)),
      );
      remote
        ..addAssetResult = const Result.success(associated)
        ..createResult = Result.success(
          sampleAdminSubmission(
            name: 'Create A',
            description: null,
            modifiedAtToken: _v1,
          ),
        );
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Create A',
          description: null,
          modifiedAtToken: _v1,
          assets: const [associated],
        ),
      );
      await settleEditorRequest(
        admitted: editor.requestSave(
          activation: activation,
          resumeCaptured: true,
        ),
      );
      expect(editor.savePhase, AdminSavePhase.completed);
      expect(editor.name, 'Edited B');
      expect(editor.hasDiscardableWork, isTrue);
      expect(content.uploadedImages.single.path, first.path);
      expect(remote.addAssetCalls, [(1, uploaded)]);
      expect(remote.updateIds, isEmpty);
      final remaining = await editor.selectedAssetFile(
        editor.selectedAssets.single,
      );
      expect(remaining.getOrNull()?.path, later.path);
    },
  );

  test(
    'equal fields at the captured version leave an ambiguous Update unresolved',
    () async {
      await openExisting();
      editor.setName('Admitted', activation: editor.activation);
      remote.updateResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.requestSave(activation: editor.activation),
      );
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'Admitted', modifiedAtToken: _v1),
      );
      await settleEditorRequest(
        admitted: editor.requestSaveReadBack(activation: editor.activation),
      );
      expect(editor.savePhase, AdminSavePhase.unknownOutcome);
      expect(editor.canRequestSave, isFalse);
      expect(editor.canResumeCapturedSave, isTrue);
      expect(remote.updateExpectedModifiedAt, [_v1]);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Final',
          modifiedAtToken: _v2,
          status: AdminSubmissionStatus.accepted,
        ),
      );
      await settleEditorRequest(
        admitted: editor.requestSaveReadBack(activation: editor.activation),
      );
      expect(editor.canRequestSave, isFalse);
      expect(editor.canResumeCapturedSave, isFalse);
      expect(editor.name, 'Admitted');
      expect(editor.recoveryState, AdminEditorRecoveryState.finalized);
      expect(remote.updateExpectedModifiedAt, [_v1]);
    },
  );

  test(
    'Admin accepts the fifth unique live image and the exact size boundary',
    () async {
      editor.activate(accountId: _account);
      final first = files.createPng();
      await pick(first);
      await pick(first);
      expect(editor.selectedAssets, hasLength(1));
      expect(
        (await editor.selectedAssetFile(
          editor.selectedAssets.single,
        )).getOrNull()?.path,
        first.path,
      );
      final exact = files.createPng();
      await pick(
        XFile.fromData(
          await exact.readAsBytes(),
          path: exact.path,
          length: kCloudinaryMaxUploadBytes,
        ),
      );
      expect(editor.selectedAssets, hasLength(2));
      await pick(
        XFile.fromData(Uint8List(1), length: kCloudinaryMaxUploadBytes + 1),
      );
      expect(editor.addAssetSnapshot.hasFailure, isTrue);
      expect(editor.selectedAssets, hasLength(2));
      final more = List.generate(3, (_) => files.createPng());
      for (final image in more) {
        await pick(image);
      }
      expect(editor.selectedAssets, hasLength(5));
      final paths = [
        for (final asset in editor.selectedAssets)
          (await editor.selectedAssetFile(asset)).getOrNull()?.path,
      ];
      expect(paths, [first.path, exact.path, ...more.map((file) => file.path)]);
      final invocations = picker.pickMultiImageLimits.length;
      await pick(files.createPng());
      expect(picker.pickMultiImageLimits, hasLength(invocations));
      expect(content.uploadedImages, isEmpty);
      expect(lostDataCalls, 0);
    },
  );

  test(
    'new Admin accepts the first eligible files in a picker batch',
    () async {
      final oversized = XFile.fromData(
        Uint8List(1),
        path: '/test/oversized.jpg',
        length: kCloudinaryMaxUploadBytes + 1,
      );
      final accepted = List.generate(5, (_) => files.createPng());
      final extra = files.createPng();
      final batchPicker = FakeImagePicker(
        onPickMultiImage: () async => [
          oversized,
          accepted.first,
          accepted.first,
          ...accepted.skip(1),
          extra,
        ],
      );
      final batchEditor = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: content,
        imagePicker: batchPicker,
        editorSession: AdminEditorSessionHarness().session,
        auth: auth.viewModel,
      );
      addTearDown(batchEditor.dispose);
      batchEditor.activate(accountId: _account);
      await settleEditorRequest(
        admitted: batchEditor.requestAddAsset(
          activation: batchEditor.activation,
        ),
      );
      final resolved = await Future.wait(
        batchEditor.selectedAssets.map(batchEditor.selectedAssetFile),
      );
      expect(resolved.map((result) => result.getOrNull()?.path), [
        for (final image in accepted) image.path,
      ]);
      expect(batchPicker.pickMultiImageLimits, [5]);
      expect(content.uploadedImages, isEmpty);
    },
  );

  test(
    'existing capacity must be current and a new target starts at zero',
    () async {
      editor.activate(accountId: _account, submissionId: 1);
      await pick(files.createPng());
      expect(picker.pickImageSources, isEmpty);
      selections.clear();
      final associated = [
        for (var index = 1; index <= 4; index++)
          AdminSubmissionAsset(
            id: index,
            url: 'https://example.test/$index.jpg',
            width: 1,
            height: 1,
          ),
      ];
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(modifiedAtToken: _v1, assets: associated),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      remote.getByIdResults[1] = Result.error(Exception('offline'));
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      await pick(files.createPng());
      expect(picker.pickImageSources, isEmpty);
      selections.clear();
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(modifiedAtToken: _v1, assets: associated),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      remote.addAssetResult = const Result.success(
        AdminSubmissionAsset(
          id: 5,
          url: 'https://example.test/fifth.jpg',
          width: 1,
          height: 1,
        ),
      );
      final fifth = files.createPng();
      await pick(fifth);
      expect(content.uploadedImages.single.path, fifth.path);
      expect(remote.addAssetCalls, hasLength(1));
      expect(editor.imageCount, 5);
      expect(editor.assets, hasLength(5));
      expect(editor.activate(accountId: _account), isA<Success<void>>());
      expect(editor.imageCount, 0);
      await pick(files.createPng());
      expect(editor.selectedAssets, hasLength(1));
      expect(content.uploadedImages, hasLength(1));
      expect(lostDataCalls, 0);
    },
  );

  for (final secondUploadFails in [false, true]) {
    test(
      'retry skips the first photo (upload fails: $secondUploadFails)',
      () async {
        editor.activate(accountId: _account);
        final activation = editor.activation;
        editor
          ..setName('Create A', activation: activation)
          ..setCity('Campobasso', activation: activation)
          ..setCategory(ContentCategory.history, activation: activation);
        final first = files.createPng();
        final second = files.createPng();
        await pick(first);
        await pick(second);
        const firstUpload = SubmissionAsset(
          secureUrl: 'https://example.test/1.jpg',
          width: 1,
          height: 1,
        );
        const secondUpload = SubmissionAsset(
          secureUrl: 'https://example.test/2.jpg',
          width: 1,
          height: 1,
        );
        content.uploadImageTaskResults.addAll([
          FakeImageUploadTask.completed(const Result.success(firstUpload)),
          if (secondUploadFails)
            FakeImageUploadTask.completed(
              Result.error(TimeoutException('upload timed out')),
            ),
          FakeImageUploadTask.completed(const Result.success(secondUpload)),
        ]);
        const firstAssociation = AdminSubmissionAsset(
          id: 1,
          url: 'https://example.test/1.jpg',
          width: 1,
          height: 1,
        );
        const secondAssociation = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.test/2.jpg',
          width: 1,
          height: 1,
        );
        final firstAck = Completer<Result<AdminSubmissionAsset>>();
        final secondAck = Completer<Result<AdminSubmissionAsset>>();
        remote
          ..pendingAddAsset = firstAck
          ..createResult = Result.success(
            sampleAdminSubmission(
              name: 'Create A',
              description: null,
              modifiedAtToken: _v1,
            ),
          );
        expect(editor.requestSave(activation: activation), isTrue);
        await _until(() => remote.addAssetCalls.length == 1);
        expect(editor.assets, isEmpty);
        expect(editor.selectedAssets.first.progress?.upload, firstUpload);
        expect(editor.selectedAssets.first.progress?.associationId, isNull);
        remote.pendingAddAsset = secondAck;
        firstAck.complete(const Result.success(firstAssociation));
        if (!secondUploadFails) {
          await _until(() => remote.addAssetCalls.length == 2);
          secondAck.complete(
            Result.error(TimeoutException('association response lost')),
          );
        }
        await _until(() => !editor.isSaveRunning);
        expect(editor.assets.single.id, firstAssociation.id);
        expect(
          editor.selectedAssets.single.progress?.upload,
          secondUploadFails ? isNull : secondUpload,
        );
        expect(editor.selectedAssets.single.progress?.associationId, isNull);

        remote
          ..pendingAddAsset = null
          ..addAssetResult = const Result.success(secondAssociation)
          ..getByIdResults[1] = Result.success(
            sampleAdminSubmission(
              name: 'Create A',
              description: null,
              modifiedAtToken: _v1,
              assets: const [firstAssociation, secondAssociation],
            ),
          );
        await settleEditorRequest(
          admitted: editor.requestSave(activation: editor.activation),
        );
        expect(remote.addAssetCalls, [
          (1, firstUpload),
          if (!secondUploadFails) (1, secondUpload),
          (1, secondUpload),
        ]);
        expect(content.uploadedImages.map((file) => file.path), [
          first.path,
          if (secondUploadFails) second.path,
          second.path,
        ]);
        expect(remote.createInputs, hasLength(1));
        expect(remote.updateIds, isEmpty);
        expect(editor.selectedAssets, isEmpty);
        expect(editor.assets.map((asset) => asset.id), [1, 2]);
      },
    );
  }

  for (final outcome in ['image', 'cancel', 'error']) {
    test('resume before $outcome keeps the live picker callback', () async {
      final reply = Completer<List<XFile>>();
      final resumed = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: content,
        imagePicker: FakeImagePicker(onPickMultiImage: () => reply.future),
        editorSession: AdminEditorSessionHarness().session,
        auth: auth.viewModel,
      );
      addTearDown(resumed.dispose);
      resumed.activate(accountId: _account);
      final activation = resumed.activation;
      expect(resumed.requestAddAsset(activation: activation), isTrue);
      await _until(() => resumed.pickerWaiting);
      TestWidgetsFlutterBinding.ensureInitialized()
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(resumed.pickerWaiting, isTrue);
      if (outcome == 'error') {
        reply.completeError(Exception('native picker error'));
      } else {
        reply.complete([if (outcome == 'image') files.createPng()]);
      }
      await _until(() => !resumed.pickerWaiting && resumed.canRequestAddAsset);
      expect(resumed.activation, same(activation));
      expect(resumed.selectedAssets, hasLength(outcome == 'image' ? 1 : 0));
      expect(resumed.addAssetSnapshot.hasFailure, outcome == 'error');
      expect(content.uploadedImages, isEmpty);
      expect(remote.addAssetCalls, isEmpty);
    });
  }

  test('logout retires the editor while an entered Update settles', () async {
    final account = auth.viewModel.authority!.accountId;
    editor.activate(accountId: account, submissionId: 1);
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Original', modifiedAtToken: _v1),
    );
    await settleEditorRequest(
      admitted: editor.requestLoad(activation: editor.activation),
    );
    final activation = editor.activation;
    editor.setName('Unsaved edit', activation: activation);
    final updating = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = updating;
    expect(editor.requestSave(activation: activation), isTrue);
    await _until(() => remote.updateIds.length == 1);
    expect(auth.viewModel.requestLogout(), isTrue);
    await _until(() => editor.activation == null);
    expect(editor.isActivationCurrent(activation), isFalse);
    updating.complete(
      Result.success(
        sampleAdminSubmission(name: 'Unsaved edit', modifiedAtToken: _v2),
      ),
    );
    await _until(() => !editor.isSaveRunning);
    expect(editor.name, isNull);
    expect(editor.selectedAssets, isEmpty);
    expect(remote.updateIds, [1]);
    expect(remote.addAssetCalls, isEmpty);
  });

  group('server copies', () {
    Future<List<XFile>> openCreateWithPhotos(int count) async {
      editor.activate(accountId: _account);
      final activation = editor.activation;
      editor
        ..setName('Create A', activation: activation)
        ..setCity('Campobasso', activation: activation)
        ..setCategory(ContentCategory.history, activation: activation);
      final photos = [for (var i = 0; i < count; i++) files.createPng()];
      for (final photo in photos) {
        await pick(photo);
      }
      remote.createResult = Result.success(
        sampleAdminSubmission(
          name: 'Create A',
          description: null,
          modifiedAtToken: _v1,
        ),
      );
      return photos;
    }

    void readBack(List<AdminSubmissionAsset> assets) =>
        remote.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            name: 'Create A',
            description: null,
            modifiedAtToken: _v1,
            assets: assets,
          ),
        );

    void queueUploads(List<SubmissionAsset> uploads) =>
        content.uploadImageTaskResults.addAll([
          for (final upload in uploads)
            FakeImageUploadTask.completed(Result.success(upload)),
        ]);

    Future<void> save() => settleEditorRequest(
      admitted: editor.requestSave(activation: editor.activation),
    );

    test('a confirmed copy is not uploaded or associated again', () async {
      await openCreateWithPhotos(1);
      queueUploads([submissionUpload(1)]);
      remote.addAssetResult = Result.success(submissionCopy(1));
      remote.getByIdResults[1] = Result.error(Exception('offline'));
      await save();
      expect(editor.savePhase, AdminSavePhase.partialFailure);
      expect(editor.assets, [submissionCopy(1)]);

      readBack([submissionCopy(1)]);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      await save();
      expect(content.uploadedImages, hasLength(1));
      expect(remote.addAssetCalls, [(1, submissionUpload(1))]);
      expect(editor.assets, [submissionCopy(1)]);
      expect(editor.selectedAssets, isEmpty);
    });

    for (final observed in [true, false]) {
      test('a kept association follows later lists ($observed)', () async {
        editor.activate(accountId: _account, submissionId: 1);
        remote.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            modifiedAtToken: _v1,
            assets: [if (observed) submissionCopy(1) else submissionCopy(2)],
          ),
        );
        await settleEditorRequest(
          admitted: editor.requestLoad(activation: editor.activation),
        );
        final activation = session.captureActivation()!;
        final asset = session
            .acquire(
              File(files.createPng().path),
              capacity: session.capacityContext,
              activation: activation,
              digest: 'a' * 40,
            )
            .getOrNull()!;
        session.saveAssetProgress(
          asset,
          AdminSelectedAssetProgress(
            upload: submissionUpload(1),
            association: submissionCopy(1),
          ),
          activation: activation,
        );
        expect(
          editor.isSelectedAssociationUnavailable(editor.selectedAssets.single),
          !observed,
        );
        remote.updateResult = remote.getByIdResults[1]!;
        await save();
        expect(
          editor.savePhase,
          observed ? AdminSavePhase.completed : AdminSavePhase.conflict,
        );
        expect(content.uploadedImages, isEmpty);
        expect(remote.addAssetCalls, isEmpty);
      });
    }

    test('an unavailable upload is uploaded again, alone and once', () async {
      final photos = await openCreateWithPhotos(3);
      queueUploads([
        submissionUpload(1),
        submissionUpload(2),
        submissionUpload(22),
        submissionUpload(3),
      ]);
      remote.addAssetResults.addAll([
        Result.success(submissionCopy(1)),
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        Result.success(submissionCopy(2)),
        Result.success(submissionCopy(3)),
      ]);
      readBack([submissionCopy(1), submissionCopy(2), submissionCopy(3)]);
      await save();
      expect(editor.savePhase, AdminSavePhase.completed);
      expect(content.uploadedImages.map((file) => file.path), [
        photos[0].path,
        photos[1].path,
        photos[1].path,
        photos[2].path,
      ]);
      expect(remote.addAssetCalls, [
        (1, submissionUpload(1)),
        (1, submissionUpload(2)),
        (1, submissionUpload(22)),
        (1, submissionUpload(3)),
      ]);
      expect(editor.assets, [
        submissionCopy(1),
        submissionCopy(2),
        submissionCopy(3),
      ]);
      expect(remote.createInputs, hasLength(1));
    });

    test('a second refusal stops the Save and keeps the file', () async {
      final photos = await openCreateWithPhotos(1);
      queueUploads([submissionUpload(1), submissionUpload(2)]);
      remote.addAssetResults.addAll([
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
      ]);
      await save();
      expect(editor.savePhase, AdminSavePhase.partialFailure);
      expect(editor.saveSnapshot.hasFailure, isTrue);
      expect(content.uploadedImages, hasLength(2));
      expect(remote.addAssetCalls, hasLength(2));
      final kept = await editor.selectedAssetFile(editor.selectedAssets.single);
      expect(kept.getOrNull()!.path, photos.single.path);

      // The next Save has its own single re-upload.
      queueUploads([submissionUpload(3)]);
      remote.addAssetResults.addAll([
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        Result.success(submissionCopy(1)),
      ]);
      readBack([submissionCopy(1)]);
      await save();
      expect(editor.savePhase, AdminSavePhase.completed);
      expect(content.uploadedImages, hasLength(3));
      expect(remote.addAssetCalls.last, (1, submissionUpload(3)));
      expect(editor.assets, [submissionCopy(1)]);
    });

    test('an uncertain copy keeps the receipt for the next Save', () async {
      await openCreateWithPhotos(1);
      queueUploads([submissionUpload(1)]);
      remote.addAssetResults.add(
        refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
      );
      await save();
      expect(editor.savePhase, AdminSavePhase.partialFailure);
      expect(
        editor.selectedAssets.single.progress?.upload,
        submissionUpload(1),
      );
      expect(content.uploadedImages, hasLength(1));

      remote.addAssetResults.add(Result.success(submissionCopy(1)));
      readBack([submissionCopy(1)]);
      await save();
      expect(editor.savePhase, AdminSavePhase.completed);
      expect(content.uploadedImages, hasLength(1));
      expect(remote.addAssetCalls, [
        (1, submissionUpload(1)),
        (1, submissionUpload(1)),
      ]);
    });

    for (final duringUpload in [false, true]) {
      for (final revokedBy in ['logout', 'disposal']) {
        test(
          '$revokedBy ends the recovery (during upload: $duringUpload)',
          () async {
            await openCreateWithPhotos(1);
            queueUploads([submissionUpload(1)]);
            final again = FakeImageUploadTask.pending();
            content.uploadImageTaskResults.add(again);
            final refusal = Completer<Result<AdminSubmissionAsset>>();
            remote.pendingAddAsset = refusal;
            final activation = editor.activation;
            expect(editor.requestSave(activation: activation), isTrue);
            await _until(() => remote.addAssetCalls.length == 1);
            Future<void> retire() async {
              if (revokedBy == 'logout') {
                expect(auth.viewModel.requestLogout(), isTrue);
                await _until(() => editor.activation == null);
              } else {
                editor.dispose();
              }
            }

            if (!duringUpload) await retire();
            refusal.complete(refusedAssociation(409, 'ASSET_UNAVAILABLE'));
            if (duringUpload) {
              await _until(() => content.uploadedImages.length == 2);
              await retire();
              again.complete(Result.success(submissionUpload(2)));
            }
            await pumpEventQueue();
            expect(content.uploadedImages, hasLength(duringUpload ? 2 : 1));
            expect(remote.addAssetCalls, hasLength(1));
            expect(session.state, isNull);
          },
        );
      }
    }

    test('a refused upload format associates nothing in either flow', () async {
      final refused = FakeImageUploadTask.completed(
        Result.error(Exception('UploadHttpException(400)')),
      );
      await openCreateWithPhotos(1);
      content.uploadImageTaskResult = refused;
      await save();
      expect(editor.savePhase, AdminSavePhase.partialFailure);
      expect(editor.selectedAssets.single.progress, isNull);
      expect(remote.addAssetCalls, isEmpty);

      await settleEditorRequest(
        admitted: editor.requestRemoveSelectedAsset(
          editor.selectedAssets.single,
          activation: editor.activation,
        ),
      );
      readBack([]);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      await pick(files.createPng());
      expect(editor.addAssetSnapshot.hasFailure, isTrue);
      expect(content.uploadedImages, hasLength(2));
      expect(remote.addAssetCalls, isEmpty);
      expect(editor.assets, isEmpty);
    });

    for (final (status, code) in [
      (409, 'ASSET_UNAVAILABLE'),
      (503, 'ASSET_COPY_UNAVAILABLE'),
    ]) {
      test('addAsset reports $code without uploading again', () async {
        await openExisting();
        queueUploads([submissionUpload(1), submissionUpload(2)]);
        remote.addAssetResults.addAll([
          refusedAssociation(status, code),
          Result.success(submissionCopy(1)),
        ]);
        await pick(files.createPng());
        expect(
          (editor.addAssetSnapshot.data! as Error<void>).error,
          isA<AdminContentSubmissionApiException>().having(
            (error) => error.code,
            'code',
            code,
          ),
        );
        expect(content.uploadedImages, hasLength(1));
        expect(remote.addAssetCalls, hasLength(1));
        expect(editor.assets, isEmpty);

        await pick(files.createPng());
        expect(editor.assets, [submissionCopy(1)]);
      });
    }
  });
}

Future<void> _until(bool Function() condition) async {
  for (var turn = 0; turn < 40 && !condition(); turn++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}
