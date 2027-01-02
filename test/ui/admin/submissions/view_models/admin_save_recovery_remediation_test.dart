import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_editor_session_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';

typedef _LiveFields = ({
  AdminEditorSnapshot snapshot,
  AdminSubmission remote,
  AdminFieldWriteIntent? fieldWriteIntent,
});

void main() {
  const account = AdminEditorSessionHarness.accountA;
  const version = '2026-10-27T12:30:00.123456+00:00';
  const nextVersion = '2026-10-27T12:30:01.654321+00:00';
  const attempt = '11111111-1111-4111-8111-111111111111';
  const changed = AdminContentSubmissionApiException(
    statusCode: 409,
    code: 'SUBMISSION_CHANGED',
    message: 'The conditional write updated no row.',
  );
  const validation = AdminContentSubmissionApiException(
    statusCode: 400,
    code: 'VALIDATION_ERROR',
    message: 'Rejected before dispatch.',
  );
  final a = AdminEditorSnapshot(
    category: ContentCategory.history,
    city: 'Campobasso',
    name: 'Captured A',
  );
  final b = a.copyWith(name: 'Newer B', latitudeText: '-');
  final intent = AdminFieldWriteIntent(
    kind: AdminFieldWriteKind.update,
    attemptId: attempt,
    snapshot: a,
    expectedModifiedAt: version,
  );
  late AdminEditorSessionHarness local;
  late FakeAdminContentSubmissionRepository remote;
  late FakeContentSubmissionRepository content;
  late AdminSubmissionEditorViewModel vm;
  late ControllableAdminAuth auth;
  late _LiveFields unresolved;
  _LiveFields? seed;
  late AdminSubmission original;

  setUp(() async {
    addTearDown(installCommandTestReporting(MockLogger()));
    local = AdminEditorSessionHarness();
    auth = startAdminEditorAuth();
    await auth.settle();
    remote = FakeAdminContentSubmissionRepository();
    content = FakeContentSubmissionRepository();
    original = sampleAdminSubmission(
      name: 'Original',
      description: null,
      modifiedAtToken: version,
    );
    seed = (
      snapshot: AdminEditorSnapshot.fromSubmission(original),
      remote: original,
      fieldWriteIntent: null,
    );
    unresolved = (snapshot: b, remote: original, fieldWriteIntent: intent);
    remote.getByIdResults[1] = Result.success(original);
    vm = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: content,
      editorSession: local.session,
      auth: auth.viewModel,
    );
  });
  tearDown(() => vm.dispose());

  Future<Result<void>> openExisting({int id = 1}) async {
    final result = vm.activate(accountId: account, submissionId: id);
    final activation = vm.activation;
    if (result is! Success<void> ||
        activation == null ||
        local.session.state?.remoteBaseline != null ||
        id != 1) {
      return result;
    }
    final fields = seed;
    if (fields == null) return result;
    final token = local.session.admitHydration()!;
    local.session.acceptHydration(token, fields.remote);
    final pending = fields.fieldWriteIntent;
    if (pending != null) {
      local.session.beginFieldWrite(pending, activation: activation);
    }
    local.session.setSnapshot(fields.snapshot, activation: activation);
    return result;
  }

  group('first Update refusal and ambiguous outcomes', () {
    const refusal = AdminChangeNotDispatched(FormatException('Credential'));
    for (final (label, error) in [
      ('transport timeout', TimeoutException('No response')),
      ('response decoding', const FormatException('Update response')),
    ]) {
      test('$label retains the potentially transmitted intent', () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        vm.fields.setName('New fields', activation: vm.activation);
        remote.updateResult = Result.error(error);
        expect(vm.save.request(activation: vm.activation), isTrue);
        await settleEditorRequest(admitted: true);
        expect(vm.block, isA<AdminEditorUnknownOutcome>());
        expect(vm.save.canRequestReadBack, isTrue);
        expect(remote.updateIds, [1]);
        expect(
          local.session.state!.fieldWriteIntent!.snapshot.name,
          'New fields',
        );
      });
    }

    test(
      'a previously attempted Update retains its intent on later refusal',
      () async {
        seed = unresolved;
        await openExisting();
        expect(vm.save.requestReadBack(activation: vm.activation), isTrue);
        await settleEditorRequest(admitted: true);
        expect(vm.save.canResume, isTrue);
        remote.updateResult = const Result.error(refusal);
        expect(
          vm.save.request(activation: vm.activation, resumeCaptured: true),
          isTrue,
        );
        await settleEditorRequest(admitted: true);
        expect(vm.block, isA<AdminEditorUnknownOutcome>());
        expect(vm.save.canRequestReadBack, isTrue);
        expect(remote.updateIds, [1]);
        expect(local.session.state!.fieldWriteIntent, intent);
        expect(vm.fields.name, b.name);
      },
    );
  });

  test(
    'retired refresh cannot affect an editor reopened from the server',
    () async {
      await openExisting();
      final activation = vm.activation!;
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      final original = local.session.state!;
      expect(vm.save.canRequest, isTrue);
      expect(original.acceptedRemoteRevision, isNotNull);
      final entered = Completer<void>();
      final read = Completer<Result<AdminSubmission>>();
      remote.onGetById = (_) {
        entered.complete();
        return read.future;
      };
      var sourceActive = true;
      expect(
        vm.requestLoad(activation: activation, ownerValid: () => sourceActive),
        isTrue,
      );
      await entered.future;
      sourceActive = false;
      read.complete(
        Result.success(
          sampleAdminSubmission(
            name: 'Retired read',
            modifiedAtToken: nextVersion,
          ),
        ),
      );
      await settleEditorRequest(admitted: true);
      expect(await openExisting(), isA<Success<void>>());
      expect(vm.activation, same(activation));
      expect(vm.fields.name, original.current.name);
      expect(vm.block?.comparison, isNull);
      expect(local.session.state!.acceptedRemoteRevision, isNull);
      expect(vm.save.canRequest, isFalse);
      expect(vm.block, isA<AdminEditorUnread>());
      expect(vm.operations.canAdmit, isTrue);
      remote.onGetById = null;
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      expect(vm.save.canRequest, isTrue);
    },
  );

  group('explicit stale recovery', () {
    setUp(() {
      seed = (snapshot: a, remote: original, fieldWriteIntent: null);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Remote W',
          description: null,
          modifiedAtToken: nextVersion,
        ),
      );
    });

    test(
      'Keep changes only R and new Save captures W, never display metadata',
      () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        final observation = vm.block!.comparison!;
        expect(vm.save.canRequest, isFalse);
        expect(
          vm.requestReconcile(
            observation,
            acceptRemote: false,
            activation: vm.activation,
          ),
          isTrue,
        );
        await settleEditorRequest(admitted: true);
        expect(local.session.state!.current, a);
        expect(local.session.state!.current, a);
        expect(
          local.session.state!.remoteBaseline!.modifiedAtToken,
          nextVersion,
        );
        expect(remote.updateIds, isEmpty);
        remote.updateResult = Result.success(
          sampleAdminSubmission(
            name: a.name!,
            description: null,
            modifiedAtToken: nextVersion,
          ),
        );
        remote.getByIdResults[1] = remote.updateResult;
        await settleEditorRequest(
          admitted: vm.save.request(activation: vm.activation),
        );
        expect(remote.updateExpectedModifiedAt, [nextVersion]);
        expect(remote.updateInputs.single.name, a.name);
      },
    );

    test(
      'unresolved A/V cannot use observed W until existing read-back settlement',
      () async {
        seed = unresolved;
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        final observation = vm.block!.comparison!;
        expect(
          vm.requestReconcile(
            observation,
            acceptRemote: false,
            activation: vm.activation,
          ),
          isFalse,
        );
        expect(vm.save.request(activation: vm.activation), isFalse);
        expect(remote.updateIds, isEmpty);
        await settleEditorRequest(
          admitted: vm.save.requestReadBack(activation: vm.activation),
        );
        expect(local.session.state!.fieldWriteIntent, isNull);
        expect(vm.save.canRequest, isFalse);
      },
    );

    test('typing and replacement invalidate observations '
        'including A1 B A2', () async {
      await openExisting();
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      final first = vm.block!.comparison!;
      final activation = vm.activation;
      vm.fields.setName('new local', activation: activation);
      expect(
        vm.requestReconcile(first, acceptRemote: true, activation: activation),
        isFalse,
      );

      await openExisting(id: 2);
      await openExisting();
      expect(
        vm.requestReconcile(first, acceptRemote: true, activation: activation),
        isFalse,
      );
      expect(vm.fields.name, 'new local');
    });

    test(
      'W to X conditional rejection preserves local fields without retry',
      () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        await settleEditorRequest(
          admitted: vm.requestReconcile(
            vm.block!.comparison!,
            acceptRemote: false,
            activation: vm.activation,
          ),
        );
        remote.updateResult = const Result.error(changed);
        await settleEditorRequest(
          admitted: vm.save.request(activation: vm.activation),
        );
        expect(remote.updateExpectedModifiedAt, [nextVersion]);
        expect(vm.fields.name, a.name);
        expect(vm.save.canRequest, isFalse);
        expect(local.session.state!.current, a);
      },
    );

    test('Accept forgets the time error of the replaced fields', () async {
      await openExisting();
      vm
        ..fields.setStartCalendarDate(
          EventCalendarDate(2026, 8, 25),
          activation: vm.activation,
        )
        ..fields.setEndCalendarDate(
          EventCalendarDate(2026, 8, 24),
          activation: vm.activation,
        );
      expect(vm.fields.eventTimeIssue, isNotNull);
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      await settleEditorRequest(
        admitted: vm.requestReconcile(
          vm.block!.comparison!,
          acceptRemote: true,
          activation: vm.activation,
        ),
      );
      expect(vm.fields.eventTimeIssue, isNull);
      expect(vm.save.canRequest, isTrue);
    });

    test('a choice ends the explanation and the block in one update', () async {
      await openExisting();
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      final updates = <(bool explained, bool blocked, bool canSave)>[];
      vm.addListener(
        () => updates.add((
          vm.block != null,
          vm.changesBlocked,
          vm.save.canRequest,
        )),
      );
      await settleEditorRequest(
        admitted: vm.requestReconcile(
          vm.block!.comparison!,
          acceptRemote: true,
          activation: vm.activation,
        ),
      );
      // The choice itself keeps its reservation for one more update.
      expect(updates, [
        (true, true, false),
        (false, false, false),
        (false, false, true),
      ]);
    });

    test('Accept then no-op Save skips field Update', () async {
      await openExisting();
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      await settleEditorRequest(
        admitted: vm.requestReconcile(
          vm.block!.comparison!,
          acceptRemote: true,
          activation: vm.activation,
        ),
      );
      final admitted = vm.save.request(activation: vm.activation);
      expect(admitted, isTrue);
      await settleEditorRequest(admitted: admitted);
      expect(vm.operations.save.snapshot.data, isA<Success<void>>());
      expect(vm.save.progress, AdminSaveProgress.completed);
      expect(remote.updateIds, isEmpty);
      expect(local.session.state!.current.name, 'Remote W');
    });

    test(
      'new observation admission invalidates W before choice or Save entry',
      () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        final observation = vm.block!.comparison!;
        final read = Completer<Result<AdminSubmission>>();
        remote.onGetById = (_) => read.future;
        expect(vm.requestLoad(activation: vm.activation), isTrue);
        expect(
          vm.requestReconcile(
            observation,
            acceptRemote: false,
            activation: vm.activation,
          ),
          isFalse,
        );
        read.complete(Result.error(Exception('offline')));
        await settleEditorRequest(admitted: true);
        expect(vm.block?.comparison, isNull);
        expect(vm.save.canRequest, isFalse);
        expect(vm.fields.name, a.name);
        expect(remote.updateIds, isEmpty);
      },
    );

    test(
      'accepted W is rechecked after synchronous Save notification',
      () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        await settleEditorRequest(
          admitted: vm.requestReconcile(
            vm.block!.comparison!,
            acceptRemote: false,
            activation: vm.activation,
          ),
        );
        var revoked = false;
        void supersede() {
          if (!revoked && vm.operations.save.isRunning) {
            revoked = true;
            local.session.admitHydration();
          }
        }

        vm.addListener(supersede);
        await settleEditorRequest(
          admitted: vm.save.request(activation: vm.activation),
        );
        vm.removeListener(supersede);
        expect(revoked, isTrue);
        expect(remote.updateIds, isEmpty);
        expect(vm.fields.name, a.name);
      },
    );

    test('changed Create adoption requires deliberate choice '
        'even when R already equals remote', () async {
      seed = null;
      vm.activate(accountId: account);
      final activation = vm.activation;
      vm
        ..fields.setName(a.name, activation: activation)
        ..fields.setCity(a.city, activation: activation);
      remote.createResult = remote.getByIdResults[1]!;
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation),
      );
      expect(vm.submissionId, 1);
      expect(vm.fields.name, a.name);
      expect(vm.save.canRequest, isFalse);
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      expect(vm.block?.comparison, isNotNull);
      expect(vm.save.canRequest, isFalse);
      expect(remote.createInputs, hasLength(1));
      expect(remote.updateIds, isEmpty);
      await settleEditorRequest(
        admitted: vm.requestReconcile(
          vm.block!.comparison!,
          acceptRemote: false,
          activation: vm.activation,
        ),
      );
      expect(vm.save.canRequest, isTrue);
      expect(local.session.state!.remoteBaseline!.modifiedAtToken, nextVersion);
    });

    for (final invalid in ['token', 'target', 'missingToken']) {
      test(
        'invalid $invalid detail grants no recovery or Save authority',
        () async {
          await openExisting();
          remote.getByIdResults[1] = Result.success(
            sampleAdminSubmission(
              id: invalid == 'target' ? 2 : 1,
              modifiedAtToken: invalid == 'token'
                  ? 'invalid'
                  : (invalid == 'missingToken' ? null : nextVersion),
            ),
          );
          await settleEditorRequest(
            admitted: vm.requestLoad(activation: vm.activation),
          );
          expect(vm.block?.comparison, isNull);
          expect(vm.block, isA<AdminEditorDetailUnusable>());
          expect(vm.save.canRequest, isFalse);
          expect(vm.fields.name, a.name);
          expect(remote.updateIds, isEmpty);
        },
      );
    }

    test(
      'authorization loss after field dispatch retains uncertain intent',
      () async {
        await openExisting();
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        await settleEditorRequest(
          admitted: vm.requestReconcile(
            vm.block!.comparison!,
            acceptRemote: false,
            activation: vm.activation,
          ),
        );
        remote.updateResult = const Result.error(
          AdminContentSubmissionApiException(
            statusCode: 403,
            code: 'FORBIDDEN',
            message: 'Denied',
          ),
        );
        await settleEditorRequest(
          admitted: vm.save.request(activation: vm.activation),
        );
        final original = local.session.state!.fieldWriteIntent;
        expect(original, isNotNull);
        expect(original!.expectedModifiedAt, nextVersion);
        expect(vm.block, isA<AdminEditorAccessDenied>());
        expect(vm.save.canRequest, isFalse);
        await settleEditorRequest(
          admitted: vm.save.requestReadBack(activation: vm.activation),
        );
        expect(vm.block, isA<AdminEditorUnknownOutcome>());
        expect(local.session.state!.fieldWriteIntent, original);
        expect(remote.updateExpectedModifiedAt, [nextVersion]);
      },
    );

    for (final statusCode in [401, 403, 404]) {
      test('classified $statusCode read keeps fields '
          'and never settles unknown intent', () async {
        seed = unresolved;
        await openExisting();
        remote.getByIdResults[1] = Result.error(
          AdminContentSubmissionApiException(
            statusCode: statusCode,
            code: statusCode == 404 ? 'NOT_FOUND' : 'FORBIDDEN',
            message: 'Unavailable',
          ),
        );
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: vm.activation),
        );
        expect(
          vm.block,
          statusCode == 404
              ? isA<AdminEditorRemoteMissing>()
              : isA<AdminEditorAccessDenied>(),
        );
        expect(vm.save.canRequest, isFalse);
        expect(local.session.state!.fieldWriteIntent, intent);
        expect(vm.fields.name, b.name);
        expect(remote.updateIds, isEmpty);
      });
    }
  });

  test(
    'fresh conditional rejection settles only A and preserves newer B',
    () async {
      await openExisting();
      final activation = vm.activation;
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      vm.fields.setName(a.name, activation: activation);
      final request = Completer<Result<AdminSubmission>>();
      remote.pendingUpdate = request;
      expect(vm.save.request(activation: activation), isTrue);
      await settleEditorRequest(admitted: true);
      vm
        ..fields.setName(b.name, activation: activation)
        ..fields.setLatitudeText(b.latitudeText, activation: activation);

      request.complete(const Result.error(changed));
      await settleEditorRequest(admitted: true);

      expect(local.session.state!.fieldWriteIntent, isNull);
      expect(local.session.state!.current, b);
      expect(local.session.state!.remoteBaseline!.modifiedAtToken, version);
      expect(vm.block, isA<AdminEditorRemoteChanged>());
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      expect(vm.save.request(activation: activation), isFalse);
      expect(remote.updateExpectedModifiedAt, [version]);

      // Compatible fresh authority, rather than settlement, permits later B.
      remote.pendingUpdate = null;
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Original',
          description: null,
          modifiedAtToken: nextVersion,
        ),
      );
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      expect(vm.fields.name, b.name);
      expect(vm.save.canRequest, isTrue);
      vm.fields.setLatitudeText('', activation: activation);
      final savedB = sampleAdminSubmission(
        name: b.name!,
        description: null,
        modifiedAtToken: nextVersion,
      );
      remote.updateResult = Result.success(savedB);
      remote.getByIdResults[1] = Result.success(savedB);
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation),
      );
      expect(remote.updateInputs.map((input) => input.name), [a.name, b.name]);
      expect(remote.updateExpectedModifiedAt, [version, nextVersion]);
    },
  );

  for (final failure in [
    validation,
    const AdminContentSubmissionApiException(
      statusCode: 422,
      code: 'START_DATE_REQUIRED',
      message: 'No dispatch.',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 409,
      code: 'INVALID_STATUS_TRANSITION',
      message: 'No pending row.',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 404,
      code: 'NOT_FOUND',
      message: 'No matching parent.',
    ),
  ]) {
    test('fresh ${failure.code} settles without borrowing stale V', () async {
      await openExisting();
      final activation = vm.activation;
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      vm.fields.setName(a.name, activation: activation);
      remote.updateResult = Result.error(failure);
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation),
      );
      expect(local.session.state!.fieldWriteIntent, isNull);
      expect(vm.fields.name, a.name);
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      expect(vm.save.request(activation: activation), isFalse);
      expect(remote.updateIds, [1]);
    });
  }

  for (final failure in [
    validation,
    const AdminContentSubmissionApiException(
      statusCode: 422,
      code: 'ADMIN_PROFILE_INCOMPLETE',
      message: 'Profile rejected before Create.',
    ),
  ]) {
    test(
      'fresh Create ${failure.code} permits correction under same UUID',
      () async {
        seed = null;
        vm.activate(accountId: account);
        final activation = vm.activation;
        final uuid = vm.sessionId;
        vm
          ..fields.setName(a.name, activation: activation)
          ..fields.setCity(a.city, activation: activation)
          ..fields.setCategory(a.category, activation: activation);
        remote.createResult = Result.error(failure);
        await settleEditorRequest(
          admitted: vm.save.request(activation: activation),
        );
        expect(local.session.state!.fieldWriteIntent, isNull);
        expect(vm.save.canRequest, isTrue);
        expect(vm.save.canResume, isFalse);
        expect(vm.sessionId, uuid);
        vm.fields.setName('Corrected B', activation: activation);
        final saved = sampleAdminSubmission(
          name: 'Corrected B',
          description: null,
          modifiedAtToken: nextVersion,
        );
        remote.createResult = Result.success(saved);
        remote.getByIdResults[1] = Result.success(saved);
        await settleEditorRequest(
          admitted: vm.save.request(activation: activation),
        );
        expect(remote.createClientSubmissionIds, [uuid, uuid]);
        expect(remote.createInputs.map((input) => input.name), [
          a.name,
          'Corrected B',
        ]);
        expect(vm.submissionId, 1);
        expect(vm.save.progress, AdminSaveProgress.completed);
      },
    );
  }

  test('safely settled intent cannot reappear on VM reconstruction', () async {
    await openExisting();
    final activation = vm.activation;
    await settleEditorRequest(admitted: vm.requestLoad(activation: activation));
    vm.fields.setName(a.name, activation: activation);
    remote.updateResult = const Result.error(changed);
    await settleEditorRequest(
      admitted: vm.save.request(activation: activation),
    );
    expect(local.session.state!.fieldWriteIntent, isNull);
    vm.dispose();
    local = AdminEditorSessionHarness();
    vm = AdminSubmissionEditorViewModel(
      repository: remote,
      contentSubmissionRepository: content,
      editorSession: local.session,
      auth: auth.viewModel,
    );
    await openExisting();
    expect(local.session.state!.fieldWriteIntent, isNull);
    expect(vm.save.canResume, isFalse);
    expect(remote.updateIds, [1]);
    await settleEditorRequest(
      admitted: vm.requestLoad(activation: vm.activation),
    );
    expect(vm.fields.name, 'Original');
  });

  for (final failure in <Exception>[
    TimeoutException('transport deadline'),
    Exception('network failure'),
    const FormatException('malformed response after possible commit'),
    const AdminContentSubmissionApiException(
      statusCode: 400,
      code: 'UNRECOGNIZED_ERROR',
      message: 'Not proven.',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 409,
      code: 'UNRECOGNIZED_ERROR',
      message: 'Not proven.',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 500,
      code: 'VALIDATION_ERROR',
      message: 'Wrong endpoint semantics.',
    ),
  ]) {
    test(
      'ambiguous $failure retains the original Update in the editor',
      () async {
        await openExisting();
        final activation = vm.activation;
        await settleEditorRequest(
          admitted: vm.requestLoad(activation: activation),
        );
        vm.fields.setName(a.name, activation: activation);
        remote.updateResult = Result.error(failure);
        await settleEditorRequest(
          admitted: vm.save.request(activation: activation),
        );
        expect(local.session.state!.fieldWriteIntent!.snapshot, a);
        expect(
          local.session.state!.fieldWriteIntent!.expectedModifiedAt,
          version,
        );
        expect(vm.block, isA<AdminEditorUnknownOutcome>());
        expect(vm.save.canRequest, isFalse);
        expect(vm.save.canRequestReadBack, isTrue);
      },
    );
  }

  for (final failure in [changed, validation]) {
    test('retried Update current ${failure.code} '
        'does not prove older non-application', () async {
      seed = unresolved;
      await openExisting();
      final activation = vm.activation;
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: activation),
      );
      expect(vm.save.canResume, isTrue);
      remote.updateResult = Result.error(failure);
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation, resumeCaptured: true),
      );
      expect(local.session.state!.fieldWriteIntent, intent);
      expect(local.session.state!.current, b);
      expect(vm.save.canRequestReadBack, isTrue);
      expect(vm.save.canResume, isFalse);
      expect(vm.block, isA<AdminEditorUnknownOutcome>());
    });
  }

  test('explicit Create continuation replays A with the same UUID', () async {
    seed = null;
    vm.activate(accountId: account);
    final activation = vm.activation;
    final uuid = vm.sessionId;
    vm
      ..fields.setName(a.name, activation: activation)
      ..fields.setCity(a.city, activation: activation)
      ..fields.setCategory(a.category, activation: activation);
    remote.createResult = Result.error(
      TimeoutException('response may be lost'),
    );
    await settleEditorRequest(
      admitted: vm.save.request(activation: activation),
    );
    final pending = local.session.state!.fieldWriteIntent;
    expect(pending, isNotNull);
    vm
      ..fields.setName(b.name, activation: activation)
      ..fields.setLatitudeText('-', activation: activation);

    final savedA = sampleAdminSubmission(
      name: a.name!,
      description: null,
      modifiedAtToken: nextVersion,
    );
    remote.createResult = Result.success(savedA);
    remote.getByIdResults[1] = Result.success(savedA);
    await settleEditorRequest(
      admitted: vm.save.request(activation: activation, resumeCaptured: true),
    );
    expect(remote.createClientSubmissionIds, [uuid, uuid]);
    expect(remote.createInputs.map((input) => input.name), [a.name, a.name]);
    expect(vm.fields.name, b.name);
    expect(vm.fields.latitudeText, '-');
    expect(vm.submissionId, 1);
  });

  test(
    'unchanged V read-back allows one explicit original A/V retry',
    () async {
      seed = unresolved;
      await openExisting();
      final activation = vm.activation;
      expect(remote.updateIds, isEmpty);
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: activation),
      );
      expect(remote.updateIds, isEmpty);
      expect(vm.save.canResume, isTrue);
      expect(vm.save.request(activation: activation), isFalse);
      final savedA = sampleAdminSubmission(
        name: a.name!,
        description: null,
        modifiedAtToken: nextVersion,
      );
      remote.updateResult = Result.success(savedA);
      remote.getByIdResults[1] = Result.success(savedA);
      expect(
        vm.save.request(activation: activation, resumeCaptured: true),
        isTrue,
      );
      expect(
        vm.save.request(activation: activation, resumeCaptured: true),
        isFalse,
      );
      await settleEditorRequest(admitted: true);
      expect(remote.updateInputs.single.name, a.name);
      expect(remote.updateExpectedModifiedAt, [version]);
      expect(local.session.state!.current, b);
      expect(local.session.state!.fieldWriteIntent, isNull);
      expect(local.session.state!.remoteBaseline!.modifiedAtToken, nextVersion);
      expect(vm.save.progress, AdminSaveProgress.completed);
    },
  );

  test(
    'retry conflict reads back an original winning A without resending B',
    () async {
      seed = unresolved;
      await openExisting();
      final activation = vm.activation;
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: activation),
      );
      remote.updateResult = const Result.error(changed);
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation, resumeCaptured: true),
      );
      expect(local.session.state!.fieldWriteIntent, intent);
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: a.name!,
          description: null,
          modifiedAtToken: nextVersion,
        ),
      );
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: activation),
      );
      expect(remote.updateIds, [1]);
      expect(remote.updateExpectedModifiedAt, [version]);
      expect(local.session.state!.fieldWriteIntent, isNull);
      expect(local.session.state!.current, b);
      expect(vm.fields.name, b.name);
      expect(local.session.state!.remoteBaseline!.snapshot, a);
      expect(local.session.state!.remoteBaseline!.modifiedAtToken, nextVersion);
    },
  );

  test('read-back of A preserves newer C/P and uses observed token', () async {
    seed = unresolved;
    await openExisting();
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: a.name!,
        description: null,
        modifiedAtToken: nextVersion,
      ),
    );
    await settleEditorRequest(
      admitted: vm.save.requestReadBack(activation: vm.activation),
    );
    expect(local.session.state!.current, b);
    expect(local.session.state!.current, b);
    expect(local.session.state!.fieldWriteIntent, isNull);
    expect(local.session.state!.remoteBaseline!.modifiedAtToken, nextVersion);
    expect(remote.updateIds, isEmpty);
  });

  test('different advanced projection fences A '
      'without enabling fresh-token overwrite', () async {
    seed = unresolved;
    await openExisting();
    final activation = vm.activation;
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Other moderator',
        description: null,
        modifiedAtToken: nextVersion,
      ),
    );
    await settleEditorRequest(
      admitted: vm.save.requestReadBack(activation: activation),
    );
    expect(local.session.state!.fieldWriteIntent, isNull);
    expect(vm.save.canRequest, isFalse);
    expect(vm.save.canResume, isFalse);
    expect(vm.block, isA<AdminEditorRemoteChanged>());
    expect(vm.fields.name, b.name);

    expect(local.session.state!.current, b);
    expect(remote.updateIds, isEmpty);
  });

  for (final status in [
    AdminSubmissionStatus.accepted,
    AdminSubmissionStatus.rejected,
  ]) {
    test('finalized ${status.name} read-back cannot mutate', () async {
      seed = unresolved;
      await openExisting();
      final activation = vm.activation;
      remote.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: a.name!,
          description: null,
          modifiedAtToken: version,
          status: status,
        ),
      );
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: activation),
      );
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      expect(local.session.state!.fieldWriteIntent, intent);
      expect(vm.fields.name, b.name);
      expect(remote.updateIds, isEmpty);
    });
  }

  for (final failure in <Exception>[
    Exception('read transport failure'),
    const AdminContentSubmissionApiException(
      statusCode: 404,
      code: 'NOT_FOUND',
      message: 'Read target missing',
    ),
  ]) {
    test('read-back $failure retains the unresolved intent', () async {
      seed = unresolved;
      await openExisting();
      remote.getByIdResults[1] = Result.error(failure);
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: vm.activation),
      );
      expect(local.session.state!.fieldWriteIntent, intent);
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      expect(
        vm.block,
        failure is AdminContentSubmissionApiException
            ? isA<AdminEditorRemoteMissing>()
            : isA<AdminEditorUnread>(),
      );
      expect(local.session.state!.current, b);
      expect(remote.updateIds, isEmpty);
    });
  }

  test('incompatible imported provenance cannot authorize A/V retry', () async {
    seed = unresolved;
    await openExisting();
    remote.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Original',
        description: null,
        modifiedAtToken: version,
        imported: true,
      ),
    );
    await settleEditorRequest(
      admitted: vm.save.requestReadBack(activation: vm.activation),
    );
    expect(local.session.state!.fieldWriteIntent, intent);
    expect(vm.save.canResume, isFalse);
    expect(vm.save.canRequest, isFalse);
    expect(vm.block, isA<AdminEditorDetailUnusable>());
    expect(remote.updateIds, isEmpty);
  });

  test('observing equal A at V does not authorize changed B', () async {
    final noOp = AdminFieldWriteIntent(
      kind: AdminFieldWriteKind.update,
      attemptId: attempt,
      snapshot: AdminEditorSnapshot.fromSubmission(original),
      expectedModifiedAt: version,
    );
    seed = (snapshot: a, remote: original, fieldWriteIntent: noOp);
    await openExisting();
    final activation = vm.activation;
    await settleEditorRequest(
      admitted: vm.save.requestReadBack(activation: activation),
    );
    expect(local.session.state!.fieldWriteIntent, noOp);
    expect(local.session.state!.remoteBaseline!.modifiedAtToken, version);
    expect(vm.block, isA<AdminEditorUnknownOutcome>());
    expect(vm.save.canRequest, isFalse);
    expect(vm.save.request(activation: activation), isFalse);
    expect(vm.save.canResume, isTrue);
    expect(remote.updateIds, isEmpty);
  });

  test(
    'editor replacement loses old intent and never automatically dispatches',
    () async {
      seed = unresolved;
      await openExisting();
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: vm.activation),
      );
      expect(vm.save.canResume, isTrue);
      vm.dispose();
      vm = AdminSubmissionEditorViewModel(
        repository: remote,
        contentSubmissionRepository: content,
        editorSession: local.session,
        auth: auth.viewModel,
      );
      await openExisting();
      expect(vm.save.canRequest, isFalse);
      expect(vm.save.canResume, isFalse);
      expect(remote.updateIds, isEmpty);
      expect(local.session.state!.fieldWriteIntent, intent);
    },
  );

  for (final originalWins in [false, true]) {
    test('explicit retry with physically outstanding original A: '
        'original wins=$originalWins', () async {
      await openExisting();
      final activation = vm.activation;
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: activation),
      );
      vm.fields.setName(a.name, activation: activation);
      final original = Completer<Result<AdminSubmission>>();
      remote.pendingUpdate = original;
      await settleEditorRequest(
        admitted: vm.save.request(activation: activation),
      );
      vm
        ..fields.setName(b.name, activation: activation)
        ..fields.setLatitudeText(b.latitudeText, activation: activation);

      // The client times out while the original request can still commit.
      original.complete(Result.error(TimeoutException('response lost')));
      await settleEditorRequest(admitted: true);
      final resumed = activation;
      await settleEditorRequest(
        admitted: vm.save.requestReadBack(activation: resumed),
      );
      expect(vm.save.canResume, isTrue);
      final appliedA = sampleAdminSubmission(
        name: a.name!,
        description: null,
        modifiedAtToken: nextVersion,
      );
      remote.pendingUpdate = null;
      if (originalWins) {
        remote.updateResult = const Result.error(changed);
        await settleEditorRequest(
          admitted: vm.save.request(activation: resumed, resumeCaptured: true),
        );
        expect(vm.save.canRequestReadBack, isTrue);
        remote.getByIdResults[1] = Result.success(appliedA);
        await settleEditorRequest(
          admitted: vm.save.requestReadBack(activation: resumed),
        );
      } else {
        remote.updateResult = Result.success(appliedA);
        remote.getByIdResults[1] = Result.success(appliedA);
        await settleEditorRequest(
          admitted: vm.save.request(activation: resumed, resumeCaptured: true),
        );
      }
      // The repository fake models delivery order only. Real PostgreSQL
      // contract tests establish which conditional write can actually win.
      expect(remote.updateInputs.map((input) => input.name), [a.name, a.name]);
      expect(remote.updateExpectedModifiedAt, [version, version]);
      expect(local.session.state!.current, b);
      expect(local.session.state!.fieldWriteIntent, isNull);
      expect(local.session.state!.remoteBaseline!.modifiedAtToken, nextVersion);
      expect(vm.isActivationCurrent(resumed), isTrue);
      expect(vm.save.progress, AdminSaveProgress.completed);
    });
  }
}
