import 'dart:async';
import 'dart:io' show File;
import 'dart:typed_data';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/admin_server_copy_harness.dart';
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
      admitted: editor.photos.requestAdd(activation: editor.activation),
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
    expect(editor.operations.load.snapshot.completed, isTrue);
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
        editor.fields.setName('My fields', activation: editor.activation);
        if (ambiguous) {
          remote.updateResult = Result.error(TimeoutException('response lost'));
          await settleEditorRequest(
            admitted: editor.save.request(activation: editor.activation),
          );
        }
        remote.getByIdResults[1] = Result.success(
          sampleAdminSubmission(name: 'Other fields', modifiedAtToken: _v2),
        );
        await settleEditorRequest(
          admitted: ambiguous
              ? editor.save.requestReadBack(activation: editor.activation)
              : editor.requestLoad(activation: editor.activation),
        );
        final observation = editor.block!.comparison!;
        expect(editor.save.canRequest, isFalse);
        final before = remote.updateIds.length;
        await settleEditorRequest(
          admitted: editor.requestReconcile(
            observation,
            acceptRemote: false,
            activation: editor.activation,
          ),
        );
        expect(remote.updateIds, hasLength(before));
        expect(editor.fields.name, 'My fields');
        expect(editor.hasDiscardableWork, isTrue);
        remote.updateResult = Result.success(
          sampleAdminSubmission(name: 'My fields', modifiedAtToken: _v3),
        );
        remote.getByIdResults[1] = remote.updateResult;
        await settleEditorRequest(
          admitted: editor.save.request(activation: editor.activation),
        );
        expect(remote.updateExpectedModifiedAt.last, _v2);
        expect(remote.updateInputs.last.name, 'My fields');
        expect(editor.operations.save.snapshot.completed, isTrue);
      },
    );
  }

  test(
    'failed refresh retires the comparison and retry preserves edits',
    () async {
      await openExisting();
      editor.fields.setName('My fields', activation: editor.activation);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'Other fields', modifiedAtToken: _v2),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      final obsolete = editor.block!.comparison!;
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
      expect(editor.fields.name, 'My fields');
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'New remote', modifiedAtToken: _v3),
      );
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      expect(editor.fields.name, 'My fields');
      await settleEditorRequest(
        admitted: editor.requestReconcile(
          editor.block!.comparison!,
          acceptRemote: true,
          activation: editor.activation,
        ),
      );
      expect(editor.fields.name, 'New remote');
      expect(editor.hasDiscardableWork, isFalse);
      await settleEditorRequest(
        admitted: editor.save.request(activation: editor.activation),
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
        ..fields.setName('Create A', activation: activation)
        ..fields.setCity('Campobasso', activation: activation)
        ..fields.setCategory(ContentCategory.history, activation: activation);
      remote.createResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.save.request(activation: activation),
      );
      editor.fields.setName('Edited B', activation: activation);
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
        admitted: editor.save.request(activation: activation),
      );
      expect(remote.createInputs.map((input) => input.name), [
        'Create A',
        'Create A',
      ]);
      expect(remote.createClientSubmissionIds, [id, id]);
      expect(remote.updateExpectedModifiedAt, [_v1]);
      expect(remote.updateInputs.single.name, 'Edited B');
      expect(editor.operations.save.snapshot.completed, isTrue);
    },
  );

  test(
    'explicit Create retry leaves later fields and photos unsaved',
    () async {
      editor.activate(accountId: _account);
      final activation = editor.activation;
      editor
        ..fields.setName('Create A', activation: activation)
        ..fields.setCity('Campobasso', activation: activation)
        ..fields.setCategory(ContentCategory.history, activation: activation);
      final first = files.createPng();
      await pick(first);
      remote.createResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.save.request(activation: activation),
      );

      editor.fields.setName('Edited B', activation: activation);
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
        admitted: editor.save.request(
          activation: activation,
          resumeCaptured: true,
        ),
      );
      expect(editor.save.progress, AdminSaveProgress.completed);
      expect(editor.fields.name, 'Edited B');
      expect(editor.hasDiscardableWork, isTrue);
      expect(content.uploadedImages.single.path, first.path);
      expect(remote.addAssetCalls, [(1, uploaded)]);
      expect(remote.updateIds, isEmpty);
      final remaining = await editor.photos.selectedFile(
        editor.photos.selected.single,
      );
      expect(remaining.getOrNull()?.path, later.path);
    },
  );

  test(
    'equal fields at the captured version leave an ambiguous Update unresolved',
    () async {
      await openExisting();
      editor.fields.setName('Admitted', activation: editor.activation);
      remote.updateResult = Result.error(TimeoutException('response lost'));
      await settleEditorRequest(
        admitted: editor.save.request(activation: editor.activation),
      );
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(name: 'Admitted', modifiedAtToken: _v1),
      );
      await settleEditorRequest(
        admitted: editor.save.requestReadBack(activation: editor.activation),
      );
      expect(editor.block, isA<AdminEditorUnknownOutcome>());
      expect(editor.save.canRequest, isFalse);
      expect(editor.save.canResume, isTrue);
      expect(remote.updateExpectedModifiedAt, [_v1]);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Final',
          modifiedAtToken: _v2,
          status: AdminSubmissionStatus.accepted,
        ),
      );
      await settleEditorRequest(
        admitted: editor.save.requestReadBack(activation: editor.activation),
      );
      expect(editor.save.canRequest, isFalse);
      expect(editor.save.canResume, isFalse);
      expect(editor.fields.name, 'Admitted');
      expect(editor.block, isA<AdminEditorRemoteFinal>());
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
      expect(editor.photos.selected, hasLength(1));
      expect(
        (await editor.photos.selectedFile(
          editor.photos.selected.single,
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
      expect(editor.photos.selected, hasLength(2));
      await pick(
        XFile.fromData(Uint8List(1), length: kCloudinaryMaxUploadBytes + 1),
      );
      expect(editor.operations.addAsset.snapshot.hasFailure, isTrue);
      expect(editor.photos.selected, hasLength(2));
      final more = List.generate(3, (_) => files.createPng());
      for (final image in more) {
        await pick(image);
      }
      expect(editor.photos.selected, hasLength(5));
      final paths = [
        for (final asset in editor.photos.selected)
          (await editor.photos.selectedFile(asset)).getOrNull()?.path,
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
        admitted: batchEditor.photos.requestAdd(
          activation: batchEditor.activation,
        ),
      );
      final resolved = await Future.wait(
        batchEditor.photos.selected.map(batchEditor.photos.selectedFile),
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
      expect(editor.photos.count, 5);
      expect(editor.photos.remote, hasLength(5));
      expect(editor.activate(accountId: _account), isA<Success<void>>());
      expect(editor.photos.count, 0);
      await pick(files.createPng());
      expect(editor.photos.selected, hasLength(1));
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
          ..fields.setName('Create A', activation: activation)
          ..fields.setCity('Campobasso', activation: activation)
          ..fields.setCategory(ContentCategory.history, activation: activation);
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
        expect(editor.save.request(activation: activation), isTrue);
        await _until(() => remote.addAssetCalls.length == 1);
        expect(editor.photos.remote, isEmpty);
        expect(editor.photos.selected.first.progress?.upload, firstUpload);
        expect(editor.photos.selected.first.progress?.associationId, isNull);
        remote.pendingAddAsset = secondAck;
        firstAck.complete(const Result.success(firstAssociation));
        if (!secondUploadFails) {
          await _until(() => remote.addAssetCalls.length == 2);
          secondAck.complete(
            Result.error(TimeoutException('association response lost')),
          );
        }
        await _until(() => !editor.operations.save.isRunning);
        expect(editor.photos.remote.single.id, firstAssociation.id);
        expect(
          editor.photos.selected.single.progress?.upload,
          secondUploadFails ? isNull : secondUpload,
        );
        expect(editor.photos.selected.single.progress?.associationId, isNull);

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
          admitted: editor.save.request(activation: editor.activation),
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
        expect(editor.photos.selected, isEmpty);
        expect(editor.photos.remote.map((asset) => asset.id), [1, 2]);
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
      expect(resumed.photos.requestAdd(activation: activation), isTrue);
      await _until(() => resumed.photos.pickerWaiting);
      TestWidgetsFlutterBinding.ensureInitialized()
        ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
        ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      expect(resumed.photos.pickerWaiting, isTrue);
      if (outcome == 'error') {
        reply.completeError(Exception('native picker error'));
      } else {
        reply.complete([if (outcome == 'image') files.createPng()]);
      }
      await _until(
        () => !resumed.photos.pickerWaiting && resumed.operations.canAdmit,
      );
      expect(resumed.activation, same(activation));
      expect(resumed.photos.selected, hasLength(outcome == 'image' ? 1 : 0));
      expect(
        resumed.operations.addAsset.snapshot.hasFailure,
        outcome == 'error',
      );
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
    editor.fields.setName('Unsaved edit', activation: activation);
    final updating = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = updating;
    expect(editor.save.request(activation: activation), isTrue);
    await _until(() => remote.updateIds.length == 1);
    expect(auth.viewModel.requestLogout(), isTrue);
    await _until(() => editor.activation == null);
    expect(editor.isActivationCurrent(activation), isFalse);
    updating.complete(
      Result.success(
        sampleAdminSubmission(name: 'Unsaved edit', modifiedAtToken: _v2),
      ),
    );
    await _until(() => !editor.operations.save.isRunning);
    expect(editor.fields.name, isNull);
    expect(editor.photos.selected, isEmpty);
    expect(remote.updateIds, [1]);
    expect(remote.addAssetCalls, isEmpty);
  });

  group('server copies', () {
    late AdminServerCopyHarness copies;

    setUp(
      () => copies = AdminServerCopyHarness(
        editor: editor,
        remote: remote,
        content: content,
        pick: pick,
        accountId: _account,
        modifiedAtToken: _v1,
      ),
    );

    test('a confirmed copy is not uploaded or associated again', () async {
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      remote.addAssetResult = Result.success(submissionCopy(1));
      remote.getByIdResults[1] = Result.error(Exception('offline'));
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.partial);
      expect(editor.photos.remote, [submissionCopy(1)]);

      copies.readBack([submissionCopy(1)]);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      await copies.save();
      expect(content.uploadedImages, hasLength(1));
      expect(remote.addAssetCalls, [(1, submissionUpload(1))]);
      expect(editor.photos.remote, [submissionCopy(1)]);
      expect(editor.photos.selected, isEmpty);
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
          editor.photos.isAssociationMissing(editor.photos.selected.single),
          !observed,
        );
        remote.updateResult = remote.getByIdResults[1]!;
        await copies.save();
        expect(
          editor.save.progress,
          observed ? AdminSaveProgress.completed : AdminSaveProgress.partial,
        );
        expect(
          editor.block,
          observed ? isNull : isA<AdminEditorRemoteChanged>(),
        );
        expect(content.uploadedImages, isEmpty);
        expect(remote.addAssetCalls, isEmpty);
      });
    }

    test('an unavailable upload is uploaded again, alone and once', () async {
      final photos = [for (var i = 0; i < 3; i++) files.createPng()];
      await copies.openCreateWithPhotos(photos);
      copies.queueUploads([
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
      copies.readBack([
        submissionCopy(1),
        submissionCopy(2),
        submissionCopy(3),
      ]);
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.completed);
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
      expect(editor.photos.remote, [
        submissionCopy(1),
        submissionCopy(2),
        submissionCopy(3),
      ]);
      expect(remote.createInputs, hasLength(1));
    });

    test('a second refusal stops the Save and keeps the file', () async {
      final photos = [files.createPng()];
      await copies.openCreateWithPhotos(photos);
      copies.queueUploads([submissionUpload(1), submissionUpload(2)]);
      remote.addAssetResults.addAll([
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
      ]);
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.partial);
      expect(editor.operations.save.snapshot.hasFailure, isTrue);
      expect(content.uploadedImages, hasLength(2));
      expect(remote.addAssetCalls, hasLength(2));
      final kept = await editor.photos.selectedFile(
        editor.photos.selected.single,
      );
      expect(kept.getOrNull()!.path, photos.single.path);

      // The next Save has its own single re-upload.
      copies.queueUploads([submissionUpload(3)]);
      remote.addAssetResults.addAll([
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        Result.success(submissionCopy(1)),
      ]);
      copies.readBack([submissionCopy(1)]);
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.completed);
      expect(content.uploadedImages, hasLength(3));
      expect(remote.addAssetCalls.last, (1, submissionUpload(3)));
      expect(editor.photos.remote, [submissionCopy(1)]);
    });

    test('an uncertain copy keeps the receipt for the next Save', () async {
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      remote.addAssetResults.add(
        refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
      );
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.partial);
      expect(
        editor.photos.selected.single.progress?.upload,
        submissionUpload(1),
      );
      expect(content.uploadedImages, hasLength(1));

      remote.addAssetResults.add(Result.success(submissionCopy(1)));
      copies.readBack([submissionCopy(1)]);
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.completed);
      expect(content.uploadedImages, hasLength(1));
      expect(remote.addAssetCalls, [
        (1, submissionUpload(1)),
        (1, submissionUpload(1)),
      ]);
    });

    AdminSubmission remoteB([List<AdminSubmissionAsset> assets = const []]) =>
        sampleAdminSubmission(
          name: 'Remote B',
          description: null,
          modifiedAtToken: _v2,
          assets: assets,
        );

    Future<void> reload() => settleEditorRequest(
      admitted: editor.requestLoad(activation: editor.activation),
    );

    Future<void> resume() => settleEditorRequest(
      admitted: editor.save.request(
        activation: editor.activation,
        resumeCaptured: true,
      ),
    );

    Future<void> choose({required bool acceptRemote}) => settleEditorRequest(
      admitted: editor.requestReconcile(
        editor.block!.comparison!,
        acceptRemote: acceptRemote,
        activation: editor.activation,
      ),
    );

    /// Saves fields A. Their photo is uploaded, but not associated yet.
    Future<void> savePartly() async {
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      remote.addAssetResults.add(
        refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
      );
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.partial);
      expect(editor.save.canResume, isTrue);
    }

    for (final (label, before, acceptRemote, after, shown) in [
      ('remote fields are chosen', 'Mine', true, null, 'Remote B'),
      ('local fields are kept', 'Mine', false, null, 'Mine'),
      ('a reload needs no choice', null, null, null, 'Remote B'),
      ('a reload is edited again', null, null, 'Later', 'Later'),
      ('a kept choice is edited again', 'Mine', false, 'Later', 'Later'),
    ]) {
      test('a resumed Save sends only its photo after $label', () async {
        await savePartly();
        if (before != null) {
          editor.fields.setName(before, activation: editor.activation);
        }
        remote.getByIdResults[1] = Result.success(remoteB());
        await reload();
        if (acceptRemote != null) await choose(acceptRemote: acceptRemote);
        if (after != null) {
          editor.fields.setName(after, activation: editor.activation);
        }
        expect(editor.block, isNull);
        expect(remote.addAssetCalls, hasLength(1));
        expect(editor.save.canResume, isTrue);

        remote.addAssetResults.add(Result.success(submissionCopy(1)));
        remote.getByIdResults[1] = Result.success(remoteB([submissionCopy(1)]));
        await resume();
        expect(remote.updateInputs.map((input) => input.name), isEmpty);
        expect(remote.updateExpectedModifiedAt, isEmpty);
        expect(remote.createInputs, hasLength(1));
        // The receipt survives, so the image is not uploaded again.
        expect(content.uploadedImages, hasLength(1));
        expect(remote.addAssetCalls, [
          (1, submissionUpload(1)),
          (1, submissionUpload(1)),
        ]);
        expect(editor.photos.selected, isEmpty);
        expect(editor.photos.remote, [submissionCopy(1)]);
        expect(editor.save.progress, AdminSaveProgress.completed);
        expect(editor.fields.name, shown);
        expect(editor.isDirty, shown != 'Remote B');
        expect(session.state!.remoteBaseline!.modifiedAtToken, _v2);
        if (shown == 'Remote B') return;

        // Fields that stayed local need their own Save.
        remote.updateResult = Result.success(
          sampleAdminSubmission(
            name: shown,
            description: null,
            modifiedAtToken: _v3,
          ),
        );
        await copies.save();
        expect(remote.updateInputs.map((input) => input.name), [shown]);
        expect(remote.updateExpectedModifiedAt, [_v2]);
      });
    }

    test('a resumed Save keeps a confirmed association', () async {
      await savePartly();
      session.saveAssetProgress(
        editor.photos.selected.single,
        AdminSelectedAssetProgress(
          upload: submissionUpload(1),
          association: submissionCopy(1),
        ),
        activation: editor.activation!,
      );
      remote.getByIdResults[1] = Result.success(remoteB([submissionCopy(1)]));
      await reload();
      await resume();
      expect(remote.updateInputs, isEmpty);
      expect(remote.addAssetCalls, hasLength(1));
      expect(content.uploadedImages, hasLength(1));
      expect(editor.photos.selected, isEmpty);
      expect(editor.fields.name, 'Remote B');
      expect(editor.save.progress, AdminSaveProgress.completed);
    });

    for (final acceptRemote in [true, false]) {
      test('a Create answered with other fields does not send its own later '
          '(accept: $acceptRemote)', () async {
        await copies.openCreateWithPhotos([files.createPng()]);
        remote.createResult = Result.success(remoteB());
        await copies.save();
        expect(editor.block, isA<AdminEditorRemoteChanged>());
        expect(content.uploadedImages, isEmpty);
        remote.getByIdResults[1] = Result.success(remoteB());
        await reload();
        await choose(acceptRemote: acceptRemote);

        copies.queueUploads([submissionUpload(1)]);
        remote.addAssetResults.add(Result.success(submissionCopy(1)));
        remote.getByIdResults[1] = Result.success(remoteB([submissionCopy(1)]));
        await resume();
        expect(remote.updateInputs, isEmpty);
        expect(remote.addAssetCalls, [(1, submissionUpload(1))]);
        expect(editor.fields.name, acceptRemote ? 'Remote B' : 'Create A');
        expect(editor.isDirty, !acceptRemote);
      });
    }

    test('an unchanged version resumes only the photo', () async {
      await savePartly();
      copies.readBack([]);
      await reload();
      editor.fields.setName('Later', activation: editor.activation);
      remote.addAssetResults.add(Result.success(submissionCopy(1)));
      copies.readBack([submissionCopy(1)]);
      await resume();
      expect(remote.updateInputs, isEmpty);
      expect(remote.addAssetCalls, hasLength(2));
      expect(editor.save.progress, AdminSaveProgress.completed);
      expect(editor.fields.name, 'Later');
      expect(editor.isDirty, isTrue);
    });

    test(
      'an unknown Update is resumed with its fields and its photo',
      () async {
        await savePartly();
        editor.fields.setName('Second', activation: editor.activation);
        remote.updateResult = Result.error(TimeoutException('response lost'));
        await copies.save();
        editor.fields.setName('Later', activation: editor.activation);
        copies.readBack([]);
        await settleEditorRequest(
          admitted: editor.save.requestReadBack(activation: editor.activation),
        );
        expect(editor.save.canResume, isTrue);

        AdminSubmission second([
          List<AdminSubmissionAsset> assets = const [],
        ]) => sampleAdminSubmission(
          name: 'Second',
          description: null,
          modifiedAtToken: _v2,
          assets: assets,
        );
        remote
          ..updateResult = Result.success(second())
          ..getByIdResults[1] = Result.success(second([submissionCopy(1)]))
          ..addAssetResults.add(Result.success(submissionCopy(1)));
        await resume();
        expect(remote.updateInputs.map((input) => input.name), [
          'Second',
          'Second',
        ]);
        expect(remote.updateExpectedModifiedAt, [_v1, _v1]);
        expect(content.uploadedImages, hasLength(1));
        expect(editor.photos.selected, isEmpty);
        expect(editor.fields.name, 'Later');
        expect(editor.isDirty, isTrue);
      },
    );

    /// Saves fields and photo, and ends the final read with a raw [error].
    Future<void> crashFinalRead(Object error) async {
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      remote
        ..addAssetResult = Result.success(submissionCopy(1))
        ..onGetById = (_) =>
            Future.error(error, StackTrace.fromString('originalFinalRead:7:3'));
      await copies.save();
    }

    for (final error in [StateError('controlled'), TypeError()]) {
      test('a final read that throws ${error.runtimeType} blocks the editor '
          'until a reload', () async {
        final logger = MockLogger();
        addTearDown(installCommandTestReporting(logger));
        await crashFinalRead(error);

        expect(editor.operations.save.snapshot.unexpectedError, same(error));
        expect(logger.calls.single.error, same(error));
        expect(
          logger.calls.single.stackTrace.toString(),
          contains('originalFinalRead'),
        );
        expect(editor.save.progress, AdminSaveProgress.partial);
        expect(
          editor.block,
          isA<AdminEditorUnread>().having(
            (block) => block.afterSave,
            'afterSave',
            isTrue,
          ),
        );
        expect(editor.photos.selected, isEmpty);
        expect(editor.photos.hasCapacity, isNull);
        expect(editor.save.canRequest, isFalse);
        expect(editor.save.canResume, isFalse);
        await settleEditorRequest(
          admitted: editor.photos.requestDelete(
            1,
            activation: editor.activation,
          ),
        );
        await settleEditorRequest(
          admitted: editor.moderation.requestReject(
            activation: editor.activation,
          ),
        );
        expect(remote.deleteAssetCalls, isEmpty);
        expect(remote.rejectIds, isEmpty);

        remote.onGetById = null;
        copies.readBack([submissionCopy(1)]);
        await reload();
        expect(editor.block, isNull);
        expect(editor.isDirty, isFalse);
        expect(editor.save.canRequest, isTrue);
        expect(editor.photos.hasCapacity, isTrue);
        await settleEditorRequest(
          admitted: editor.moderation.requestReject(
            activation: editor.activation,
          ),
        );
        expect(remote.rejectIds, [1]);
        expect(logger.calls, hasLength(1));
      });
    }

    test('a final read that cannot be a baseline blocks the editor', () async {
      await copies.openCreateWithPhotos([]);
      // No database row has an end without a start.
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Create A',
          description: null,
          modifiedAtToken: _v1,
          endDate: DateTime.utc(2026, 10, 2),
        ),
      );
      await copies.save();
      expect(editor.operations.save.snapshot.unexpectedError, isStateError);
      expect(editor.block, isA<AdminEditorUnread>());
      expect(editor.save.canRequest, isFalse);
    });

    test('a late final read error does not block the next editor', () async {
      final logger = MockLogger();
      addTearDown(installCommandTestReporting(logger));
      await copies.openCreateWithPhotos([]);
      final read = Completer<Result<AdminSubmission>>();
      remote.onGetById = (_) => read.future;
      expect(editor.save.request(activation: editor.activation), isTrue);
      await _until(() => remote.getByIdIds.length == 1);
      editor
        ..revoke()
        ..activate(accountId: _account, submissionId: 2);
      final error = StateError('late');
      read.completeError(error);
      await _until(() => editor.operations.isIdle);
      expect(editor.submissionId, 2);
      expect(editor.block, isNull);
      expect(editor.save.progress, AdminSaveProgress.notStarted);
      expect(editor.operations.save.snapshot.idle, isTrue);
      expect(logger.calls.single.error, same(error));

      remote
        ..onGetById = null
        ..getByIdResults[2] = Result.success(
          sampleAdminSubmission(id: 2, modifiedAtToken: _v1),
        );
      await reload();
      expect(editor.save.canRequest, isTrue);
    });

    test('a Save retired between two steps shows no progress', () async {
      // The upload answers, and the editor is lost at each later microtask.
      final dispatched = <int>{};
      for (var turn = 0; turn < 4; turn++) {
        await copies.openCreateWithPhotos([files.createPng()]);
        final upload = FakeImageUploadTask.pending();
        content.uploadImageTaskResults.add(upload);
        remote.pendingAddAsset = Completer();
        final uploads = content.uploadedImages.length;
        final before = remote.addAssetCalls.length;
        expect(editor.save.request(activation: editor.activation), isTrue);
        await _until(() => content.uploadedImages.length == uploads + 1);

        final late = <AdminSaveProgress>[];
        void record() => late.add(editor.save.progress);
        late int associations;
        var left = turn;
        void retire() {
          if (left-- > 0) return scheduleMicrotask(retire);
          editor.revoke();
          associations = remote.addAssetCalls.length;
          editor.addListener(record);
        }

        upload.complete(Result.success(submissionUpload(1)));
        retire();
        await pumpEventQueue(times: 4);
        dispatched.add(associations - before);
        expect(late, everyElement(AdminSaveProgress.notStarted));
        expect(editor.save.progress, AdminSaveProgress.notStarted);
        expect(remote.addAssetCalls, hasLength(associations));
        remote.pendingAddAsset!.complete(Result.success(submissionCopy(1)));
        await _until(() => editor.operations.isIdle);
        editor.removeListener(record);
      }
      // Both sides of the dispatch were reached.
      expect(dispatched, {0, 1});
    });

    for (final (step, calls) in [
      (AdminSaveProgress.fields, (0, 0, 0)),
      (AdminSaveProgress.adoption, (1, 0, 0)),
      (AdminSaveProgress.upload, (1, 0, 0)),
      (AdminSaveProgress.association, (1, 1, 0)),
    ]) {
      test('a listener that retires ${step.name} stops the Save', () async {
        await copies.openCreateWithPhotos([files.createPng()]);
        copies.queueUploads([submissionUpload(1)]);
        void retire() {
          if (editor.save.progress == step) editor.revoke();
        }

        editor.addListener(retire);
        await copies.save();
        editor.removeListener(retire);
        expect((
          remote.createInputs.length,
          content.uploadedImages.length,
          remote.addAssetCalls.length,
        ), calls);
        expect(remote.getByIdIds, isEmpty);
        expect(editor.save.progress, AdminSaveProgress.notStarted);
        expect(editor.operations.isIdle, isTrue);
        await openExisting();
        expect(editor.save.canRequest, isTrue);
      });
    }

    for (final duringUpload in [false, true]) {
      for (final revokedBy in ['logout', 'disposal']) {
        test(
          '$revokedBy ends the recovery (during upload: $duringUpload)',
          () async {
            await copies.openCreateWithPhotos([files.createPng()]);
            copies.queueUploads([submissionUpload(1)]);
            final again = FakeImageUploadTask.pending();
            content.uploadImageTaskResults.add(again);
            final refusal = Completer<Result<AdminSubmissionAsset>>();
            remote.pendingAddAsset = refusal;
            final activation = editor.activation;
            expect(editor.save.request(activation: activation), isTrue);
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
      await copies.openCreateWithPhotos([files.createPng()]);
      content.uploadImageTaskResult = refused;
      await copies.save();
      expect(editor.save.progress, AdminSaveProgress.partial);
      expect(editor.photos.selected.single.progress, isNull);
      expect(remote.addAssetCalls, isEmpty);

      await settleEditorRequest(
        admitted: editor.photos.requestRemoveSelected(
          editor.photos.selected.single,
          activation: editor.activation,
        ),
      );
      copies.readBack([]);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      await pick(files.createPng());
      expect(editor.operations.addAsset.snapshot.hasFailure, isTrue);
      expect(content.uploadedImages, hasLength(2));
      expect(remote.addAssetCalls, isEmpty);
      expect(editor.photos.remote, isEmpty);
    });

    for (final (status, code) in [
      (409, 'ASSET_UNAVAILABLE'),
      (503, 'ASSET_COPY_UNAVAILABLE'),
    ]) {
      test('addAsset reports $code without uploading again', () async {
        await openExisting();
        copies.queueUploads([submissionUpload(1), submissionUpload(2)]);
        remote.addAssetResults.addAll([
          refusedAssociation(status, code),
          Result.success(submissionCopy(1)),
        ]);
        await pick(files.createPng());
        expect(
          (editor.operations.addAsset.snapshot.data! as Error<void>).error,
          isA<AdminContentSubmissionApiException>().having(
            (error) => error.code,
            'code',
            code,
          ),
        );
        expect(content.uploadedImages, hasLength(1));
        expect(remote.addAssetCalls, hasLength(1));
        expect(editor.photos.remote, isEmpty);

        await pick(files.createPng());
        expect(editor.photos.remote, [submissionCopy(1)]);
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
