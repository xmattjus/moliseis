import 'dart:async';

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'admin_editor_opener.dart';
import 'admin_editor_session_harness.dart';
import 'command_test_support.dart';
import 'fake_image_picker.dart';
import 'fake_repositories.dart';
import 'mock_gotrue_client.dart';

/// Controlled real editor owner shared by admission and receipt regressions.
final class AdminEditorCommandHarness {
  AdminEditorCommandHarness() {
    group = AdminEventMergeGroup(
      name: 'name',
      providerChanged: true,
      moderatorChanged: false,
      apply: true,
      overwrite: true,
      base: const {},
      source: const {},
      moderated: const {},
      current: const {'name': 'Canonical name'},
    );
    submission = sampleAdminSubmission(
      startDate: DateTime.utc(2026, 10, 2),
      targetEventId: 42,
      externalEvent: AdminExternalEvent(
        recordId: 5,
        snapshotHash: 'source-hash',
        snapshotVersion: 1,
        snapshot: const {},
        mode: AdminExternalEventMode.update,
        eventId: 42,
      ),
      assets: const [
        AdminSubmissionAsset(
          id: 7,
          url: 'https://example.com/asset.jpg',
          width: 1,
          height: 1,
        ),
      ],
    );
    preview = AdminEventMergePreview(
      targetEventId: 42,
      submissionVersionToken: 'opaque-submission',
      eventVersionToken: 'opaque-event',
      groups: [group],
    );
    repository = FakeAdminContentSubmissionRepository(
      getByIdResults: {1: Result.success(submission)},
    )..previewResult = Result.success(preview);
    repository
      ..echoWrites = true
      ..onGetByIdEntry = (_) {
        // The reservation, not the call, tells a Load from a Save's refresh.
        if (owner.loading) {
          _loadReads++;
        } else if (owner.isSaveRunning) {
          saveRefreshes++;
        }
      };
    content = FakeContentSubmissionRepository();
    picker = FakeImagePicker(onPickImage: () => pickerGate.future);
    owner = AdminSubmissionEditorViewModel(
      repository: repository,
      contentSubmissionRepository: content,
      imagePicker: picker,
      editorSession: AdminEditorSession(),
      auth: auth.viewModel,
    );
  }

  static const laneNames = [
    'Ld',
    'Sv',
    'Rj',
    'Pr',
    'Ln',
    'Ap',
    'Kc',
    'Aa',
    'Da',
    'Pv',
    'Fc',
  ];

  final ControllableAdminAuth auth = startAdminEditorAuth();
  late final AdminSubmissionEditorViewModel owner;

  /// Captured when the editor opened; requests keep acting for it.
  late final AdminEditorActivation activation;
  late final FakeAdminContentSubmissionRepository repository;
  late final FakeContentSubmissionRepository content;
  late final FakeImagePicker picker;
  late final AdminSubmission submission;
  late final AdminEventMergeGroup group;
  late final AdminEventMergePreview preview;
  int _loadReads = 0;

  /// Association refreshes, the only remote entry of a Save without changes.
  int saveRefreshes = 0;
  final loadGate = Completer<Result<AdminSubmission>>();
  final refreshGate = Completer<Result<AdminSubmission>>();
  final updateGate = Completer<Result<AdminSubmission>>();
  final rejectGate = Completer<Result<void>>();
  final promoteGate = Completer<Result<AdminSubmissionPromotion>>();
  final linkGate = Completer<Result<AdminEventResolution>>();
  final applyGate = Completer<Result<AdminEventResolution>>();
  final previewGate = Completer<Result<AdminEventMergePreview>>();
  final candidatesGate = Completer<Result<AdminEventCandidates>>();
  final deleteGate = Completer<Result<void>>();
  final pickerGate = Completer<XFile?>();

  /// Authorizes and activates submission 1 without starting remote work.
  Future<void> open() async {
    await auth.settle();
    expect(
      owner.activate(
        accountId: AdminEditorSessionHarness.accountA,
        submissionId: 1,
      ),
      isA<Success<void>>(),
    );
    activation = owner.activation!;
  }

  /// Opens, hydrates and installs a valid preview before barriers are attached.
  Future<void> initialize() async {
    await open();
    await settleEditorRequest(
      admitted: owner.requestLoad(activation: activation),
    );
    await settleEditorRequest(
      admitted: owner.requestPreview(activation: activation),
    );
  }

