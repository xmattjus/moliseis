import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';

void main() {
  late FakeAdminContentSubmissionRepository remote;
  late FakeContentSubmissionRepository content;
  late List<Completer<XFile?>> pickerResults;
  late AdminSubmissionEditorViewModel editor;
  late ControllableAdminAuth auth;
  const account = AdminEditorSessionHarness.accountA;
  const token = '2026-10-27T12:30:00.123456+00:00';

  setUp(() async {
    addTearDown(installCommandTestReporting(MockLogger()));
    final session = AdminEditorSessionHarness().session;
    auth = startAdminEditorAuth();
    remote = FakeAdminContentSubmissionRepository();
    content = FakeContentSubmissionRepository();
    pickerResults = [];
    editor = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: content,
      editorSession: session,
      imagePicker: FakeImagePicker(
        onPickImage: () {
          final result = Completer<XFile?>();
          pickerResults.add(result);
          return result.future;
        },
      ),
      auth: auth.viewModel,
    );
    addTearDown(editor.dispose);
    await auth.settle();
  });

  /// Replaces the Auth interval, as another moderator signing in does.
  Future<void> signIn(String accountId) async {
    auth
      ..setUser(makeAuthUser(id: accountId, isAdmin: true))
      ..emit(AuthChangeEvent.signedIn);
    await pumpEventQueue(times: 4);
    auth.viewModel.requestVerification();
    await auth.settle();
    expect(auth.viewModel.authority?.accountId, accountId);
  }

  Future<void> openExisting() async {
    editor.activate(accountId: account, submissionId: 1);
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Original', modifiedAtToken: token),
    );
    await settleEditorRequest(
      admitted: editor.requestLoad(activation: editor.activation),
    );
  }

  test('Create keeps its UUID and the next Save uses the new token', () async {
    final created = sampleAdminSubmission(
      name: 'A',
      description: null,
      modifiedAtToken: token,
    );
    remote.createResult = Result.success(created);
    remote.getByIdResults[1] = Result.success(created);
    editor.activate(accountId: account);
    final clientId = editor.sessionId;
    var activation = editor.activation;
    editor
      ..setName('A', activation: activation)
      ..setCity('Campobasso', activation: activation)
      ..setCategory(ContentCategory.history, activation: activation);
    await settleEditorRequest(
      admitted: editor.requestSave(activation: activation),
    );
    expect(editor.submissionId, 1);
    expect(remote.createClientSubmissionIds, [clientId]);
    expect(editor.isActivationCurrent(activation), isFalse);

    activation = editor.activation;
    editor.setName('B', activation: activation);
    const nextVersion = '2026-10-27T12:31:00.123457+00:00';
    final updated = sampleAdminSubmission(
      name: 'B',
      description: null,
      modifiedAtToken: nextVersion,
    );
    remote
      ..updateResult = Result.success(updated)
      ..getByIdResults[1] = Result.success(updated);
    await settleEditorRequest(
      admitted: editor.requestSave(activation: activation),
    );
    expect(remote.createInputs, hasLength(1));
    expect(remote.updateIds, [1]);
    expect(remote.updateExpectedModifiedAt, [token]);
    expect(editor.savePhase, AdminSavePhase.completed);
  });

  test('server normalization retains raw live editor values', () async {
    remote.createResult = Result.success(
      sampleAdminSubmission(
        name: 'A',
        description: null,
        category: ContentCategory.unknown,
        modifiedAtToken: token,
      ),
    );
    remote.getByIdResults[1] = remote.createResult;
    editor.activate(accountId: account);
    final activation = editor.activation;
    editor
      ..setCity(' Campobasso ', activation: activation)
      ..setName(' A ', activation: activation);
    await settleEditorRequest(
      admitted: editor.requestSave(activation: activation),
    );
    expect(editor.savePhase, AdminSavePhase.completed);
    expect(editor.isDirty, isFalse);
    expect(editor.hasDiscardableWork, isFalse);
    expect(editor.category, isNull);
    expect(editor.city, ' Campobasso ');
    expect(editor.name, ' A ');
  });

  test('unexpected Update failure keeps the intent and newer fields', () async {
    await openExisting();
    final activation = editor.activation;
    editor.setName('A', activation: activation);
    final reply = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = reply;
    expect(editor.requestSave(activation: activation), isTrue);
    await settleEditorRequest(admitted: true);
    editor.setName('B', activation: activation);
    reply.completeError(StateError('unexpected transport failure'));
    await settleEditorRequest(admitted: true);
    expect(editor.savePhase, AdminSavePhase.unknownOutcome);
    expect(editor.name, 'B');
    expect(editor.hasDiscardableWork, isTrue);
    expect(editor.canRequestSave, isFalse);
    expect(editor.canRequestSaveReadBack, isTrue);
  });

  test('entered Save cannot publish after its owner is revoked', () async {
    await openExisting();
    final oldActivation = editor.activation;
    editor.setName('Private A', activation: oldActivation);
    final reply = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = reply;
    expect(editor.requestSave(activation: oldActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(remote.updateIds, [1]);

    editor.revoke();
    await signIn(AdminEditorSessionHarness.accountB);
    editor.activate(accountId: AdminEditorSessionHarness.accountB);
    final nextActivation = editor.activation;
    expect(editor.name, isNull);
    reply.complete(
      Result.success(
        sampleAdminSubmission(name: 'Private A', modifiedAtToken: token),
      ),
    );
    await settleEditorRequest(admitted: true);
    expect(editor.name, isNull);
    expect(editor.accountId, AdminEditorSessionHarness.accountB);
    expect(editor.isActivationCurrent(oldActivation), isFalse);
    expect(content.uploadedImages, isEmpty);
    expect(remote.addAssetCalls, isEmpty);
    expect(editor.isActivationCurrent(nextActivation), isTrue);
  });

  test(
    'ordinary A1 to B to A2 entries allocate fresh session identities',
    () async {
      editor.activate(accountId: account);
      final a1 = editor.activation;
      final firstId = editor.sessionId;
      editor
        ..setName('A1 fields', activation: a1)
        ..revoke();
      await signIn(AdminEditorSessionHarness.accountB);
      editor.activate(accountId: AdminEditorSessionHarness.accountB);
      final b = editor.activation;
      editor
        ..setName('B fields', activation: b)
        ..revoke();
      await signIn(account);
      editor.activate(accountId: account);
      final a2 = editor.activation;

      expect(editor.sessionId, isNot(firstId));
      expect(editor.name, isNull);
      expect(editor.isActivationCurrent(a1), isFalse);
      editor.setName('stale A1', activation: a1);
      expect(editor.name, isNull);
      expect(editor.isActivationCurrent(a2), isTrue);
    },
  );

  test(
    'cancel preserves source choices; discarded editor replacement clears them',
    () async {
      final source = AdminExternalEvent(
        recordId: 1,
        snapshotHash: 'old',
        snapshotVersion: 1,
        snapshot: const {},
        mode: AdminExternalEventMode.update,
        currentHash: 'current',
      );
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Original',
          modifiedAtToken: token,
          externalEvent: source,
        ),
      );
      editor.activate(accountId: account, submissionId: 1);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: editor.activation),
      );
      final activation = editor.activation;
      editor
        ..setAcknowledgeCurrentSource(selected: true, activation: activation)
        ..setIgnoreSource(ignored: true, activation: activation)
        ..setName('unsaved', activation: activation);
      final cancelled = editor.beginExitDecision(activation)!;
      editor.endExitDecision(cancelled);
      expect(editor.acknowledgeCurrentSource, isTrue);
      expect(editor.ignoreSource, isTrue);

      expect(editor.beginExitDecision(activation), isNotNull);
      editor
        ..revoke()
        ..activate(accountId: account, submissionId: 1);
      expect(editor.acknowledgeCurrentSource, isFalse);
      expect(editor.ignoreSource, isFalse);
      expect(editor.name, isNull);
    },
  );

  test(
    'reentrant revoke at the field phase blocks every later Save phase',
    () async {
      await openExisting();
      final activation = editor.activation;
      editor.setName('Update A', activation: activation);
      remote.updateResult = Result.success(
        sampleAdminSubmission(name: 'Update A', modifiedAtToken: token),
      );
      var revoked = false;
      editor.addListener(() {
        if (!revoked && editor.savePhase == AdminSavePhase.fields) {
          revoked = true;
          editor.revoke();
        }
      });
      await settleEditorRequest(
        admitted: editor.requestSave(activation: activation),
      );
      expect(revoked, isTrue);
      expect(remote.updateIds, isEmpty);
      expect(content.uploadedImages, isEmpty);
      expect(remote.addAssetCalls, isEmpty);
      expect(editor.activation, isNull);
    },
  );

  test('stale picker result cannot enter the replacement editor', () async {
    editor.activate(accountId: account);
    final oldActivation = editor.activation;
    expect(editor.requestAddAsset(activation: oldActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(1));

    editor
      ..revoke()
      ..activate(accountId: account);
    final currentActivation = editor.activation;
    pickerResults.first.complete(XFile('/stale-A.jpg'));
    await settleEditorRequest(admitted: true);
    expect(editor.selectedAssets, isEmpty);

    expect(editor.requestAddAsset(activation: currentActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(2));
    pickerResults.last.completeError(Exception('native picker failed'));
    await settleEditorRequest(admitted: true);
    expect(editor.selectedAssets, isEmpty);
    expect(content.uploadedImages, isEmpty);
    expect(editor.isActivationCurrent(currentActivation), isTrue);
    expect(editor.requestAddAsset(activation: currentActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(3));
    pickerResults.last.complete(null);
    await settleEditorRequest(admitted: true);
    expect(editor.selectedAssets, isEmpty);
  });

  test(
    'already-active picker settles and only an explicit retry opens another',
    () async {
      editor.activate(accountId: account);
      var activation = editor.activation;
      expect(editor.requestAddAsset(activation: activation), isTrue);
      await settleEditorRequest(admitted: true);
      pickerResults.single.completeError(
        PlatformException(code: 'already_active'),
      );
      await settleEditorRequest(admitted: true);
      expect(editor.selectedAssets, isEmpty);
      expect(editor.pickerWaiting, isFalse);
      expect(pickerResults, hasLength(1));

      activation = editor.activation;
      expect(editor.requestAddAsset(activation: activation), isTrue);
      await settleEditorRequest(admitted: true);
      expect(pickerResults, hasLength(2));
      pickerResults.last.complete(null);
      await settleEditorRequest(admitted: true);
      expect(editor.selectedAssets, isEmpty);
      expect(content.uploadedImages, isEmpty);
    },
  );

  test('logout retires the editor while an entered Update settles', () async {
    editor.activate(accountId: account, submissionId: 1);
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Original', modifiedAtToken: token),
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
        sampleAdminSubmission(name: 'Unsaved edit', modifiedAtToken: token),
      ),
    );
    await _until(() => !editor.isSaveRunning);
    expect(editor.name, isNull);
    expect(editor.selectedAssets, isEmpty);
    expect(remote.updateIds, [1]);
    expect(remote.addAssetCalls, isEmpty);
  });
}

Future<void> _until(bool Function() condition) async {
  for (var turn = 0; turn < 40 && !condition(); turn++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(condition(), isTrue);
}
