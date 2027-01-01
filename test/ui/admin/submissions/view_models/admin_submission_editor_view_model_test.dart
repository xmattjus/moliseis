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
  group('AdminSubmissionEditorViewModel', () {
    test('create mode starts with empty clean state', () async {
      final viewModel = await openAdminEditor(
        repository: FakeAdminContentSubmissionRepository(),
      );
      addTearDown(viewModel.dispose);

      expect(viewModel.isEditMode, isFalse);
      expect(viewModel.fields.city, isNull);
      expect(viewModel.fields.name, isNull);
      expect(viewModel.status, isNull);
      // Without a remote baseline the fields count as unsaved, but nothing
      // the moderator entered would be lost.
      expect(viewModel.isDirty, isTrue);
      expect(viewModel.hasDiscardableWork, isFalse);
    });

    test(
      'loads editable and read-only state for an existing submission',
      () async {
        const asset = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.com/photo.jpg',
          width: 640,
          height: 480,
        );
        final submission = sampleAdminSubmission(
          city: 'Isernia',
          name: 'Museo',
          description: 'Dettagli',
          descriptionDelta: <Map<String, dynamic>>[
            <String, dynamic>{'insert': 'Dettagli\n'},
          ],
          startDate: DateTime.utc(2026, 8, 20, 10),
          endDate: DateTime.utc(2026, 8, 20, 12),
          status: AdminSubmissionStatus.accepted,
          assets: <AdminSubmissionAsset>[asset],
        );
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(submission),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        expect(viewModel.operations.load.snapshot.completed, isTrue);
        expect(repository.getByIdIds, <int>[1]);
        expect(viewModel.fields.city, 'Isernia');
        expect(viewModel.fields.name, 'Museo');
        expect(viewModel.fields.description, 'Dettagli');
        expect(viewModel.fields.isEvent, isTrue);
        expect(viewModel.fields.startDate, DateTime.utc(2026, 8, 20, 10));
        expect(viewModel.fields.startDate!.isUtc, isTrue);
        expect(viewModel.fields.endDate, DateTime.utc(2026, 8, 20, 12));
        expect(viewModel.fields.endDate!.isUtc, isTrue);
        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(viewModel.photos.remote, <AdminSubmissionAsset>[asset]);
        expect(viewModel.hasLoadedDetail, isTrue);
        expect(viewModel.isDirty, isFalse);
      },
    );

    test('surfaces a missing edit detail as a load error', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.error(TestException('detail unavailable')),
        },
      );
      final viewModel = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      addTearDown(viewModel.dispose);

      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );

      expect(viewModel.operations.load.snapshot.hasFailure, isTrue);
      expect(viewModel.hasLoadedDetail, isFalse);
    });

    group('moderation hydration and editability', () {
      test('hydrates a null promotion for a pending submission', () async {
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(sampleAdminSubmission()),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        expect(viewModel.promotion, isNull);
        expect(viewModel.isEditable, isTrue);
        expect(viewModel.isDirty, isFalse);
      });

      test(
        'hydrates place and event promotions without disturbing state',
        () async {
          const placePromotion = AdminSubmissionPromotion(
            target: AdminPromotionTarget.place,
            entityId: 42,
          );
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              1: Result.success(
                sampleAdminSubmission(
                  status: AdminSubmissionStatus.accepted,
                  promotion: placePromotion,
                ),
              ),
              2: Result.success(
                sampleAdminSubmission(
                  id: 2,
                  status: AdminSubmissionStatus.accepted,
                  promotion: const AdminSubmissionPromotion(
                    target: AdminPromotionTarget.event,
                    entityId: 43,
                  ),
                ),
              ),
            },
          );

          final promotedPlace = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(promotedPlace.dispose);
          await settleEditorRequest(
            admitted: promotedPlace.requestLoad(
              activation: promotedPlace.activation,
            ),
          );

          expect(promotedPlace.promotion, placePromotion);
          expect(promotedPlace.status, AdminSubmissionStatus.accepted);
          expect(promotedPlace.isEditable, isFalse);
          expect(promotedPlace.isDirty, isFalse);

          final promotedEvent = await openAdminEditor(
            repository: repository,
            submissionId: 2,
          );
          addTearDown(promotedEvent.dispose);
          await settleEditorRequest(
            admitted: promotedEvent.requestLoad(
              activation: promotedEvent.activation,
            ),
          );

          expect(
            promotedEvent.promotion,
            const AdminSubmissionPromotion(
              target: AdminPromotionTarget.event,
              entityId: 43,
            ),
          );
        },
      );

      test('accepted historical rows keep a null promotion', () async {
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(status: AdminSubmissionStatus.accepted),
            ),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(viewModel.promotion, isNull);
        expect(viewModel.isEditable, isFalse);
      });

      test('create mode is editable', () async {
        final viewModel = await openAdminEditor();
        addTearDown(viewModel.dispose);

        expect(viewModel.isEditMode, isFalse);
        expect(viewModel.isEditable, isTrue);
      });
    });
  });
}
