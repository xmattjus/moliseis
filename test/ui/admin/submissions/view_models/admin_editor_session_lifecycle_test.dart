import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthChangeEvent;

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';
import '../../../../support/submission_image_fixtures.dart';

void main() {
  late FakeAdminContentSubmissionRepository remote;
  late FakeContentSubmissionRepository content;
  late List<Completer<XFile?>> pickerResults;
  late AdminSubmissionEditorViewModel editor;
  late ControllableAdminAuth auth;
  late MockLogger logger;
  const account = AdminEditorSessionHarness.accountA;
  const token = '2026-10-27T12:30:00.123456+00:00';

  setUp(() async {
    logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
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
      ..fields.setName('A', activation: activation)
      ..fields.setCity('Campobasso', activation: activation)
      ..fields.setCategory(ContentCategory.history, activation: activation);
    await settleEditorRequest(
      admitted: editor.save.request(activation: activation),
    );
    expect(editor.submissionId, 1);
    expect(remote.createClientSubmissionIds, [clientId]);
    expect(editor.isActivationCurrent(activation), isFalse);

    activation = editor.activation;
    editor.fields.setName('B', activation: activation);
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
      admitted: editor.save.request(activation: activation),
    );
    expect(remote.createInputs, hasLength(1));
    expect(remote.updateIds, [1]);
    expect(remote.updateExpectedModifiedAt, [token]);
    expect(editor.save.progress, AdminSaveProgress.completed);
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
      ..fields.setCity(' Campobasso ', activation: activation)
      ..fields.setName(' A ', activation: activation);
    await settleEditorRequest(
      admitted: editor.save.request(activation: activation),
    );
    expect(editor.save.progress, AdminSaveProgress.completed);
    expect(editor.isDirty, isFalse);
    expect(editor.hasDiscardableWork, isFalse);
    expect(editor.fields.category, isNull);
    expect(editor.fields.city, ' Campobasso ');
    expect(editor.fields.name, ' A ');
  });

  test('unexpected Update failure keeps the intent and newer fields', () async {
    await openExisting();
    final activation = editor.activation;
    editor.fields.setName('A', activation: activation);
    final reply = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = reply;
    expect(editor.save.request(activation: activation), isTrue);
    await settleEditorRequest(admitted: true);
    editor.fields.setName('B', activation: activation);
    reply.completeError(StateError('unexpected transport failure'));
    await settleEditorRequest(admitted: true);
    expect(editor.block, isA<AdminEditorUnknownOutcome>());
    expect(editor.fields.name, 'B');
    expect(editor.hasDiscardableWork, isTrue);
    expect(editor.save.canRequest, isFalse);
    expect(editor.save.canRequestReadBack, isTrue);
  });

  // The database refuses a sixth photo, so only a broken reply gets here.
  test('a Create reply that cannot be adopted is an unknown outcome', () async {
    editor.activate(accountId: account);
    final activation = editor.activation;
    final clientId = editor.sessionId;
    editor
      ..fields.setName('A', activation: activation)
      ..fields.setCity('Campobasso', activation: activation)
      ..fields.setCategory(ContentCategory.history, activation: activation);
    AdminSubmission created(int photos) => sampleAdminSubmission(
      name: 'A',
      description: null,
      modifiedAtToken: token,
      assets: [for (var id = 1; id <= photos; id++) submissionCopy(id)],
    );
    remote.createResult = Result.success(created(6));
    await settleEditorRequest(
      admitted: editor.save.request(activation: activation),
    );
    expect(editor.block, isA<AdminEditorUnknownOutcome>());
    expect(editor.submissionId, isNull);
    expect(editor.fields.name, 'A');

    remote.createResult = Result.success(created(5));
    remote.getByIdResults[1] = remote.createResult;
    await settleEditorRequest(
      admitted: editor.save.request(
        activation: activation,
        resumeCaptured: true,
      ),
    );
    expect(editor.submissionId, 1);
    expect(editor.save.progress, AdminSaveProgress.completed);
    expect(remote.createClientSubmissionIds, [clientId, clientId]);
  });

  test('entered Save cannot publish after its owner is revoked', () async {
    await openExisting();
    final oldActivation = editor.activation;
    editor.fields.setName('Private A', activation: oldActivation);
    final reply = Completer<Result<AdminSubmission>>();
    remote.pendingUpdate = reply;
    expect(editor.save.request(activation: oldActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(remote.updateIds, [1]);

    editor.revoke();
    await signIn(AdminEditorSessionHarness.accountB);
    editor.activate(accountId: AdminEditorSessionHarness.accountB);
    final nextActivation = editor.activation;
    expect(editor.fields.name, isNull);
    reply.complete(
      Result.success(
        sampleAdminSubmission(name: 'Private A', modifiedAtToken: token),
      ),
    );
    await settleEditorRequest(admitted: true);
    expect(editor.fields.name, isNull);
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
        ..fields.setName('A1 fields', activation: a1)
        ..revoke();
      await signIn(AdminEditorSessionHarness.accountB);
      editor.activate(accountId: AdminEditorSessionHarness.accountB);
      final b = editor.activation;
      editor
        ..fields.setName('B fields', activation: b)
        ..revoke();
      await signIn(account);
      editor.activate(accountId: account);
      final a2 = editor.activation;

      expect(editor.sessionId, isNot(firstId));
      expect(editor.fields.name, isNull);
      expect(editor.isActivationCurrent(a1), isFalse);
      editor.fields.setName('stale A1', activation: a1);
      expect(editor.fields.name, isNull);
      expect(editor.isActivationCurrent(a2), isTrue);
    },
  );

  test('cancel preserves edits and origin; discarded editor replacement '
      'clears them', () async {
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Original',
        modifiedAtToken: token,
        imported: true,
      ),
    );
    editor.activate(accountId: account, submissionId: 1);
    await settleEditorRequest(
      admitted: editor.requestLoad(activation: editor.activation),
    );
    final activation = editor.activation;
    editor.fields.setName('unsaved', activation: activation);
    final cancelled = editor.beginExitDecision(activation)!;
    editor.endExitDecision(cancelled);
    expect(editor.isImported, isTrue);
    expect(editor.fields.name, 'unsaved');

    expect(editor.beginExitDecision(activation), isNotNull);
    editor
      ..revoke()
      ..activate(accountId: account, submissionId: 1);
    expect(editor.isImported, isFalse);
    expect(editor.fields.name, isNull);
  });

  test(
    'reentrant revoke at the field phase blocks every later Save phase',
    () async {
      await openExisting();
      final activation = editor.activation;
      editor.fields.setName('Update A', activation: activation);
      remote.updateResult = Result.success(
        sampleAdminSubmission(name: 'Update A', modifiedAtToken: token),
      );
      var revoked = false;
      editor.addListener(() {
        if (!revoked && editor.save.progress == AdminSaveProgress.fields) {
          revoked = true;
          editor.revoke();
        }
      });
      await settleEditorRequest(
        admitted: editor.save.request(activation: activation),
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
    expect(editor.photos.requestAdd(activation: oldActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(1));

    editor
      ..revoke()
      ..activate(accountId: account);
    final currentActivation = editor.activation;
    pickerResults.first.complete(XFile('/stale-A.jpg'));
    await settleEditorRequest(admitted: true);
    expect(editor.photos.selected, isEmpty);

    expect(editor.photos.requestAdd(activation: currentActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(2));
    pickerResults.last.completeError(Exception('native picker failed'));
    await settleEditorRequest(admitted: true);
    expect(editor.photos.selected, isEmpty);
    expect(content.uploadedImages, isEmpty);
    expect(editor.isActivationCurrent(currentActivation), isTrue);
    expect(editor.photos.requestAdd(activation: currentActivation), isTrue);
    await settleEditorRequest(admitted: true);
    expect(pickerResults, hasLength(3));
    pickerResults.last.complete(null);
    await settleEditorRequest(admitted: true);
    expect(editor.photos.selected, isEmpty);
  });

  test(
    'already-active picker settles and only an explicit retry opens another',
    () async {
      editor.activate(accountId: account);
      var activation = editor.activation;
      expect(editor.photos.requestAdd(activation: activation), isTrue);
      await settleEditorRequest(admitted: true);
      pickerResults.single.completeError(
        PlatformException(code: 'already_active'),
      );
      await settleEditorRequest(admitted: true);
      expect(editor.photos.selected, isEmpty);
      expect(editor.photos.pickerWaiting, isFalse);
      expect(pickerResults, hasLength(1));

      activation = editor.activation;
      expect(editor.photos.requestAdd(activation: activation), isTrue);
      await settleEditorRequest(admitted: true);
      expect(pickerResults, hasLength(2));
      pickerResults.last.complete(null);
      await settleEditorRequest(admitted: true);
      expect(editor.photos.selected, isEmpty);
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
        sampleAdminSubmission(name: 'Unsaved edit', modifiedAtToken: token),
      ),
    );
    await _until(() => !editor.operations.save.isRunning);
    expect(editor.fields.name, isNull);
    expect(editor.photos.selected, isEmpty);
    expect(remote.updateIds, [1]);
    expect(remote.addAssetCalls, isEmpty);
  });

  group('Load with unsaved fields', () {
    const newer = '2026-10-27T12:30:01.123456+00:00';

    Result<AdminSubmission> detail(String name) => Result.success(
      sampleAdminSubmission(name: name, modifiedAtToken: newer),
    );

    void expectUnsaved(String name) {
      expect(editor.fields.name, name);
      expect(editor.isDirty, isTrue);
      expect(editor.hasDiscardableWork, isTrue);
      expect(remote.updateIds, isEmpty);
    }

    test('edited before it, a compatible response completes', () async {
      await openExisting();
      final activation = editor.activation;
      editor.fields.setName('Mine', activation: activation);
      remote.getByIdResults[1] = detail('Original');
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: activation),
      );
      expect(remote.getByIdIds, [1, 1]);
      expect(editor.operations.load.snapshot.completed, isTrue);
      expectUnsaved('Mine');
      expect(editor.save.canRequest, isTrue);
    });

    test('edited before it, a raw failure is reported once', () async {
      await openExisting();
      final activation = editor.activation;
      editor.fields.setName('Mine', activation: activation);
      final failure = StateError('unexpected read failure');
      remote.onGetById = (_) => Future<Result<AdminSubmission>>.error(failure);
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: activation),
      );
      expect(editor.operations.load.snapshot.error, same(failure));
      expect(editor.operations.load.snapshot.completed, isFalse);
      expect(logger.calls.map((call) => call.error), [same(failure)]);
      expectUnsaved('Mine');
      expect(editor.save.canRequest, isFalse);
      expect(remote.getByIdIds, [1, 1]);
      expect(editor.operations.canAdmit, isTrue);
    });

    for (final compatible in [true, false]) {
      test('edited after admission but before the read '
          '(compatible: $compatible)', () async {
        await openExisting();
        final activation = editor.activation;
        final reads = remote.getByIdIds.length;
        final response = Completer<Result<AdminSubmission>>();
        remote.onGetById = (_) => response.future;
        int? readsAtEdit;
        void edit() {
          if (readsAtEdit != null ||
              !editor.operations.load.snapshot.isRunning) {
            return;
          }
          readsAtEdit = remote.getByIdIds.length;
          editor.fields.setName('Mine', activation: activation);
        }

        editor.addListener(edit);
        final admitted = editor.requestLoad(activation: activation);
        expect(readsAtEdit, reads, reason: 'edited before the read');
        await settleEditorRequest(admitted: admitted);
        editor.removeListener(edit);
        expect(remote.getByIdIds, hasLength(reads + 1));

        response.complete(detail(compatible ? 'Original' : 'Other'));
        await settleEditorRequest(admitted: admitted);
        expect(editor.operations.load.snapshot.completed, compatible);
        expect(editor.block?.comparison != null, !compatible);
        expect(editor.save.canRequest, compatible);
        expectUnsaved('Mine');
      });
    }

    test('edited during the read, only a new read completes', () async {
      await openExisting();
      final activation = editor.activation;
      final response = Completer<Result<AdminSubmission>>();
      remote.onGetById = (_) => response.future;
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: activation),
      );
      expect(remote.getByIdIds, [1, 1]);
      editor.fields.setName('Mine', activation: activation);
      response.complete(detail('Original'));
      await settleEditorRequest(admitted: true);
      expect(editor.operations.load.snapshot.isRunning, isFalse);
      expect(editor.operations.load.snapshot.completed, isFalse);
      expectUnsaved('Mine');
      expect(editor.save.canRequest, isFalse);

      remote
        ..onGetById = null
        ..getByIdResults[1] = detail('Original');
      await settleEditorRequest(
        admitted: editor.requestLoad(activation: activation),
      );
      expect(editor.operations.load.snapshot.completed, isTrue);
      expectUnsaved('Mine');
      expect(editor.save.canRequest, isTrue);
    });

    for (final succeeds in [true, false]) {
      test('authority lost during the read discards them '
          '(late success: $succeeds)', () async {
        await openExisting();
        final activation = editor.activation;
        editor.fields.setName('Mine', activation: activation);
        final response = Completer<Result<AdminSubmission>>();
        remote.onGetById = (_) => response.future;
        await settleEditorRequest(
          admitted: editor.requestLoad(activation: activation),
        );
        expect(remote.getByIdIds, [1, 1]);
        expectUnsaved('Mine');

        await signIn(AdminEditorSessionHarness.accountB);
        expect(editor.activation, isNull);
        expect(editor.fields.name, isNull);
        expect(editor.hasDiscardableWork, isFalse);
        editor.activate(accountId: AdminEditorSessionHarness.accountB);
        final next = editor.activation;
        editor.fields.setName('Next', activation: next);

        response.complete(
          succeeds ? detail('Original') : Result.error(Exception('late')),
        );
        await settleEditorRequest(admitted: true);
        expect(editor.isActivationCurrent(next), isTrue);
        expect(editor.submissionId, isNull);
        expect(editor.fields.name, 'Next');
        expect(editor.status, isNull);
        expect(editor.hasLoadedDetail, isFalse);
        expect(editor.operations.load.snapshot.data, isNull);
        expect(editor.operations.load.executionId, isNull);
        expect(editor.block, isNull);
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