  /// Installs independent physical barriers without replacing repository fakes.
  void hold() {
    repository.onGetById = (id) => owner.loading
        ? loadGate.future
        : owner.isSaveRunning
        ? refreshGate.future
        : Future.value(repository.getByIdResults[id]);
    repository.pendingUpdate = updateGate;
    repository.pendingReject = rejectGate;
    repository.pendingPromote = promoteGate;
    repository.onLink =
        (_, _, {acknowledgeCurrentSource, expectedSourceHash}) =>
            linkGate.future;
    repository.pendingApply = applyGate;
    repository.pendingPreview = previewGate;
    repository.onEventCandidates = (_, _, _) => candidatesGate.future;
    repository.pendingDeleteAsset = deleteGate;
  }

  List<bool Function()> get requests => [
    () => owner.requestLoad(activation: activation),
    () => owner.requestSave(activation: activation),
    () => owner.requestReject(activation: activation),
    () => owner.requestPromote(
      AdminPromotionTarget.event,
      activation: activation,
    ),
    () => owner.requestLink(42, activation: activation),
    () => owner.requestApply(activation: activation),
    () => owner.requestKeepCurrent(group, activation: activation),
    () => owner.requestAddAsset(activation: activation),
    () => owner.requestDeleteAsset(7, activation: activation),
    () => owner.requestPreview(activation: activation),
    () => owner.requestFindCandidates(activation: activation),
  ];

  List<commands.CommandResult<void, Result<dynamic>?>> get snapshots => [
    owner.loadSnapshot,
    owner.saveSnapshot,
    owner.rejectSnapshot,
    owner.promoteSnapshot,
    owner.linkSnapshot,
    owner.applySnapshot,
    owner.keepCurrentSnapshot,
    owner.addAssetSnapshot,
    owner.deleteAssetSnapshot,
    owner.previewSnapshot,
    owner.findCandidatesSnapshot,
  ];

  List<int?> get executionIds => [
    owner.loadExecutionId,
    owner.saveExecutionId,
    owner.rejectExecutionId,
    owner.promoteExecutionId,
    owner.linkExecutionId,
    owner.applyExecutionId,
    owner.keepCurrentExecutionId,
    owner.addAssetExecutionId,
    owner.deleteAssetExecutionId,
    owner.previewExecutionId,
    owner.findCandidatesExecutionId,
  ];

  /// Physical calls in matrix order; excludes initialization already completed.
  ///
  /// A Save without changes enters at its association refresh. KeepCurrent
  /// changes a field, so it enters at its Update.
  List<int> get calls => [
    _loadReads - 1,
    saveRefreshes,
    repository.rejectIds.length,
    repository.promoteCalls.length,
    repository.linkCalls.length,
    repository.applyCalls.length,
    repository.updateIds.length,
    picker.pickImageSources.length,
    repository.deleteAssetCalls.length,
    repository.previewCalls.length - 1,
    repository.candidateCalls.length,
  ];

  /// Releases one lane with an expected failure unless a raw failure is given.
  void releaseLane(int lane, {Object? error, StackTrace? stackTrace}) {
    void complete<T>(Completer<Result<T>> gate) {
      if (gate.isCompleted) return;
      if (error != null) {
        gate.completeError(error, stackTrace ?? StackTrace.current);
      } else {
        gate.complete(Result.error(TestException('controlled matrix result')));
      }
    }

    switch (lane) {
      case 0:
        complete(loadGate);
      case 1:
        complete(refreshGate);
      case 2:
        complete(rejectGate);
      case 3:
        complete(promoteGate);
      case 4:
        complete(linkGate);
      case 5:
        complete(applyGate);
      case 6:
        complete(updateGate);
      case 7:
        if (!pickerGate.isCompleted) {
          if (error == null) {
            pickerGate.complete(null);
          } else {
            pickerGate.completeError(error, stackTrace ?? StackTrace.current);
          }
        }
      case 8:
        complete(deleteGate);
      case 9:
        complete(previewGate);
      case 10:
        complete(candidatesGate);
    }
  }

  /// Releases all gates for cleanup; this never manufactures remote rollback.
  /// Raw failures go only to physically entered gates with attached consumers.
  void release({Object? error, StackTrace? stackTrace}) {
    final entered = calls;
    for (var lane = 0; lane < laneNames.length; lane++) {
      releaseLane(
        lane,
        error: entered[lane] > 0 ? error : null,
        stackTrace: stackTrace,
      );
    }
  }
}
