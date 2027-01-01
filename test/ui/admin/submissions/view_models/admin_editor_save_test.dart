import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  group('AdminEditorSave', () {
    test('updates an existing submission with the editor input', () async {
      final repository = FakeAdminContentSubmissionRepository(
        echoWrites: true,
        getByIdResults: <int, Result<AdminSubmission>>{
          3: Result.success(sampleAdminSubmission(id: 3)),
        },
      );
      final viewModel = await openAdminEditor(
        repository: repository,
        submissionId: 3,
      );
      addTearDown(viewModel.dispose);

      // Editorial updates are pending-only, so the detail must load first.
      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );
      expect(viewModel.isEditable, isTrue);

      viewModel
        ..fields.setCategory(
          ContentCategory.nature,
          activation: viewModel.activation,
        )
        ..fields.setCity('Termoli', activation: viewModel.activation)
        ..fields.setName('Spiaggia', activation: viewModel.activation);
      await settleEditorRequest(
        admitted: viewModel.save.request(activation: viewModel.activation),
      );

      expect(viewModel.operations.save.snapshot.completed, isTrue);
      expect(repository.updateIds, <int>[3]);
      expect(repository.updateInputs.single.category, ContentCategory.nature);
      expect(repository.updateInputs.single.city, 'Termoli');
      expect(repository.updateInputs.single.name, 'Spiaggia');
    });

    test('keeps edits dirty when a save fails', () async {
      final repository = FakeAdminContentSubmissionRepository(
        createResult: Result.error(TestException('create failed')),
      );
      final viewModel = await openAdminEditor(repository: repository);
      addTearDown(viewModel.dispose);

      viewModel
        ..fields.setCity('Isernia', activation: viewModel.activation)
        ..fields.setName('Museo', activation: viewModel.activation);
      await settleEditorRequest(
        admitted: viewModel.save.request(activation: viewModel.activation),
      );

      expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
      expect(viewModel.fields.city, 'Isernia');
      expect(viewModel.fields.name, 'Museo');
      expect(viewModel.isDirty, isTrue);
    });

    test('cannot save accepted or rejected content', () async {
      final repository = FakeAdminContentSubmissionRepository(
        echoWrites: true,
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
          3: Result.success(sampleAdminSubmission(id: 3)),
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
      accepted.fields.setCity('Isernia', activation: accepted.activation);
      rejected.fields.setCity('Termoli', activation: rejected.activation);
      expect(accepted.save.request(activation: accepted.activation), isFalse);
      expect(rejected.save.request(activation: rejected.activation), isFalse);
      await pumpEventQueue(times: 4);

      expect(accepted.operations.save.snapshot.idle, isTrue);
      expect(rejected.operations.save.snapshot.idle, isTrue);
      // A refused non-pending save never reaches the repository.
      expect(repository.updateIds, isEmpty);

      final pending = await openAdminEditor(
        repository: repository,
        submissionId: 3,
        load: true,
      );
      addTearDown(pending.dispose);
      pending.fields.setCity('Isernia', activation: pending.activation);
      await settleEditorRequest(
        admitted: pending.save.request(activation: pending.activation),
      );
      expect(pending.operations.save.snapshot.completed, isTrue);
      expect(repository.updateIds, <int>[3]);
    });
  });
}
