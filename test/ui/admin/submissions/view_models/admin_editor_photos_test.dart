import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  group('AdminEditorPhotos', () {
    test(
      'adds a confirmed asset without reloading or changing unsaved edits',
      () async {
        const uploadedAsset = SubmissionAsset(
          secureUrl:
              'https://res.cloudinary.com/moliseis/image/upload/new-image.webp',
          width: 1600,
          height: 1200,
          mimeType: 'image/webp',
        );
        final confirmedAsset = AdminSubmissionAsset(
          id: 8,
          url: uploadedAsset.secureUrl,
          width: 1600,
          height: 1200,
        );
        final picker = FakeImagePicker(
          onPickImage: () async => XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: '/tmp/new-image.webp',
          ),
        );
        final uploadRepository = FakeContentSubmissionRepository(
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(uploadedAsset),
          ),
        );
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(
                assets: const <AdminSubmissionAsset>[
                  AdminSubmissionAsset(
                    id: 2,
                    url: 'https://example.com/existing.jpg',
                    width: 640,
                    height: 480,
                  ),
                ],
              ),
            ),
          },
          addAssetResult: Result.success(confirmedAsset),
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          contentSubmissionRepository: uploadRepository,
          imagePicker: picker,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        viewModel.fields.setCity('Termoli', activation: viewModel.activation);

        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.addAsset.snapshot.completed, isTrue);
        expect(picker.pickImageSources, <ImageSource>[ImageSource.gallery]);
        expect(
          uploadRepository.uploadedImages.single.path,
          '/tmp/new-image.webp',
        );
        expect(repository.addAssetCalls, <(int, SubmissionAsset)>[
          (1, uploadedAsset),
        ]);
        expect(viewModel.photos.remote, <AdminSubmissionAsset>[
          const AdminSubmissionAsset(
            id: 2,
            url: 'https://example.com/existing.jpg',
            width: 640,
            height: 480,
          ),
          confirmedAsset,
        ]);
        expect(repository.getByIdIds, <int>[1]);
        expect(viewModel.fields.city, 'Termoli');
        expect(viewModel.isDirty, isTrue);

        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(repository.updateInputs.single.city, 'Termoli');
      },
    );

    test('picker cancellation does not upload or persist an asset', () async {
      final picker = FakeImagePicker(onPickImage: () async => null);
      final uploadRepository = FakeContentSubmissionRepository();
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(sampleAdminSubmission()),
        },
      );
      final viewModel = await openAdminEditor(
        repository: repository,
        contentSubmissionRepository: uploadRepository,
        imagePicker: picker,
        submissionId: 1,
      );
      addTearDown(viewModel.dispose);
      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );

      await settleEditorRequest(
        admitted: viewModel.photos.requestAdd(activation: viewModel.activation),
      );

      expect(viewModel.operations.addAsset.snapshot.completed, isTrue);
      expect(picker.pickImageSources, <ImageSource>[ImageSource.gallery]);
      expect(uploadRepository.uploadedImages, isEmpty);
      expect(repository.addAssetCalls, isEmpty);
    });

    test('upload or backend add failure leaves local assets '
        'unchanged', () async {
      const initialAsset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/existing.jpg',
        width: 640,
        height: 480,
      );
      final uploadFailureRepository = FakeContentSubmissionRepository(
        uploadImageTaskResult: FakeImageUploadTask.completed(
          Result.error(TestException('upload failed')),
        ),
      );
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(
            sampleAdminSubmission(
              assets: const <AdminSubmissionAsset>[initialAsset],
            ),
          ),
        },
      );
      final viewModel = await openAdminEditor(
        repository: repository,
        contentSubmissionRepository: uploadFailureRepository,
        imagePicker: FakeImagePicker(
          onPickImage: () async => XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: '/tmp/image.jpg',
          ),
        ),
        submissionId: 1,
      );
      addTearDown(viewModel.dispose);
      await settleEditorRequest(
        admitted: viewModel.requestLoad(activation: viewModel.activation),
      );

      await settleEditorRequest(
        admitted: viewModel.photos.requestAdd(activation: viewModel.activation),
      );

      expect(viewModel.operations.addAsset.snapshot.hasFailure, isTrue);
      expect(repository.addAssetCalls, isEmpty);
      expect(viewModel.photos.remote, const <AdminSubmissionAsset>[
        initialAsset,
      ]);

      final backendFailureViewModel = await openAdminEditor(
        repository: repository
          ..addAssetResult = Result.error(TestException('persistence failed')),
        contentSubmissionRepository: FakeContentSubmissionRepository(
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(
              SubmissionAsset(
                secureUrl:
                    'https://res.cloudinary.com/moliseis/image/upload/image.jpg',
                width: 1200,
                height: 800,
              ),
            ),
          ),
        ),
        imagePicker: FakeImagePicker(
          onPickImage: () async => XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: '/tmp/image.jpg',
          ),
        ),
        submissionId: 1,
      );
      addTearDown(backendFailureViewModel.dispose);
      await settleEditorRequest(
        admitted: backendFailureViewModel.requestLoad(
          activation: backendFailureViewModel.activation,
        ),
      );

      await settleEditorRequest(
        admitted: backendFailureViewModel.photos.requestAdd(
          activation: backendFailureViewModel.activation,
        ),
      );

      expect(
        backendFailureViewModel.operations.addAsset.snapshot.hasFailure,
        isTrue,
      );
      expect(
        backendFailureViewModel.photos.remote,
        const <AdminSubmissionAsset>[initialAsset],
      );
    });

    test('blocks adding at the limit and for final statuses', () async {
      final repository = FakeAdminContentSubmissionRepository(
        getByIdResults: <int, Result<AdminSubmission>>{
          1: Result.success(
            sampleAdminSubmission(
              assets: List<AdminSubmissionAsset>.generate(
                5,
                (index) => AdminSubmissionAsset(
                  id: index + 1,
                  url: 'https://example.com/$index.jpg',
                  width: 640,
                  height: 480,
                ),
              ),
            ),
          ),
          2: Result.success(
            sampleAdminSubmission(
              id: 2,
              status: AdminSubmissionStatus.accepted,
            ),
          ),
          3: Result.success(
            sampleAdminSubmission(
              id: 3,
              status: AdminSubmissionStatus.rejected,
            ),
          ),
        },
      );
      for (final id in <int>[1, 2, 3]) {
        final viewModel = await openAdminEditor(
          repository: repository,
          imagePicker: FakeImagePicker(
            onPickImage: () async => XFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              path: '/tmp/image.jpg',
            ),
          ),
          submissionId: id,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.addAsset.snapshot.hasFailure, isTrue);
      }
      expect(repository.addAssetCalls, isEmpty);
    });

    test(
      'deletes only confirmed pending assets without uploading or reloading',
      () async {
        const asset = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.com/existing.jpg',
          width: 640,
          height: 480,
        );
        final uploadRepository = FakeContentSubmissionRepository();
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(
                assets: const <AdminSubmissionAsset>[asset],
              ),
            ),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          contentSubmissionRepository: uploadRepository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        viewModel.fields.setName(
          'Modifica non salvata',
          activation: viewModel.activation,
        );

        await settleEditorRequest(
          admitted: viewModel.photos.requestDelete(
            asset.id,
            activation: viewModel.activation,
          ),
        );

        expect(viewModel.operations.deleteAsset.snapshot.completed, isTrue);
        expect(repository.deleteAssetCalls, <(int, int)>[(1, 2)]);
        expect(viewModel.photos.remote, isEmpty);
        expect(uploadRepository.uploadedImages, isEmpty);
        expect(repository.getByIdIds, <int>[1]);
        expect(viewModel.fields.name, 'Modifica non salvata');
        expect(viewModel.isDirty, isTrue);
      },
    );

    test(
      'delete errors and final statuses leave local assets unchanged',
      () async {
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
            2: Result.success(
              sampleAdminSubmission(
                id: 2,
                status: AdminSubmissionStatus.accepted,
                assets: const <AdminSubmissionAsset>[asset],
              ),
            ),
            3: Result.success(
              sampleAdminSubmission(
                id: 3,
                status: AdminSubmissionStatus.rejected,
                assets: const <AdminSubmissionAsset>[asset],
              ),
            ),
          },
          deleteAssetResult: Result.error(TestException('delete failed')),
        );
        for (final id in <int>[1, 2, 3]) {
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: id,
          );
          addTearDown(viewModel.dispose);
          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          await settleEditorRequest(
            admitted: viewModel.photos.requestDelete(
              asset.id,
              activation: viewModel.activation,
            ),
          );

          expect(viewModel.operations.deleteAsset.snapshot.hasFailure, isTrue);
          expect(viewModel.photos.remote, const <AdminSubmissionAsset>[asset]);
        }
        expect(repository.deleteAssetCalls, <(int, int)>[(1, 2)]);
      },
    );

    test(
      'disposal cancels uploads and prevents later persistence or mutation',
      () async {
        final uploadTask = FakeImageUploadTask.pending();
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(sampleAdminSubmission()),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          contentSubmissionRepository: FakeContentSubmissionRepository(
            uploadImageTaskResult: uploadTask,
          ),
          imagePicker: FakeImagePicker(
            onPickImage: () async => XFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              path: '/tmp/image.jpg',
            ),
          ),
          submissionId: 1,
        );
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );
        viewModel.dispose();
        uploadTask.complete(
          const Result.success(
            SubmissionAsset(
              secureUrl:
                  'https://res.cloudinary.com/moliseis/image/upload/image.jpg',
              width: 1200,
              height: 800,
            ),
          ),
        );
        await pumpEventQueue();

        expect(uploadTask.cancelCallCount, 1);
        expect(repository.addAssetCalls, isEmpty);
        expect(viewModel.photos.remote, isEmpty);
      },
    );

    test(
      'in-flight asset persistence cannot mutate state after disposal',
      () async {
        final pendingAdd = Completer<Result<AdminSubmissionAsset>>();
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(sampleAdminSubmission()),
          },
        )..pendingAddAsset = pendingAdd;
        final viewModel = await openAdminEditor(
          repository: repository,
          contentSubmissionRepository: FakeContentSubmissionRepository(
            uploadImageTaskResult: FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(
                  secureUrl:
                      'https://res.cloudinary.com/moliseis/image/upload/image.jpg',
                  width: 1200,
                  height: 800,
                ),
              ),
            ),
          ),
          imagePicker: FakeImagePicker(
            onPickImage: () async => XFile.fromData(
              Uint8List.fromList([1, 2, 3]),
              path: '/tmp/image.jpg',
            ),
          ),
          submissionId: 1,
        );
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        await settleEditorRequest(
          admitted: viewModel.photos.requestAdd(
            activation: viewModel.activation,
          ),
        );
        expect(repository.addAssetCalls, hasLength(1));
        viewModel.dispose();
        pendingAdd.complete(
          const Result.success(
            AdminSubmissionAsset(
              id: 3,
              url: 'https://example.com/new.jpg',
              width: 1200,
              height: 800,
            ),
          ),
        );
        await pumpEventQueue();

        expect(viewModel.photos.remote, isEmpty);
      },
    );
  });
}
