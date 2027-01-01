import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  group('AdminEditorOperations', () {
    test('blocks moderation while a save request is pending', () async {
      final pendingUpdate = Completer<Result<AdminSubmission>>();
      final repository = FakeAdminContentSubmissionRepository(
        echoWrites: true,
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(sampleAdminSubmission()),
        },
      )..pendingUpdate = pendingUpdate;
      final viewModel = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      addTearDown(viewModel.dispose);
      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );
      expect(viewModel.operations.canAdmit, isTrue);
      expect(viewModel.operations.canAdmit, isTrue);
      viewModel
        ..fields.setCity('Isernia', activation: viewModel.activation)
        ..save.request(activation: viewModel.activation);
      expect(viewModel.operations.save.snapshot.isRunning, isTrue);
      expect(repository.updateIds, isEmpty);
      await pumpEventQueue();
      expect(repository.updateIds, <int>[1]);

      await settleEditorRequest(
        admitted: viewModel.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: viewModel.activation,
        ),
      );
      await settleEditorRequest(
        admitted: viewModel.moderation.requestReject(
          activation: viewModel.activation,
        ),
      );

      expect(viewModel.operations.promote.snapshot.idle, isTrue);
      expect(viewModel.operations.reject.snapshot.idle, isTrue);
      expect(repository.promoteCalls, isEmpty);
      expect(repository.rejectIds, isEmpty);
      pendingUpdate.complete(Result.success(sampleAdminSubmission()));
      await pumpEventQueue();
    });

    test('blocks saving while a moderation request is pending', () async {
      final pendingPromote = Completer<Result<AdminSubmissionPromotion>>();
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(sampleAdminSubmission()),
        },
      )..pendingPromote = pendingPromote;
      final viewModel = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      addTearDown(viewModel.dispose);
      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );

      expect(viewModel.save.canRequest, isTrue);
      viewModel.moderation.requestPromote(
        AdminPromotionTarget.place,
        activation: viewModel.activation,
      );
      expect(viewModel.operations.promote.snapshot.isRunning, isTrue);
      await pumpEventQueue();
      expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
        (1, AdminPromotionTarget.place),
      ]);

      await settleEditorRequest(
        admitted: viewModel.save.request(activation: viewModel.activation),
      );

      expect(viewModel.operations.save.snapshot.idle, isTrue);
      expect(repository.updateIds, isEmpty);
      pendingPromote.complete(
        const Result.success(
          AdminSubmissionPromotion(
            target: AdminPromotionTarget.place,
            entityId: 9,
          ),
        ),
      );
      await pumpEventQueue();
      expect(viewModel.status, AdminSubmissionStatus.accepted);
    });

    test(
      'a pending rejection excludes promotion, save, and asset mutations',
      () async {
        final pendingReject = Completer<Result<void>>();
        const asset = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.com/existing.jpg',
          width: 640,
          height: 480,
        );
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(
                assets: const <AdminSubmissionAsset>[asset],
              ),
            ),
          },
        )..pendingReject = pendingReject;
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        viewModel.moderation.requestReject(activation: viewModel.activation);
        expect(viewModel.operations.reject.snapshot.isRunning, isTrue);

        await settleEditorRequest(
          admitted: viewModel.moderation.requestPromote(
            AdminPromotionTarget.place,
            activation: viewModel.activation,
          ),
        );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );
        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );
        await settleEditorRequest(
          admitted: viewModel.photos.requestDelete(
            asset.id,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.promote.snapshot.idle, isTrue);
        expect(viewModel.operations.save.snapshot.idle, isTrue);
        expect(viewModel.operations.addAsset.snapshot.idle, isTrue);
        expect(viewModel.operations.deleteAsset.snapshot.idle, isTrue);
        expect(repository.promoteCalls, isEmpty);
        expect(repository.updateIds, isEmpty);
        expect(repository.addAssetCalls, isEmpty);
        expect(repository.deleteAssetCalls, isEmpty);

        pendingReject.complete(const Result.success(null));
        await pumpEventQueue();
        expect(viewModel.status, AdminSubmissionStatus.rejected);
        expect(repository.rejectIds, <int>[1]);
      },
    );

    test(
      'a pending promotion excludes rejection, save, and asset mutations',
      () async {
        final pendingPromote = Completer<Result<AdminSubmissionPromotion>>();
        const asset = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.com/existing.jpg',
          width: 640,
          height: 480,
        );
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(
                assets: const <AdminSubmissionAsset>[asset],
              ),
            ),
          },
        )..pendingPromote = pendingPromote;
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        viewModel.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: viewModel.activation,
        );
        expect(viewModel.operations.promote.snapshot.isRunning, isTrue);

        await settleEditorRequest(
          admitted: viewModel.moderation.requestReject(
            activation: viewModel.activation,
          ),
        );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );
        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );
        await settleEditorRequest(
          admitted: viewModel.photos.requestDelete(
            asset.id,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.reject.snapshot.idle, isTrue);
        expect(viewModel.operations.save.snapshot.idle, isTrue);
        expect(viewModel.operations.addAsset.snapshot.idle, isTrue);
        expect(viewModel.operations.deleteAsset.snapshot.idle, isTrue);
        expect(repository.rejectIds, isEmpty);
        expect(repository.updateIds, isEmpty);
        expect(repository.addAssetCalls, isEmpty);
        expect(repository.deleteAssetCalls, isEmpty);

        pendingPromote.complete(
          const Result.success(
            AdminSubmissionPromotion(
              target: AdminPromotionTarget.place,
              entityId: 9,
            ),
          ),
        );
        await pumpEventQueue();
        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(viewModel.promotion?.entityId, 9);
        expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
          (1, AdminPromotionTarget.place),
        ]);
      },
    );
  });
}
