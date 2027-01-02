import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/admin_server_copy_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_logger.dart';
import '../../../../support/submission_image_fixtures.dart';
import '../../../../support/test_image_files.dart';

/// Photo changes whose answer never arrives, and what they still allow.
void main() {
  late FakeAdminContentSubmissionRepository remote;
  late FakeContentSubmissionRepository content;
  late AdminSubmissionEditorViewModel editor;
  late AdminServerCopyHarness copies;
  late TestImageFiles files;
  late MockLogger logger;

  final lost = TimeoutException('response lost');

  setUp(() async {
    logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
    files = TestImageFiles.create();
    addTearDown(files.dispose);
    remote = FakeAdminContentSubmissionRepository();
    content = FakeContentSubmissionRepository();
    XFile? next;
    editor = await openAdminEditor(
      repository: remote,
      contentSubmissionRepository: content,
      imagePicker: FakeImagePicker(onPickImage: () async => next),
    );
    addTearDown(editor.dispose);
    copies = AdminServerCopyHarness(
      editor: editor,
      remote: remote,
      content: content,
      pick: (photo) async {
        next = photo;
        await settleEditorRequest(
          admitted: editor.photos.requestAdd(activation: editor.activation),
        );
      },
      accountId: AdminEditorSessionHarness.accountA,
      modifiedAtToken: '2026-10-27T12:30:00.123456+00:00',
    );
  });

  const open = (publish: true, reject: true);
  const closed = (publish: false, reject: false);

  group('a staged association without an answer', () {
    test('keeps moderation closed after its photo is removed', () async {
      await copies.saveWithAssociation(files.createPng(), Result.error(lost));
      expect(editor.block, isNull);
      await copies.removeSelected();

      expect(editor.photos.selected, isEmpty);
      expect(editor.block, isA<AdminEditorPhotosUnknown>());
      expect(editor.save.canRequest, isFalse);
      expect(await copies.moderate(), closed);

      // The server did store the photo. Only its own list ends the doubt.
      copies.readBack([submissionCopy(1)]);
      await copies.reload();
      expect(editor.block, isNull);
      expect(editor.photos.remote, [submissionCopy(1)]);
      await settleEditorRequest(
        admitted: editor.photos.requestDelete(1, activation: editor.activation),
      );
      expect(await copies.moderate(), open);
      expect(remote.promoteAssetIds.single, isEmpty);
    });

    test('ends by replay, without another upload', () async {
      await copies.saveWithAssociation(files.createPng(), Result.error(lost));
      remote.addAssetResults.add(Result.success(submissionCopy(1)));
      copies.readBack([submissionCopy(1)]);
      await copies.resume();
      expect(editor.save.progress, AdminSaveProgress.completed);
      expect(content.uploadedImages, hasLength(1));
      expect(remote.addAssetCalls, [
        (1, submissionUpload(1)),
        (1, submissionUpload(1)),
      ]);
      expect(await copies.moderate(), open);
      expect(remote.promoteAssetIds.single, [1]);
    });

    test('is not settled by a later refusal', () async {
      await copies.saveWithAssociation(files.createPng(), Result.error(lost));
      remote.addAssetResults.add(
        refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
      );
      await copies.resume();
      await copies.removeSelected();
      expect(editor.block, isA<AdminEditorPhotosUnknown>());
    });

    test('is not settled by another upload', () async {
      await copies.saveWithAssociation(files.createPng(), Result.error(lost));
      copies.queueUploads([submissionUpload(2)]);
      remote.addAssetResults.addAll([
        refusedAssociation(409, 'ASSET_UNAVAILABLE'),
        refusedAssociation(503, 'ASSET_COPY_UNAVAILABLE'),
      ]);
      await copies.resume();
      expect(content.uploadedImages, hasLength(2));
      await copies.removeSelected();
      expect(editor.block, isA<AdminEditorPhotosUnknown>());
    });

    test('needs a new read also while another block is shown', () async {
      await copies.saveWithAssociation(files.createPng(), Result.error(lost));
      editor.fields.setName('Mine', activation: editor.activation);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Remote',
          description: null,
          modifiedAtToken: '2026-10-27T12:30:01.123456+00:00',
        ),
      );
      await copies.reload();
      final comparison = editor.block!.comparison!;
      await copies.removeSelected();
      expect(editor.block, isA<AdminEditorRemoteChanged>());
      expect(editor.canReconcile(comparison, acceptRemote: true), isFalse);
      expect(await copies.moderate(), closed);
    });

    test('survives an unexpected error, which is reported once', () async {
      final error = StateError('controlled');
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      remote.pendingAddAsset = Completer()..future.ignore();
      final saving = copies.save();
      remote.pendingAddAsset!.completeError(error, StackTrace.current);
      await saving;
      expect(editor.operations.save.snapshot.unexpectedError, same(error));
      await copies.removeSelected();
      expect(editor.block, isA<AdminEditorPhotosUnknown>());
      expect(logger.calls.single.error, same(error));
    });

    test('does not block the next editor', () async {
      await copies.openCreateWithPhotos([files.createPng()]);
      copies.queueUploads([submissionUpload(1)]);
      final reply = Completer<Result<AdminSubmissionAsset>>();
      remote.pendingAddAsset = reply;
      await copies.save();
      editor
        ..revoke()
        ..activate(
          accountId: AdminEditorSessionHarness.accountA,
          submissionId: 2,
        );
      reply.complete(Result.error(lost));
      await settleEditorRequest(admitted: true);
      expect(editor.operations.isIdle, isTrue);
      expect(editor.submissionId, 2);
      expect(editor.block, isNull);
    });
  });

  for (final (status, code) in [
    (503, 'ASSET_COPY_UNAVAILABLE'),
    (400, 'VALIDATION_ERROR'),
  ]) {
    test('a photo refused with $code can be removed at once', () async {
      await copies.saveWithAssociation(
        files.createPng(),
        refusedAssociation(status, code),
      );
      await copies.removeSelected();
      expect(editor.block, isNull);
      expect(await copies.moderate(), open);
      expect(remote.promoteAssetIds.single, isEmpty);
    });
  }

  test('a photo that was never sent can be removed at once', () async {
    await copies.openCreateWithPhotos([files.createPng()]);
    content.uploadImageTaskResults.add(
      FakeImageUploadTask.completed(Result.error(lost)),
    );
    await copies.save();
    expect(remote.addAssetCalls, isEmpty);
    await copies.removeSelected();
    expect(editor.block, isNull);
    expect(await copies.moderate(), open);
  });

  group('a photo change on a saved submission', () {
    for (final (error, unknown) in <(Exception, bool)>[
      (lost, true),
      (const FormatException('asset is invalid'), true),
      (adminRefusal(500, 'DATABASE_ERROR'), true),
      (adminRefusal(504), true),
      (adminRefusal(409, 'ASSET_LIMIT_REACHED'), false),
      (adminRefusal(503, 'ASSET_COPY_UNAVAILABLE'), false),
      (AdminChangeNotDispatched(lost), false),
    ]) {
      test('Add that ends with $error (unknown: $unknown)', () async {
        await copies.openSaved();
        remote.addAssetResult = Result.error(error);
        await copies.changePhotos(photo: files.createPng());
        expect(editor.operations.addAsset.snapshot.hasFailure, isTrue);
        expect(editor.photos.remote, [submissionCopy(1)]);
        expect(
          editor.block,
          unknown ? isA<AdminEditorPhotosUnknown>() : isNull,
        );
        expect(await copies.moderate(), unknown ? closed : open);
        if (!unknown) return;

        copies.readBack([submissionCopy(1), submissionCopy(2)]);
        await copies.reload();
        expect(editor.photos.remote, [submissionCopy(1), submissionCopy(2)]);
        expect(await copies.moderate(), open);
        expect(remote.promoteAssetIds.single, [1, 2]);
      });

      test('Delete that ends with $error (unknown: $unknown)', () async {
        await copies.openSaved();
        remote.deleteAssetResult = Result.error(error);
        await copies.changePhotos();
        expect(remote.deleteAssetCalls, [(1, 1)]);
        expect(editor.photos.remote, [submissionCopy(1)]);
        expect(
          editor.block,
          unknown ? isA<AdminEditorPhotosUnknown>() : isNull,
        );
        expect(await copies.moderate(), unknown ? closed : open);
        if (!unknown) return;

        copies.readBack([]);
        await copies.reload();
        expect(await copies.moderate(), open);
        expect(remote.promoteAssetIds.single, isEmpty);
      });
    }

    for (final adding in [true, false]) {
      test('an unexpected error blocks and is reported as it is '
          '(add: $adding)', () async {
        await copies.openSaved();
        final error = StateError('controlled');
        final stack = StackTrace.fromString('originalPhotoChange:7:3');
        remote
          ..pendingAddAsset = (Completer()..future.ignore())
          ..pendingDeleteAsset = (Completer()..future.ignore());
        final running = copies.changePhotos(
          photo: adding ? files.createPng() : null,
        );
        (adding ? remote.pendingAddAsset! : remote.pendingDeleteAsset!)
            .completeError(error, stack);
        await running;
        final operation = adding
            ? editor.operations.addAsset
            : editor.operations.deleteAsset;
        expect(operation.snapshot.unexpectedError, same(error));
        expect(logger.calls.single.error, same(error));
        expect(
          logger.calls.single.stackTrace.toString(),
          contains('originalPhotoChange'),
        );
        expect(editor.block, isA<AdminEditorPhotosUnknown>());
      });

      test('a late lost answer does not block the next editor '
          '(add: $adding)', () async {
        await copies.openSaved();
        final addReply = remote.pendingAddAsset = Completer();
        final deleteReply = remote.pendingDeleteAsset = Completer();
        await copies.changePhotos(photo: adding ? files.createPng() : null);
        editor
          ..revoke()
          ..activate(
            accountId: AdminEditorSessionHarness.accountA,
            submissionId: 2,
          );
        addReply.complete(Result.error(lost));
        deleteReply.complete(Result.error(lost));
        await settleEditorRequest(admitted: true);
        expect(editor.operations.isIdle, isTrue);
        expect(editor.block, isNull);
      });
    }

    test('a change that lands after the reload stops Publish', () async {
      await copies.openSaved();
      remote.addAssetResult = Result.error(lost);
      await copies.changePhotos(photo: files.createPng());
      // The server is still copying the photo, so the list does not have it.
      await copies.reload();
      expect(editor.block, isNull);

      remote.promoteResults
        ..clear()
        ..add(Result.error(adminRefusal(409, 'PROMOTION_ASSETS_CHANGED')));
      expect(await copies.moderate(), open);
      expect(remote.promoteAssetIds.single, [1]);
      expect(editor.block, isA<AdminEditorRemoteChanged>());

      copies.readBack([submissionCopy(1), submissionCopy(2)]);
      await copies.reload();
      expect(editor.block, isNull);
      expect(editor.photos.remote, [submissionCopy(1), submissionCopy(2)]);
    });
  });
}
