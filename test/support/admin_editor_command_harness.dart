import 'dart:async';

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import 'admin_editor_opener.dart';
import 'admin_editor_session_harness.dart';
import 'command_test_support.dart';
import 'fake_image_picker.dart';
import 'fake_repositories.dart';
import 'mock_gotrue_client.dart';

/// Controlled real editor owner shared by admission and receipt regressions.
final class AdminEditorCommandHarness {
  AdminEditorCommandHarness() {
    submission = sampleAdminSubmission(
      startDate: DateTime.utc(2026, 10, 2),
      imported: true,
      assets: const [
        AdminSubmissionAsset(
          id: 7,
          url: 'https://example.com/asset.jpg',
          width: 1,
          height: 1,
        ),
      ],
    );
    repository = FakeAdminContentSubmissionRepository(
      getByIdResults: {1: Result.success(submission)},
    );
    repository
      ..echoWrites = true
      ..onGetByIdEntry = (_) {
        // The reservation, not the call, tells a Load from a Save's refresh.
        if (owner.operations.load.isRunning) {
          _loadReads++;
        } else if (owner.operations.save.isRunning) {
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

  static const laneNames = ['Ld', 'Sv', 'Rj', 'Pr', 'Aa', 'Da'];

  final ControllableAdminAuth auth = startAdminEditorAuth();
  late final AdminSubmissionEditorViewModel owner;

  /// Captured by the last [open]; requests keep acting for it.
  late AdminEditorActivation activation;
  late final FakeAdminContentSubmissionRepository repository;
  late final FakeContentSubmissionRepository content;
  late final FakeImagePicker picker;
  late final AdminSubmission submission;
  int _loadReads = 0;

  /// Association refreshes, the only remote entry of a Save without changes.
  int saveRefreshes = 0;
  final loadGate = Completer<Result<AdminSubmission>>();
  final refreshGate = Completer<Result<AdminSubmission>>();
  final updateGate = Completer<Result<AdminSubmission>>();
  final rejectGate = Completer<Result<void>>();
  final promoteGate = Completer<Result<AdminSubmissionPromotion>>();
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

  /// Opens and hydrates before barriers are attached.
  Future<void> initialize() async {
    await open();
    await settleEditorRequest(
      admitted: owner.requestLoad(activation: activation),
    );
  }

  /// Installs independent physical barriers without replacing repository fakes.
  void hold() {
    repository.onGetById = (id) => owner.operations.load.isRunning
        ? loadGate.future
        : owner.operations.save.isRunning
        ? refreshGate.future
        : Future.value(repository.getByIdResults[id]);
    repository.pendingUpdate = updateGate;
    repository.pendingReject = rejectGate;
    repository.pendingPromote = promoteGate;
    repository.pendingDeleteAsset = deleteGate;
  }

  /// Leaves a comparison between a local name and a different remote one.
  Future<AdminRemoteComparison> compare() async {
    owner.fields.setName('Mine', activation: activation);
    repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(name: 'Other'),
    );
    await settleEditorRequest(
      admitted: owner.requestLoad(activation: activation),
    );
    expect(owner.operations.load.snapshot.hasFailure, isTrue);
    return owner.block!.comparison!;
  }

  List<bool Function()> get requests => [
    () => owner.requestLoad(activation: activation),
    () => owner.save.request(activation: activation),
    () => owner.moderation.requestReject(activation: activation),
    () => owner.moderation.requestPromote(
      AdminPromotionTarget.event,
      activation: activation,
    ),
    () => owner.photos.requestAdd(activation: activation),
    () => owner.photos.requestDelete(7, activation: activation),
  ];

  List<commands.CommandResult<void, Result<dynamic>?>> get snapshots => [
    owner.operations.load.snapshot,
    owner.operations.save.snapshot,
    owner.operations.reject.snapshot,
    owner.operations.promote.snapshot,
    owner.operations.addAsset.snapshot,
    owner.operations.deleteAsset.snapshot,
  ];

  List<int?> get executionIds => [
    owner.operations.load.executionId,
    owner.operations.save.executionId,
    owner.operations.reject.executionId,
    owner.operations.promote.executionId,
    owner.operations.addAsset.executionId,
    owner.operations.deleteAsset.executionId,
  ];

  /// Physical calls in matrix order; excludes initialization already completed.
  ///
  /// A Save without changes enters at its association refresh.
  List<int> get calls => [
    _loadReads - 1,
    saveRefreshes,
    repository.rejectIds.length,
    repository.promoteCalls.length,
    picker.pickImageSources.length,
    repository.deleteAssetCalls.length,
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
        if (!pickerGate.isCompleted) {
          if (error == null) {
            pickerGate.complete(null);
          } else {
            pickerGate.completeError(error, stackTrace ?? StackTrace.current);
          }
        }
      case 5:
        complete(deleteGate);
    }
  }

  /// Releases all gates for cleanup; this never manufactures remote rollback.
  /// Raw failures go only to physically entered gates with attached consumers.
  void release({Object? error, StackTrace? stackTrace}) {
    final entered = calls;
    if (!updateGate.isCompleted) {
      updateGate.complete(Result.error(TestException('unused')));
    }
    for (var lane = 0; lane < laneNames.length; lane++) {
      releaseLane(
        lane,
        error: entered[lane] > 0 ? error : null,
        stackTrace: stackTrace,
      );
    }
  }
}
