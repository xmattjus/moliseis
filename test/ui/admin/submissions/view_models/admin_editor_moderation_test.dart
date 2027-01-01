import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_moderation_error_cases.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  group('AdminEditorModeration', () {
    for (final (code, status, _) in adminModerationErrorCases) {
      test(
        'Promote preserves typed $code and makes no success mutation',
        () async {
          final error = AdminContentSubmissionApiException(
            statusCode: status,
            code: code,
            message: 'Backend',
          );
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: {
              1: Result.success(
                sampleAdminSubmission(startDate: DateTime.utc(2026, 10, 2)),
              ),
            },
            promoteResults: [Result.error(error)],
          );
          final vm = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(vm.dispose);
          await settleEditorRequest(
            admitted: vm.requestLoad(activation: vm.activation),
          );
          await settleEditorRequest(
            admitted: vm.moderation.requestPromote(
              AdminPromotionTarget.event,
              activation: vm.activation,
            ),
          );
          expect(vm.operations.promote.snapshot.domainError, same(error));
          expect(vm.status, AdminSubmissionStatus.pending);
        },
      );
    }

    test('a rejection ends without another read of the submission', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: {
          1: Result.success(
            sampleAdminSubmission(
              startDate: DateTime.utc(2026, 10, 2),
              imported: true,
            ),
          ),
        },
      );
      final vm = await openAdminEditor(repository: repository, submissionId: 1);
      addTearDown(vm.dispose);
      await settleEditorRequest(
        admitted: vm.requestLoad(activation: vm.activation),
      );
      expect(vm.isImported, isTrue);
      await settleEditorRequest(
        admitted: vm.moderation.requestReject(activation: vm.activation),
      );
      expect(vm.operations.reject.snapshot.completed, isTrue);
      expect(repository.getByIdIds, [1]);
      expect(vm.status, AdminSubmissionStatus.rejected);
    });

    test(
      'delegates promote and reject for a clean pending submission',
      () async {
        final repository = FakeAdminContentSubmissionRepository();
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        final states = <(bool, AdminSubmissionStatus?)>[];
        viewModel.addListener(
          () => states.add((
            viewModel.operations.mutationRunning,
            viewModel.status,
          )),
        );

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        states.clear();

        expect(viewModel.fields.hasPublishableCategory, isTrue);

        await settleEditorRequest(
          admitted: viewModel.moderation.requestPromote(
            AdminPromotionTarget.place,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.promote.snapshot.completed, isTrue);
        expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
          (1, AdminPromotionTarget.place),
        ]);
        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(
          viewModel.promotion,
          const AdminSubmissionPromotion(
            target: AdminPromotionTarget.place,
            entityId: 1,
          ),
        );
        expect(states.any((state) => state.$1), isTrue);
        expect(states.last, (false, AdminSubmissionStatus.accepted));

        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        final rejectingViewModel = await openAdminEditor(
          repository: repository,
          submissionId: 2,
        );
        addTearDown(rejectingViewModel.dispose);
        repository.getByIdResults[2] = Result.success(
          sampleAdminSubmission(id: 2),
        );
        await settleEditorRequest(
          admitted: rejectingViewModel.requestLoad(
            activation: rejectingViewModel.activation,
          ),
        );
        await settleEditorRequest(
          admitted: rejectingViewModel.moderation.requestReject(
            activation: rejectingViewModel.activation,
          ),
        );

        expect(rejectingViewModel.operations.reject.snapshot.completed, isTrue);
        expect(repository.rejectIds, <int>[2]);
        expect(rejectingViewModel.status, AdminSubmissionStatus.rejected);
      },
    );

    test(
      'blocks unknown or unset categories locally without blocking rejection',
      () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(category: ContentCategory.unknown),
            ),
            2: Result.success(sampleAdminSubmission(id: 2)),
          },
        );
        final unknown = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        final unset = await openAdminEditor(
          repository: repository,
          submissionId: 2,
        );
        addTearDown(unknown.dispose);
        addTearDown(unset.dispose);

        await settleEditorRequest(
          admitted: unknown.requestLoad(activation: unknown.activation),
        );
        expect(unknown.fields.hasPublishableCategory, isFalse);
        await settleEditorRequest(
          admitted: unknown.moderation.requestPromote(
            AdminPromotionTarget.place,
            activation: unknown.activation,
          ),
        );

        expect(unknown.operations.promote.snapshot.hasFailure, isTrue);
        expect(repository.promoteCalls, isEmpty);

        await settleEditorRequest(
          admitted: unknown.moderation.requestReject(
            activation: unknown.activation,
          ),
        );

        expect(unknown.operations.reject.snapshot.completed, isTrue);
        expect(repository.rejectIds, <int>[1]);

        await settleEditorRequest(
          admitted: unset.requestLoad(activation: unset.activation),
        );
        unset.fields.setCategory(null, activation: unset.activation);
        expect(unset.fields.hasPublishableCategory, isFalse);

        await settleEditorRequest(
          admitted: unset.save.request(activation: unset.activation),
        );

        expect(unset.operations.save.snapshot.completed, isTrue);
        expect(
          repository.updateInputs.single.category,
          ContentCategory.unknown,
        );
        expect(unset.isDirty, isFalse);

        await settleEditorRequest(
          admitted: unset.moderation.requestPromote(
            AdminPromotionTarget.place,
            activation: unset.activation,
          ),
        );

        expect(unset.operations.promote.snapshot.hasFailure, isTrue);
        expect(
          (unset.operations.promote.snapshot.data!
                  as Error<AdminSubmissionPromotion>)
              .error
              .toString(),
          'Exception: Seleziona una categoria e salva prima di pubblicare.',
        );
        expect(repository.promoteCalls, isEmpty);
      },
    );

    test(
      'promotes with an explicit event target and keeps its result',
      () async {
        final repository = FakeAdminContentSubmissionRepository(
          promoteResults: <Result<AdminSubmissionPromotion>>[
            const Result.success(
              AdminSubmissionPromotion(
                target: AdminPromotionTarget.event,
                entityId: 77,
              ),
            ),
          ],
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 4,
        );
        addTearDown(viewModel.dispose);
        repository.getByIdResults[4] = Result.success(
          sampleAdminSubmission(
            id: 4,
            startDate: DateTime.utc(2026, 8, 20, 10),
          ),
        );

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        await settleEditorRequest(
          admitted: viewModel.moderation.requestPromote(
            AdminPromotionTarget.event,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.promote.snapshot.completed, isTrue);
        expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
          (4, AdminPromotionTarget.event),
        ]);
        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(
          viewModel.promotion,
          const AdminSubmissionPromotion(
            target: AdminPromotionTarget.event,
            entityId: 77,
          ),
        );
      },
    );

    test('blocks event promotion without dates after moderation eligibility '
        'passes', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          6: Result.success(sampleAdminSubmission(id: 6)),
        },
      );
      final viewModel = await openAdminEditor(
        repository: repository,
        submissionId: 6,
      );
      addTearDown(viewModel.dispose);

      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );
      await settleEditorRequest(
        admitted: viewModel.moderation.requestPromote(
          AdminPromotionTarget.event,
          activation: viewModel.activation,
        ),
      );

      expect(viewModel.operations.promote.snapshot.hasFailure, isTrue);
      expect(
        viewModel.operations.promote.snapshot.data,
        isA<Error<AdminSubmissionPromotion>>(),
      );
      expect(viewModel.fields.eventTimeIssue, EventTimeIssue.missingStartDate);
      expect(repository.promoteCalls, isEmpty);
    });

    test(
      'applies moderation eligibility before event-target validation',
      () async {
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            7: Result.success(sampleAdminSubmission(id: 7)),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 7,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        viewModel.fields.setName(
          'Edited submission',
          activation: viewModel.activation,
        );
        await settleEditorRequest(
          admitted: viewModel.moderation.requestPromote(
            AdminPromotionTarget.event,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.promote.snapshot.hasFailure, isTrue);
        expect(viewModel.fields.eventTimeIssue, isNull);
        expect(repository.promoteCalls, isEmpty);
      },
    );

    test(
      'a same-target idempotent retry behaves like a first success',
      () async {
        final repository = FakeAdminContentSubmissionRepository(
          promoteResults: <Result<AdminSubmissionPromotion>>[
            const Result.success(
              AdminSubmissionPromotion(
                target: AdminPromotionTarget.place,
                entityId: 42,
              ),
            ),
          ],
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 5,
        );
        addTearDown(viewModel.dispose);
        repository.getByIdResults[5] = Result.success(
          sampleAdminSubmission(id: 5),
        );

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        await settleEditorRequest(
          admitted: viewModel.moderation.requestPromote(
            AdminPromotionTarget.place,
            activation: viewModel.activation,
          ),
        );
        expect(viewModel.status, AdminSubmissionStatus.accepted);
        expect(viewModel.promotion?.entityId, 42);
      },
    );

    test('does not moderate accepted or rejected submissions', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(
            sampleAdminSubmission(status: AdminSubmissionStatus.accepted),
          ),
          2: Result.success(
            sampleAdminSubmission(
              id: 2,
              status: AdminSubmissionStatus.rejected,
            ),
          ),
        },
      );
      final accepted = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      final rejected = await openAdminEditor(
        repository: repository,
        submissionId: 2,
      );
      addTearDown(accepted.dispose);
      addTearDown(rejected.dispose);

      await settleEditorRequest(
        admitted: accepted.requestLoad(activation: accepted.activation),
      );
      await settleEditorRequest(
        admitted: rejected.requestLoad(activation: rejected.activation),
      );
      await settleEditorRequest(
        admitted: accepted.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: accepted.activation,
        ),
      );
      await settleEditorRequest(
        admitted: accepted.moderation.requestReject(
          activation: accepted.activation,
        ),
      );
      await settleEditorRequest(
        admitted: rejected.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: rejected.activation,
        ),
      );
      await settleEditorRequest(
        admitted: rejected.moderation.requestReject(
          activation: rejected.activation,
        ),
      );

      expect(accepted.operations.promote.snapshot.hasFailure, isTrue);
      expect(accepted.operations.reject.snapshot.hasFailure, isTrue);
      expect(rejected.operations.promote.snapshot.hasFailure, isTrue);
      expect(rejected.operations.reject.snapshot.hasFailure, isTrue);
      expect(repository.promoteCalls, isEmpty);
      expect(repository.rejectIds, isEmpty);
    });

    test('blocks moderation when dirty, unloaded, or in create mode', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(sampleAdminSubmission()),
        },
      );

      // Create mode has no persisted ID.
      final createMode = await openAdminEditor(repository: repository);
      addTearDown(createMode.dispose);
      await settleEditorRequest(
        admitted: createMode.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: createMode.activation,
        ),
      );
      await settleEditorRequest(
        admitted: createMode.moderation.requestReject(
          activation: createMode.activation,
        ),
      );
      expect(createMode.operations.promote.snapshot.hasFailure, isTrue);
      expect(createMode.operations.reject.snapshot.hasFailure, isTrue);

      // Detail not loaded yet.
      final unloaded = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      addTearDown(unloaded.dispose);
      await settleEditorRequest(
        admitted: unloaded.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: unloaded.activation,
        ),
      );
      await settleEditorRequest(
        admitted: unloaded.moderation.requestReject(
          activation: unloaded.activation,
        ),
      );
      expect(unloaded.operations.promote.snapshot.hasFailure, isTrue);
      expect(unloaded.operations.reject.snapshot.hasFailure, isTrue);

      // Dirty editor.
      final dirty = await openAdminEditor(
        repository: repository,
        submissionId: 1,
      );
      addTearDown(dirty.dispose);
      await settleEditorRequest(
        admitted: dirty.requestLoad(activation: dirty.activation),
      );
      dirty.fields.setCity('Isernia', activation: dirty.activation);
      await settleEditorRequest(
        admitted: dirty.moderation.requestPromote(
          AdminPromotionTarget.place,
          activation: dirty.activation,
        ),
      );
      await settleEditorRequest(
        admitted: dirty.moderation.requestReject(activation: dirty.activation),
      );
      expect(dirty.operations.promote.snapshot.hasFailure, isTrue);
      expect(dirty.operations.reject.snapshot.hasFailure, isTrue);

      expect(repository.promoteCalls, isEmpty);
      expect(repository.rejectIds, isEmpty);
    });
  });
}
