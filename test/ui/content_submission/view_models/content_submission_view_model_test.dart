import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/repositories/content_submission_repository_impl.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/logging/log_event.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../support/command_test_support.dart';
import '../../../support/content_submission_command_harness.dart';
import '../../../support/fake_cloudinary_upload_client.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/fixtures.dart';
import '../../../support/mock_gotrue_client.dart';
import '../../../support/mock_logger.dart';
import '../../../support/ordinary_view_model_lifecycle_support.dart';
import '../../../support/recording_supabase_functions_http_client.dart';

void main() {
  late MockLogger commandLogger;
  setUp(() {
    commandLogger = MockLogger();
    addTearDown(installCommandTestReporting(commandLogger));
  });
  ContentSubmissionViewModel buildViewModel({
    FakeImagePicker? imagePicker,
    ContentSubmissionRepository? contentSubmissionRepository,
    ContentSubmissionFormData? restoredFields,
    Iterable<Asset> restoredAssets = const [],
    MockLogger? logger,
    FakeGuestIdentityRepository? guestIdentityRepository,
  }) {
    final log = logger ?? MockLogger();
    return ContentSubmissionViewModel(
      logger: log,
      contentSubmissionRepository:
          contentSubmissionRepository ?? FakeContentSubmissionRepository(),
      restoredFields: restoredFields,
      guestIdentityRepository:
          guestIdentityRepository ?? FakeGuestIdentityRepository(),
      restoredAssets: restoredAssets,
      imagePicker: imagePicker ?? FakeImagePicker(),
    );
  }

  group('ContentSubmissionViewModel', () {
    test(
      'fields and live photo selection independently make the form dirty',
      () async {
        final photo = _photo(1);
        final owner = _buildInMemory(
          picker: FakeImagePicker(onPickMultipleMedia: () async => [photo]),
        );
        expect(owner.hasUnsavedChanges, isFalse);
        owner.setCity('Isernia');
        expect(owner.hasUnsavedChanges, isTrue);
        owner.setCity(null);
        expect(owner.hasUnsavedChanges, isFalse);
        await requestAndWait(owner.requestAddAsset, () => owner.isAddingAsset);
        expect(owner.hasUnsavedChanges, isTrue);
        expect(owner.assets.single.file, same(photo));
        await requestAndWait(
          () => owner.requestRemoveAssetAt(0),
          () => owner.isRemovingAsset,
        );
        expect(owner.hasUnsavedChanges, isFalse);
        await requestAndWait(
          () => owner.requestRemoveAssetAt(0),
          () => owner.isRemovingAsset,
        );
        expect(owner.removeAssetAtSnapshot.hasFailure, isTrue);
      },
    );

    test(
      'initializes with an already qualified snapshot including null fields',
      () {
        final fields = ContentSubmissionFormData(
          city: 'Campobasso',
          acceptedTerms: true,
          boundIdentity: 'a',
        );
        final photo = (file: _photo(1), digest: 'first');
        final owner = _buildInMemory(
          auth: FakeGuestIdentityRepository(currentIdentity: 'a'),
          restoredFields: fields,
          restoredAssets: [photo],
        );
        expect(owner.state, same(fields));
        expect(owner.state.userEmail, isNull);
        expect(owner.assets, [photo]);
        expect(owner.hasUnsavedChanges, isTrue);
      },
    );

    test('image-free ambiguous submit binds before dispatch and '
        'reuses the same key', () async {
      final auth = FakeGuestIdentityRepository(currentIdentity: 'a');
      final repo = FakeContentSubmissionRepository(
        submitResult: Result.error(TimeoutException('response lost')),
      );
      final owner = _buildInMemory(repo: repo, auth: auth);
      _fill(owner);
      final id = owner.state.clientSubmissionId;
      await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
      expect(owner.submitSnapshot.hasFailure, isTrue);
      expect(owner.state.boundIdentity, 'a');
      expect(owner.state.clientSubmissionId, id);
      expect(owner.state.city, 'Campobasso');
      expect(repo.submittedIdentities, ['a']);
      auth.currentIdentity = 'b';
      await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
      expect(
        owner.submitSnapshot.domainError,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(repo.submitCallCount, 1);
      expect(repo.uploadedImages, isEmpty);
      auth.currentIdentity = 'a';
      repo.submitResult = const Result.success(null);
      await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
      expect(repo.submittedClientSubmissionIds, [id, id]);
      expect(repo.submittedIdentities, ['a', 'a']);
      expect(owner.state.clientSubmissionId, isNot(id));
      expect(owner.state.boundIdentity, isNull);
      expect(owner.state.city, isNull);
      expect(owner.hasUnsavedChanges, isFalse);
    });

    test(
      'admission freezes fields and waits only for registered image intake',
      () async {
        final delayed = _GatedPhoto(1);
        final later = _photo(2);
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => [delayed],
        );
        const metadata = SubmissionAsset(
          secureUrl: 'https://example.test/1',
          width: 1,
          height: 1,
        );
        final repo = FakeContentSubmissionRepository(
          submitResult: Result.error(TimeoutException('response lost')),
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(metadata),
          ),
        );
        final owner = _buildInMemory(repo: repo, picker: picker);
        _fill(owner);
        expect(owner.requestAddAsset(), isTrue);
        await delayed.entered.future;
        final intent = owner.reserveSubmit()!;
        expect(owner.isSubmitting, isTrue);
        expect(owner.reserveSubmit(), isNull);
        owner.setCity('later city');
        expect(owner.commitSubmit(intent), isTrue);
        expect(repo.uploadedImages, isEmpty);
        delayed.release.complete();
        await _settle(() => owner.isSubmitting || owner.isAddingAsset);
        expect(repo.uploadedImages.map((file) => file.path), [delayed.path]);
        expect(repo.submittedContentSubmissions.single.city, 'Campobasso');
        expect(repo.submittedSubmissionAssets.single, [metadata]);
        expect(owner.state.city, 'later city');

        final latePick = Completer<List<XFile>>();
        final enteredPicker = Completer<void>();
        final secondPicker = FakeImagePicker(
          onPickMultipleMedia: () {
            enteredPicker.complete();
            return latePick.future;
          },
        );
        final second = _buildInMemory(repo: repo, picker: secondPicker);
        _fill(second);
        expect(second.requestAddAsset(), isTrue);
        await enteredPicker.future;
        final secondIntent = second.reserveSubmit()!;
        latePick.complete([later]);
        expect(second.commitSubmit(secondIntent), isTrue);
        await _settle(() => second.isSubmitting || second.isAddingAsset);
        expect(repo.submittedSubmissionAssets.last, isEmpty);
        expect(second.assets.single.file, same(later));
      },
    );

    test(
      'upload failure stops at the first error and preserves the bound form',
      () async {
        final images = [_photo(1), _photo(2), _photo(3)];
        final failure = Exception('upload failed');
        final repo = FakeContentSubmissionRepository(
          uploadImageTaskResults: [
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(
                  secureUrl: 'https://example.test/first',
                  width: 1,
                  height: 1,
                ),
              ),
            ),
            FakeImageUploadTask.completed(Result.error(failure)),
          ],
        );
        final owner = _buildInMemory(
          repo: repo,
          picker: FakeImagePicker(onPickMultipleMedia: () async => images),
        );
        _fill(owner);
        final id = owner.state.clientSubmissionId;
        await requestAndWait(owner.requestAddAsset, () => owner.isAddingAsset);
        await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
        expect(
          repo.uploadedImages.map((file) => file.path),
          images.take(2).map((file) => file.path),
        );
        expect(repo.uploadIdentities, ['test-guest', 'test-guest']);
        expect(repo.submitCallCount, 0);
        expect(owner.submitSnapshot.domainError, same(failure));
        expect(owner.state.clientSubmissionId, id);
        expect(owner.state.boundIdentity, 'test-guest');
        expect(owner.assets.map((asset) => asset.file), images);
      },
    );

    test(
      'uploads live files and submits successful metadata in selection order',
      () async {
        final images = [_photo(3), _photo(1), _photo(2)];
        final metadata = [
          for (final image in images)
            SubmissionAsset(
              secureUrl: 'https://example.test/${image.path}',
              width: 1,
              height: 1,
            ),
        ];
        final repo = FakeContentSubmissionRepository(
          uploadImageTaskResults: [
            for (final entry in metadata)
              FakeImageUploadTask.completed(Result.success(entry)),
          ],
        );
        final owner = _buildInMemory(
          repo: repo,
          picker: FakeImagePicker(onPickMultipleMedia: () async => images),
        );
        _fill(owner);
        await requestAndWait(owner.requestAddAsset, () => owner.isAddingAsset);
        await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
        expect(
          repo.uploadedImages.map((file) => file.path),
          images.map((file) => file.path),
        );
        expect(repo.submittedSubmissionAssets.single, metadata);
        expect(owner.assets, isEmpty);
        expect(owner.hasUnsavedChanges, isFalse);
      },
    );

    test(
      'the original account is required even if it changes before handoff',
      () async {
        final auth = FakeGuestIdentityRepository(currentIdentity: 'a');
        final repo = FakeContentSubmissionRepository();
        final owner = _buildInMemory(repo: repo, auth: auth);
        _fill(owner);
        final intent = owner.reserveSubmit()!;
        auth.currentIdentity = 'b';
        expect(owner.commitSubmit(intent), isTrue);
        await _settle(() => owner.isSubmitting);
        expect(
          owner.submitSnapshot.domainError,
          isA<GuestIdentityUnavailableException>(),
        );
        expect(owner.state.boundIdentity, isNull);
        expect(repo.submitCallCount, 0);
      },
    );

    test(
      'cancelling submit before handoff permits a new intent without sending',
      () async {
        final repo = FakeContentSubmissionRepository();
        final owner = _buildInMemory(repo: repo);
        _fill(owner);
        final intent = owner.reserveSubmit()!;
        owner.cancelSubmit(intent);
        expect(owner.commitSubmit(intent), isFalse);
        expect(owner.submitSnapshot.idle, isTrue);
        expect(repo.submitCallCount, 0);
        await requestAndWait(owner.requestSubmit, () => owner.isSubmitting);
        expect(repo.submitCallCount, 1);
      },
    );

    test(
      'accepts 10 MiB, skips oversized and duplicate photos in order',
      () async {
        final exact = XFile.fromData(
          Uint8List.fromList([1]),
          length: kCloudinaryMaxUploadBytes,
        );
        final oversized = XFile.fromData(
          Uint8List.fromList([2]),
          length: kCloudinaryMaxUploadBytes + 1,
        );
        final other = _photo(3);
        final owner = _buildInMemory(
          picker: FakeImagePicker(
            onPickMultipleMedia: () async => [
              exact,
              oversized,
              _photo(1),
              other,
            ],
          ),
        );
        await requestAndWait(owner.requestAddAsset, () => owner.isAddingAsset);
        expect(owner.assets.map((asset) => asset.file), [exact, other]);
        final result =
            owner.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
        expect(result.value.hasOversizedRejections, isTrue);
      },
    );

    group('OpenSpec 5 gates', () {
      test('A3 captured issue preserves a later valid temporal edit', () async {
        final repository = FakeContentSubmissionRepository(
          submitResult: Result.error(Exception('remote rejected')),
        );
        final vm = buildViewModel(contentSubmissionRepository: repository);
        addTearDown(vm.dispose);

        vm
          ..setCity('Rome')
          ..setName('Draft')
          ..setUserEmail('anna@example.test')
          ..setUserName('Anna')
          ..setEventEnabled(enabled: true);
        expect(vm.validateEventTimeForSubmission(), isFalse);
        final capturedIssue = vm.eventTimeIssue;
        expect(capturedIssue, isNotNull);
        expect(vm.requestSubmit(), isTrue);
        vm.setEventEnabled(enabled: false);
        expect(vm.eventTimeIssue, isNull);
        await settleContentSubmissionTurns();
        while (vm.isSubmitting) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(vm.submitSnapshot.domainError, isNotNull);
        expect(repository.submitCallCount, 0);
        expect(vm.isEvent, isFalse);
        expect(
          vm.eventTimeIssue,
          isNull,
          reason: 'captured failure must not republish an obsolete issue',
        );
        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
        expect(repository.submitCallCount, 1);
        expect(repository.submittedContentSubmissions.single.allDay, isFalse);
      });

      for (final kind in [
        'domain',
        'exception',
        'state',
        'object',
        'assertion',
      ]) {
        testWidgets('E3 $kind primary survives release and stops uploads', (
          tester,
        ) async {
          final f = await ContentSubmissionCommandFixture.ready();
          final original = switch (kind) {
            'domain' || 'exception' => Exception('primary upload failure'),
            'state' => StateError('primary upload failure'),
            'assertion' => AssertionError('primary upload failure'),
            _ => Object(),
          };
          final stack = StackTrace.fromString(
            '#0 originalUpload (file:///original_upload.dart:12:3)',
          );
          final uncaught = <Object>[];
          final stacks = <StackTrace>[];
          runZonedGuarded(
            () {
              f.repository.uploadImageTaskResult = kind == 'domain'
                  ? FakeImageUploadTask.completed(
                      Result.error(original as Exception),
                    )
                  : FakeImageUploadTask.throwing(original, stackTrace: stack);
              expect(f.vm.requestSubmit(), isTrue);
            },
            (error, stack) {
              uncaught.add(error);
              stacks.add(stack);
            },
          );
          await pumpCommandTurns(tester);
          expect(f.vm.isSubmitting, isFalse);
          expect(f.repository.uploadedImages, hasLength(1));
          expect(f.repository.uploadedImages.single.path, '/picker/first.jpg');
          expect(f.repository.submitCallCount, 0);
          expect(
            f.vm.state.clientSubmissionId,
            ContentSubmissionCommandFixture.identity,
          );
          expect(f.vm.assets, hasLength(2));
          if (kind == 'assertion') {
            expect(uncaught, [same(original)]);
            expect(stacks.single.toString(), contains('original_upload.dart'));
            expect(f.vm.submitSnapshot.domainError, isNull);
            expect(f.vm.submitSnapshot.unexpectedError, isNull);
            expect(
              commandLogger.eventsOfType<CommandExecutionFailed>(),
              isEmpty,
            );
          } else if (kind == 'domain') {
            expect(uncaught, isEmpty);
            expect(f.vm.submitSnapshot.domainError, same(original));
            expect(f.vm.submitSnapshot.unexpectedError, isNull);
            expect(
              commandLogger.eventsOfType<CommandExecutionFailed>(),
              isEmpty,
            );
          } else {
            expect(uncaught, isEmpty);
            expect(f.vm.submitSnapshot.unexpectedError, same(original));
            expect(f.vm.submitSnapshot.domainError, isNull);
            expect(
              commandLogger.eventsOfType<CommandExecutionFailed>(),
              hasLength(1),
            );
            expect(
              commandLogger.firstCallOfType<CommandExecutionFailed>()!.error,
              same(original),
            );
            expect(
              commandLogger
                  .firstCallOfType<CommandExecutionFailed>()!
                  .stackTrace
                  .toString(),
              contains('original_upload.dart'),
            );
          }
          expect(f.vm.isSubmitting, isFalse);
          f.vm.dispose();
          await pumpPhysicalCommandDisposal(tester);
          expect(tester.takeException(), isNull);
        });
      }

      test(
        'a direct picker file error is reported once as an expected failure',
        () async {
          final featureLogger = MockLogger();
          final directory = await Directory.systemTemp.createTemp(
            'moliseis_missing_candidate_',
          );
          addTearDown(() => directory.delete(recursive: true));
          final candidate = XFile('${directory.path}/missing.jpg');
          final vm = buildViewModel(
            logger: featureLogger,
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [candidate],
            ),
          );
          addTearDown(vm.dispose);
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          expect(vm.addAssetSnapshot.unexpectedError, isNull);
          expect(vm.addAssetSnapshot.domainError, isA<FileSystemException>());
          expect(
            featureLogger.eventsOfType<ContentSubmissionAssetAddFailed>(),
            hasLength(1),
          );
          expect(
            featureLogger
                .firstCallOfType<ContentSubmissionAssetAddFailed>()!
                .error,
            same(vm.addAssetSnapshot.domainError),
          );
          expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
          expect(vm.assets, isEmpty);
        },
      );

      test(
        'L3 picker PlatformException remains domain with feature logging',
        () async {
          final featureLogger = MockLogger();
          final original = PlatformException(code: 'selection-unavailable');
          final vm = buildViewModel(
            logger: featureLogger,
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => throw original,
            ),
          );
          addTearDown(vm.dispose);
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          expect(vm.addAssetSnapshot.domainError, same(original));
          expect(vm.addAssetSnapshot.unexpectedError, isNull);
          expect(
            featureLogger.eventsOfType<ContentSubmissionAssetAddFailed>(),
            hasLength(1),
          );
          expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
        },
      );

      test(
        'S14 add admitted after submit cannot enter captured membership',
        () async {
          final f = await ContentSubmissionCommandFixture.ready();
          addTearDown(f.vm.dispose);
          expect(f.vm.requestSubmit(), isTrue);
          expect(f.vm.requestAddAsset(), isTrue);
          while (f.vm.isSubmitting || f.vm.isAddingAsset) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(f.repository.uploadedImages.map((file) => file.path), [
            '/picker/first.jpg',
            '/picker/second.jpg',
          ]);
          expect(f.repository.uploadedImages, hasLength(2));
          expect(f.repository.submitCallCount, 1);
          expect(f.repository.submittedContentSubmissions.single.name, 'D0');
          expect(f.repository.submittedClientSubmissionIds, [
            ContentSubmissionCommandFixture.identity,
          ]);
          expect(f.vm.assets, hasLength(3));
          expect(
            f.vm.state.clientSubmissionId,
            ContentSubmissionCommandFixture.identity,
          );
          expect(f.vm.addAssetSnapshot.completed, isTrue);
          expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
          expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
        },
      );

      test('dirty fields are captured before ordered uploads', () async {
        final photo = _GatedPhoto(3);
        final f = await ContentSubmissionCommandFixture.ready(
          candidates: [photo],
        );
        addTearDown(f.vm.dispose);
        final add = requestAndWait(
          f.vm.requestAddAsset,
          () => f.vm.isAddingAsset,
        );
        await photo.entered.future;
        f.vm.setName('Captured');
        final submit = requestAndWait(
          f.vm.requestSubmit,
          () => f.vm.isSubmitting,
        );
        f.vm.setName('Later');
        photo.release.complete();
        await Future.wait([add, submit]);
        expect(f.repository.uploadedImages.map((file) => file.path), [
          '/picker/first.jpg',
          '/picker/second.jpg',
          photo.path,
        ]);
        expect(
          f.repository.submittedContentSubmissions.single.name,
          'Captured',
        );
        expect(f.vm.state.name, 'Later');
        expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
      });

      test(
        'S15 failed anterior file read preserves available P Q for submit',
        () async {
          final failed = _GatedPhoto(4);
          final f = await ContentSubmissionCommandFixture.ready(
            candidates: [failed],
          );
          addTearDown(f.vm.dispose);
          final add = requestAndWait(
            f.vm.requestAddAsset,
            () => f.vm.isAddingAsset,
          );
          await failed.entered.future;
          final submit = requestAndWait(
            f.vm.requestSubmit,
            () => f.vm.isSubmitting,
          );
          f.vm.setName('D1');
          const acquireFailure = FileSystemException('candidate unavailable');
          failed.release.completeError(acquireFailure);
          await Future.wait([add, submit]);
          expect(f.vm.addAssetSnapshot.domainError, same(acquireFailure));
          expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
          expect(f.vm.assets.map((a) => a.digest), [
            ContentSubmissionCommandFixture.firstDigest,
            ContentSubmissionCommandFixture.secondDigest,
          ]);
          expect(
            f.repository.uploadedImages.map((file) => file.path),
            f.vm.assets.map((a) => a.file.path),
          );
          expect(f.repository.uploadedImages, hasLength(2));
          expect(f.repository.submitCallCount, 1);
          expect(f.repository.submittedContentSubmissions.single.name, 'D0');
          expect(f.repository.submittedClientSubmissionIds, [
            ContentSubmissionCommandFixture.identity,
          ]);
          expect(f.vm.state.name, 'D1');
          expect(
            f.vm.state.clientSubmissionId,
            ContentSubmissionCommandFixture.identity,
          );
          expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
        },
      );

      test('a queued send cannot adopt a replacement form identity', () async {
        final photo = _GatedPhoto(1);
        final repo = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          contentSubmissionRepository: repo,
          restoredFields: makeSubmittableFormData(boundIdentity: 'lost-owner'),
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [photo],
          ),
        );
        addTearDown(vm.dispose);
        final previous = vm.state.clientSubmissionId;
        final add = requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        await photo.entered.future;
        final intent = vm.reserveSubmit()!;
        vm
          ..cancelSubmit(intent)
          ..discardUnavailableForm();
        photo.release.complete();
        await add;
        expect(vm.commitSubmit(intent), isFalse);
        expect(vm.state.clientSubmissionId, isNot(previous));
        expect(vm.assets, isEmpty);
        expect(repo.submitCallCount, 0);
      });

      test(
        'disposal drains queued submit without another read or request',
        () async {
          final photo = _GatedPhoto(1);
          final repo = FakeContentSubmissionRepository();
          final vm = buildViewModel(
            contentSubmissionRepository: repo,
            restoredFields: makeSubmittableFormData(),
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [photo, _photo(2)],
            ),
          );
          expect(vm.requestAddAsset(), isTrue);
          await photo.entered.future;
          expect(vm.requestSubmit(), isTrue);
          vm.dispose();
          photo.release.complete();
          await settleContentSubmissionTurns();
          expect(vm.assets, isEmpty);
          expect(repo.uploadedImages, isEmpty);
          expect(repo.submitCallCount, 0);
        },
      );

      test('S19 prior removal is reflected by sealed membership', () async {
        final f = await ContentSubmissionCommandFixture.ready();
        addTearDown(f.vm.dispose);
        final remove = requestAndWait(
          () => f.vm.requestRemoveAssetAt(0),
          () => f.vm.isRemovingAsset,
        );
        final submit = requestAndWait(
          f.vm.requestSubmit,
          () => f.vm.isSubmitting,
        );
        f.vm.setName('D1');
        await Future.wait([remove, submit]);
        expect(f.vm.removeAssetAtSnapshot.completed, isTrue);
        expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
        expect(f.repository.uploadedImages.map((file) => file.path), [
          '/picker/second.jpg',
        ]);
        expect(f.repository.submitCallCount, 1);
        expect(f.repository.submittedContentSubmissions.single.name, 'D0');
        expect(f.repository.submittedClientSubmissionIds, [
          ContentSubmissionCommandFixture.identity,
        ]);
        expect(
          f.vm.assets.single.digest,
          ContentSubmissionCommandFixture.secondDigest,
        );
        expect(f.vm.state.name, 'D1');
      });

      for (final restored in [false, true]) {
        test(
          'a later picker result is excluded for both fresh and seeded forms',
          () async {
            final photo = _photo(1);
            final seed = _photo(2);
            final result = Completer<List<XFile>>();
            final entered = Completer<void>();
            final repo = FakeContentSubmissionRepository(
              submitResult: Result.error(Exception('offline')),
            );
            final vm = buildViewModel(
              contentSubmissionRepository: repo,
              restoredFields: restored ? makeSubmittableFormData() : null,
              restoredAssets: [if (restored) (file: seed, digest: 'seed')],
              imagePicker: FakeImagePicker(
                onPickMultipleMedia: () {
                  entered.complete();
                  return result.future;
                },
              ),
            );
            addTearDown(vm.dispose);
            _fill(vm);
            expect(vm.requestAddAsset(), isTrue);
            await entered.future;
            final submit = requestAndWait(
              vm.requestSubmit,
              () => vm.isSubmitting,
            );
            result.complete([photo]);
            await submit;
            await _settle(() => vm.isAddingAsset);
            expect(repo.uploadedImages.map((file) => file.path), [
              if (restored) seed.path,
            ]);
            expect(vm.assets.last.file, same(photo));
          },
        );
      }

      testWidgets('S20 disposal before deferred entry performs no I/O', (
        tester,
      ) async {
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(contentSubmissionRepository: repository);
        expect(vm.requestSubmit(), isTrue);
        vm.dispose();
        final frozen = vm.submitSnapshot;
        await pumpPhysicalCommandDisposal(tester);
        expect(repository.uploadedImages, isEmpty);
        expect(repository.submitCallCount, 0);
        expect(vm.submitSnapshot, same(frozen));
        expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
        expect(tester.takeException(), isNull);
      });

      test(
        'S21 earlier batch keeps committed X when following Z file read fails',
        () async {
          final failed = _GatedPhoto(4);
          final f = await ContentSubmissionCommandFixture.ready(
            candidates: [_photo(3), failed],
          );
          addTearDown(f.vm.dispose);
          final add = requestAndWait(
            f.vm.requestAddAsset,
            () => f.vm.isAddingAsset,
          );
          await failed.entered.future;
          final submit = requestAndWait(
            f.vm.requestSubmit,
            () => f.vm.isSubmitting,
          );
          const failure = FileSystemException('candidate unavailable');
          failed.release.completeError(failure);
          await Future.wait([add, submit]);
          expect(f.vm.addAssetSnapshot.domainError, same(failure));
          expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
          expect(f.repository.uploadedImages.map((file) => file.path), [
            '/picker/first.jpg',
            '/picker/second.jpg',
            _photo(3).path,
          ]);
          expect(f.repository.uploadedImages, hasLength(3));
          expect(f.repository.submitCallCount, 1);
          expect(f.repository.submittedClientSubmissionIds, [
            ContentSubmissionCommandFixture.identity,
          ]);
          expect(f.repository.submittedContentSubmissions.single.name, 'D0');
          expect(
            f.vm.state.clientSubmissionId,
            ContentSubmissionCommandFixture.identity,
          );
          expect(f.vm.assets, hasLength(3));
          expect(commandLogger.eventsOfType<CommandExecutionFailed>(), isEmpty);
        },
      );

      for (final lane in ['add', 'remove', 'submit']) {
        test(
          'A1 rejects duplicate $lane admission without replacing snapshot',
          () async {
            debugDefaultTargetPlatformOverride = TargetPlatform.android;
            addTearDown(() => debugDefaultTargetPlatformOverride = null);
            final picker = FakeImagePicker(
              onPickMultipleMedia: () async => [
                XFile.fromData(Uint8List.fromList([1]), name: 'asset.jpg'),
              ],
            );
            final repository = FakeContentSubmissionRepository(
              submitResult: Result.error(Exception('remote rejected')),
            );
            final vm = buildViewModel(
              imagePicker: picker,
              contentSubmissionRepository: repository,
            );
            addTearDown(vm.dispose);

            vm
              ..setCity('Rome')
              ..setName('A')
              ..setUserEmail('anna@example.test')
              ..setUserName('Anna');
            if (lane == 'remove') {
              await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
            }
            final request = switch (lane) {
              'add' => vm.requestAddAsset,
              'remove' => () => vm.requestRemoveAssetAt(0),
              'submit' => vm.requestSubmit,
              _ => throw StateError('Unknown lane'),
            };
            final running = switch (lane) {
              'add' => () => vm.isAddingAsset,
              'remove' => () => vm.isRemovingAsset,
              'submit' => () => vm.isSubmitting,
              _ => throw StateError('Unknown lane'),
            };
            final snapshot = switch (lane) {
              'add' => () => vm.addAssetSnapshot,
              'remove' => () => vm.removeAssetAtSnapshot,
              'submit' => () => vm.submitSnapshot,
              _ => throw StateError('Unknown lane'),
            };
            expect(request(), isTrue);
            expect(running(), isTrue);
            final admittedSnapshot = snapshot();
            expect(request(), isFalse);
            expect(snapshot(), same(admittedSnapshot));
            while (running()) {
              await Future<void>.delayed(Duration.zero);
            }
            switch (lane) {
              case 'add':
                expect(picker.pickMultipleMediaLimits, hasLength(1));
              case 'remove':
                expect(vm.assets, isEmpty);
              case 'submit':
                expect(repository.submitCallCount, 1);
              case 'clear':
            }
          },
        );
      }

      testWidgets('A2 disposal in admission observer prevents deferred I/O', (
        tester,
      ) async {
        final picker = FakeImagePicker();
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          imagePicker: picker,
          contentSubmissionRepository: repository,
        );
        vm.addListener(() {
          if (vm.isSubmitting) vm.dispose();
        });
        expect(vm.requestSubmit(), isTrue);
        final frozen = vm.submitSnapshot;
        await pumpCommandTurns(tester);
        await pumpPhysicalCommandDisposal(tester);
        expect(repository.submitCallCount, 0);
        expect(picker.pickMultipleMediaLimits, isEmpty);
        expect(vm.submitSnapshot, same(frozen));
        expect(vm.requestSubmit(), isFalse);
      });

      test('A3 captures the form before deferred action entry', () async {
        final repository = FakeContentSubmissionRepository(
          submitResult: Result.error(Exception('remote rejected')),
        );
        final vm = buildViewModel(contentSubmissionRepository: repository);
        addTearDown(vm.dispose);

        vm
          ..setCity('Rome')
          ..setName('Draft A')
          ..setUserEmail('anna@example.test')
          ..setUserName('Anna');
        final identity = vm.state.clientSubmissionId;
        final submission = requestAndWait(
          vm.requestSubmit,
          () => vm.isSubmitting,
        );
        vm.setName('Draft B');
        await submission;

        expect(repository.submitCallCount, 1);
        expect(repository.submittedClientSubmissionIds, [identity]);
        expect(repository.submittedContentSubmissions.single.name, 'Draft A');
        expect(vm.state.name, 'Draft B');
        expect(vm.hasUnsavedChanges, isTrue);
      });

      test(
        'D5 late acknowledgement starts no local retirement after disposal',
        () async {
          final repository = ControllableSubmissionRepository();
          final vm = buildViewModel(contentSubmissionRepository: repository)
            ..setCity('Rome')
            ..setName('Draft A')
            ..setUserEmail('anna@example.test')
            ..setUserName('Anna');
          final identity = vm.state.clientSubmissionId;
          var notifications = 0;
          vm.addListener(() => notifications++);
          final submission = requestAndWait(
            vm.requestSubmit,
            () => vm.isSubmitting,
          );
          while (repository.submitCallCount == 0) {
            await Future<void>.delayed(Duration.zero);
          }
          vm.dispose();
          final notificationsAtDisposal = notifications;
          repository.completeSubmission(const Result.success(null));
          await submission;
          await settleContentSubmissionTurns();

          expect(repository.submitCallCount, 1);
          expect(vm.state.clientSubmissionId, identity);
          expect(notifications, notificationsAtDisposal);
        },
      );

      test(
        'previously registered live intake belongs to the submit payload',
        () async {
          final photo = _GatedPhoto(3);
          final f = await ContentSubmissionCommandFixture.ready(
            candidates: [photo],
          );
          addTearDown(f.vm.dispose);
          final add = requestAndWait(
            f.vm.requestAddAsset,
            () => f.vm.isAddingAsset,
          );
          await photo.entered.future;
          f.vm.setName('Captured');
          final submit = requestAndWait(
            f.vm.requestSubmit,
            () => f.vm.isSubmitting,
          );
          f.vm.setName('Later');
          photo.release.complete();
          await Future.wait([add, submit]);
          expect(f.repository.uploadedImages.map((file) => file.path), [
            '/picker/first.jpg',
            '/picker/second.jpg',
            photo.path,
          ]);
          expect(
            f.repository.submittedContentSubmissions.single.name,
            'Captured',
          );
          expect(f.vm.state.name, 'Later');
          expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
        },
      );

      for (final acknowledged in [false, true]) {
        test(
          'the sealed membership is stable on acknowledgement or failure',
          () async {
            final repo = ControllableSubmissionRepository();
            final vm = buildViewModel(
              contentSubmissionRepository: repo,
              restoredFields: makeSubmittableFormData(),
              imagePicker: FakeImagePicker(
                onPickMultipleMedia: () async => [_photo(4)],
              ),
            );
            addTearDown(vm.dispose);
            final identity = vm.state.clientSubmissionId;
            final submit = requestAndWait(
              vm.requestSubmit,
              () => vm.isSubmitting,
            );
            while (repo.submitCallCount == 0) {
              await Future<void>.delayed(Duration.zero);
            }
            await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
            expect(vm.assets, hasLength(1));
            expect(repo.submittedSubmissionAssets.single, isEmpty);
            repo.completeSubmission(
              acknowledged
                  ? const Result.success(null)
                  : Result.error(Exception('offline')),
            );
            await submit;
            expect(vm.assets, hasLength(acknowledged ? 0 : 1));
            expect(
              vm.state.clientSubmissionId,
              acknowledged ? isNot(identity) : identity,
            );
          },
        );
      }
    });

    test('all-day submission captures bounds without a chosen clock', () async {
      final repository = FakeContentSubmissionRepository();
      final vm = buildViewModel(contentSubmissionRepository: repository);
      addTearDown(vm.dispose);
      vm
        ..setCity('Campobasso')
        ..setName('Event')
        ..setUserName('Anna')
        ..setUserEmail('anna@example.test')
        ..setEventEnabled(enabled: true)
        ..setAllDay(allDay: true)
        ..setStartCalendarDate(EventCalendarDate(2026, 3, 29))
        ..setEndCalendarDate(EventCalendarDate(2026, 3, 30));
      expect(vm.startClockTime, isNull);
      await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
      expect(vm.submitSnapshot.completed, isTrue);
      final submitted = repository.submittedContentSubmissions.single;
      expect(submitted.allDay, isTrue);
      expect(submitted.startDate, DateTime.utc(2026, 3, 28, 23));
      expect(
        submitted.endDate,
        DateTime.utc(2026, 3, 30, 21, 59, 59, 999, 999),
      );
    });

    test('toggle off retains final day and requires a new clock', () async {
      final repository = FakeContentSubmissionRepository();
      final vm = buildViewModel(contentSubmissionRepository: repository);
      addTearDown(vm.dispose);
      vm
        ..setCity('Campobasso')
        ..setName('Event')
        ..setUserName('Anna')
        ..setUserEmail('anna@example.test')
        ..setStartCalendarDate(EventCalendarDate(2026, 10, 25))
        ..setStartClockTime(EventClockTime(1, 30))
        ..setEndCalendarDate(EventCalendarDate(2026, 10, 26))
        ..setAllDay(allDay: true)
        ..setAllDay(allDay: false);
      expect(vm.startClockTime, isNull);
      expect(vm.endCalendarDate, EventCalendarDate(2026, 10, 26));
      await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
      expect(vm.eventTimeIssue, EventTimeIssue.missingStartTime);
      expect(repository.submittedContentSubmissions, isEmpty);
      vm.setStartClockTime(EventClockTime(10, 30));
      await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
      expect(repository.submittedContentSubmissions.single.allDay, isFalse);
    });

    test(
      'live intake skips a restored duplicate before using the last slot',
      () async {
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => [_photo(1), _photo(5), _photo(6)],
        );
        final photos = [
          for (var index = 1; index <= 4; index++)
            (file: _photo(index), digest: sha1.convert([index]).toString()),
        ];
        final vm = buildViewModel(imagePicker: picker, restoredAssets: photos);
        addTearDown(vm.dispose);
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(picker.pickMultipleMediaLimits, [
          ContentSubmissionViewModel.maximumAssetCount,
        ]);
        expect(vm.assets.take(4), photos);
        expect(vm.assets.last.file.path, _photo(5).path);
        expect(
          (vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>)
              .value
              .rejectedForLimitCount,
          1,
        );
      },
    );

    test('a late pick cannot attach after the form identity rotates', () async {
      final pickerEntered = Completer<void>();
      final pendingPicker = Completer<List<XFile>>();
      final vm = buildViewModel(
        restoredFields: ContentSubmissionFormData(boundIdentity: 'lost-owner'),
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () {
            pickerEntered.complete();
            return pendingPicker.future;
          },
        ),
      );
      addTearDown(vm.dispose);
      final oldIdentity = vm.state.clientSubmissionId;
      final add = requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
      await pickerEntered.future;
      vm.discardUnavailableForm();
      pendingPicker.complete([_photo(1)]);
      await add;
      expect(vm.state.clientSubmissionId, isNot(oldIdentity));
      expect(vm.assets, isEmpty);
    });

    group('addAsset', () {
      test('keeps the picker source file without copying it', () async {
        final selected = _photo(1);
        final vm = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [selected],
          ),
        );
        addTearDown(vm.dispose);
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(vm.assets.single.file, same(selected));
        expect(vm.assets.single.file.path, selected.path);
      });

      test('accepts exactly the maximum number of assets', () async {
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => List<XFile>.generate(
            ContentSubmissionViewModel.maximumAssetCount,
            (index) => XFile.fromData(
              Uint8List.fromList([index]),
              path: '/tmp/exact-$index.jpg',
            ),
          ),
        );
        final vm = buildViewModel(imagePicker: picker);

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

        final result =
            vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
        expect(
          vm.assets,
          hasLength(ContentSubmissionViewModel.maximumAssetCount),
        );
        expect(
          vm.assets.map((asset) => asset.digest).toList(),
          List<String>.generate(
            ContentSubmissionViewModel.maximumAssetCount,
            (index) => sha1.convert([index]).toString(),
          ),
        );
        expect(
          vm.assets.map((asset) => asset.file.path),
          List.generate(
            ContentSubmissionViewModel.maximumAssetCount,
            (index) => '/tmp/exact-$index.jpg',
          ),
        );
        expect(picker.pickMultipleMediaLimits, [
          ContentSubmissionViewModel.maximumAssetCount,
        ]);
        expect(result.value.rejectedForLimitCount, 0);
        expect(result.value.hasOversizedRejections, isFalse);
        expect(result.value.hasAssetLimitRejections, isFalse);
        expect(result.value.hasRejections, isFalse);
      });

      test('caps picker results and reports selection overflow', () async {
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => List<XFile>.generate(
            ContentSubmissionViewModel.maximumAssetCount + 1,
            (index) => XFile.fromData(
              Uint8List.fromList([index]),
              path: '/tmp/overflow-$index.jpg',
            ),
          ),
        );
        final logger = MockLogger();
        final vm = buildViewModel(imagePicker: picker, logger: logger);

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

        final result =
            vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
        expect(
          vm.assets,
          hasLength(ContentSubmissionViewModel.maximumAssetCount),
        );
        expect(
          vm.assets.map((asset) => asset.digest).toList(),
          List<String>.generate(
            ContentSubmissionViewModel.maximumAssetCount,
            (index) => sha1.convert([index]).toString(),
          ),
        );
        expect(picker.pickMultipleMediaLimits, [
          ContentSubmissionViewModel.maximumAssetCount,
        ]);
        expect(result.value.rejectedForLimitCount, 1);
        expect(result.value.hasOversizedRejections, isFalse);
        expect(result.value.hasAssetLimitRejections, isTrue);
        expect(result.value.hasRejections, isTrue);
        expect(vm.addAssetSnapshot.completed, isTrue);
        expect(vm.addAssetSnapshot.hasFailure, isFalse);
        expect(logger.eventsOfType<ContentSubmissionAssetAddFailed>(), isEmpty);
      });

      test(
        'applies remaining admission capacity after the bounded picker batch',
        () async {
          var pickRound = 0;
          final picker = FakeImagePicker(
            onPickMultipleMedia: () async {
              pickRound++;
              return pickRound == 1
                  ? List<XFile>.generate(
                      3,
                      (index) => XFile.fromData(
                        Uint8List.fromList([index]),
                        path: '/tmp/first-round-$index.jpg',
                      ),
                    )
                  : List<XFile>.generate(
                      3,
                      (index) => XFile.fromData(
                        Uint8List.fromList([index + 3]),
                        path: '/tmp/second-round-$index.jpg',
                      ),
                    );
            },
          );
          final vm = buildViewModel(imagePicker: picker);

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          final result =
              vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
          expect(
            vm.assets,
            hasLength(ContentSubmissionViewModel.maximumAssetCount),
          );
          expect(vm.assets.map((asset) => asset.digest).toList(), [
            sha1.convert([0]).toString(),
            sha1.convert([1]).toString(),
            sha1.convert([2]).toString(),
            sha1.convert([3]).toString(),
            sha1.convert([4]).toString(),
          ]);
          expect(picker.pickMultipleMediaLimits, [
            ContentSubmissionViewModel.maximumAssetCount,
            ContentSubmissionViewModel.maximumAssetCount,
          ]);
          expect(result.value.rejectedForLimitCount, 1);
          expect(result.value.hasOversizedRejections, isFalse);
          expect(result.value.hasAssetLimitRejections, isTrue);
        },
      );

      test(
        'does not open the picker when assets already reach the limit',
        () async {
          final picker = FakeImagePicker(
            onPickMultipleMedia: () async => List<XFile>.generate(
              ContentSubmissionViewModel.maximumAssetCount,
              (index) => XFile.fromData(
                Uint8List.fromList([index]),
                path: '/tmp/full-$index.jpg',
              ),
            ),
          );
          final vm = buildViewModel(imagePicker: picker);

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          final result =
              vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
          expect(
            vm.assets,
            hasLength(ContentSubmissionViewModel.maximumAssetCount),
          );
          expect(picker.pickMultipleMediaLimits, [
            ContentSubmissionViewModel.maximumAssetCount,
          ]);
          expect(result.value.hasRejections, isFalse);
          expect(vm.addAssetSnapshot.completed, isTrue);
          expect(vm.addAssetSnapshot.hasFailure, isFalse);
        },
      );

      test(
        'skips duplicates before admitting the first unique final-slot image',
        () async {
          var pickRound = 0;
          final picker = FakeImagePicker(
            onPickMultipleMedia: () async {
              pickRound++;
              return pickRound == 1
                  ? List<XFile>.generate(
                      4,
                      (index) => XFile.fromData(
                        Uint8List.fromList([index + 1]),
                        path: '/tmp/original-$index.jpg',
                      ),
                    )
                  : [
                      XFile.fromData(
                        Uint8List.fromList([1]),
                        path: '/tmp/duplicate.jpg',
                      ),
                      XFile.fromData(
                        Uint8List.fromList([99]),
                        path: '/tmp/overflow.jpg',
                      ),
                      XFile.fromData(
                        Uint8List.fromList([100]),
                        path: '/tmp/second-overflow.jpg',
                      ),
                    ];
            },
          );
          final vm = buildViewModel(imagePicker: picker);

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          final result =
              vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
          expect(vm.assets, hasLength(5));
          expect(vm.assets.map((asset) => asset.digest).toList(), [
            sha1.convert([1]).toString(),
            sha1.convert([2]).toString(),
            sha1.convert([3]).toString(),
            sha1.convert([4]).toString(),
            sha1.convert([99]).toString(),
          ]);
          expect(picker.pickMultipleMediaLimits, [
            ContentSubmissionViewModel.maximumAssetCount,
            ContentSubmissionViewModel.maximumAssetCount,
          ]);
          expect(result.value.rejectedForLimitCount, 1);
          expect(result.value.hasOversizedRejections, isFalse);
          expect(result.value.hasAssetLimitRejections, isTrue);
        },
      );

      test('reports oversized and asset-limit rejections together', () async {
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => [
            XFile.fromData(
              Uint8List.fromList([1]),
              path: '/tmp/oversized.jpg',
              length: kCloudinaryMaxUploadBytes + 1,
            ),
            ...List<XFile>.generate(
              ContentSubmissionViewModel.maximumAssetCount - 1,
              (index) => XFile.fromData(
                Uint8List.fromList([index + 2]),
                path: '/tmp/combined-$index.jpg',
              ),
            ),
          ],
        );
        final vm = buildViewModel(
          imagePicker: picker,
          restoredAssets: [
            (file: _photo(80), digest: sha1.convert([80]).toString()),
            (file: _photo(81), digest: sha1.convert([81]).toString()),
          ],
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

        final result =
            vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
        expect(
          vm.assets,
          hasLength(ContentSubmissionViewModel.maximumAssetCount),
        );
        expect(result.value.rejectedNames, ['oversized.jpg']);
        expect(result.value.rejectedForLimitCount, 1);
        expect(result.value.hasOversizedRejections, isTrue);
        expect(result.value.hasAssetLimitRejections, isTrue);
        expect(result.value.hasRejections, isTrue);
        expect(vm.addAssetSnapshot.completed, isTrue);
        expect(vm.addAssetSnapshot.hasFailure, isFalse);
      });

      test(
        'deduplicates files with the same content in a single pick',
        () async {
          final bytes = Uint8List.fromList([1, 2, 3]);
          final vm = buildViewModel(
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [
                XFile.fromData(bytes, name: 'a.jpg'),
                XFile.fromData(bytes, name: 'a_copy.jpg'),
              ],
            ),
          );

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          expect(vm.assets, hasLength(1));
        },
      );

      test('does not add a file whose content was already added', () async {
        final bytes = Uint8List.fromList([1, 2, 3]);
        final vm = buildViewModel(
          restoredFields: ContentSubmissionFormData(),
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [
              XFile.fromData(bytes, name: 'a.jpg'),
            ],
          ),
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        await requestAndWait(
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        ); // same content, second session

        expect(vm.assets, hasLength(1));
      });

      test('adds two files with different content', () async {
        var callCount = 0;
        final vm = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async {
              callCount++;
              return callCount == 1
                  ? [
                      XFile.fromData(
                        Uint8List.fromList([1, 2, 3]),
                        name: 'a.jpg',
                      ),
                    ]
                  : [
                      XFile.fromData(
                        Uint8List.fromList([4, 5, 6]),
                        name: 'b.jpg',
                      ),
                    ];
            },
          ),
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

        expect(vm.assets, hasLength(2));
      });
      test(
        'skips files exceeding the Cloudinary size limit and keeps the rest',
        () async {
          // XFile.fromData ignores the `name` parameter on IO (name is derived
          // from `path`), so we set `path` to make `.name` resolve to the
          // basename. `length:` overrides the stored size without forcing a
          // full 10 MiB allocation.
          final small = XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: '/tmp/small.jpg',
          );
          final oversized = XFile.fromData(
            Uint8List.fromList([1, 2, 3]),
            path: '/tmp/big.jpg',
            length: kCloudinaryMaxUploadBytes + 1,
          );
          final logger = MockLogger();
          final vm = buildViewModel(
            logger: logger,
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [small, oversized],
            ),
          );

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          expect(vm.assets, hasLength(1));
          expect(vm.assets.first.digest, sha1.convert([1, 2, 3]).toString());
          expect(vm.assets.first.file.path, '/tmp/small.jpg');
          expect(vm.addAssetSnapshot.completed, isTrue);
          expect(vm.addAssetSnapshot.hasFailure, isFalse);

          final result =
              vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
          expect(result.value.rejectedNames, ['big.jpg']);
          expect(result.value.rejectedForLimitCount, 0);
          expect(result.value.hasOversizedRejections, isTrue);
          expect(result.value.hasAssetLimitRejections, isFalse);
          expect(result.value.hasRejections, isTrue);
          expect(
            logger.eventsOfType<ContentSubmissionAssetSkippedTooLarge>(),
            hasLength(1),
          );
          expect(
            logger
                .eventsOfType<ContentSubmissionAssetSkippedTooLarge>()
                .single
                .rejectedNames,
            ['big.jpg'],
          );
        },
      );

      test(
        'reports no rejections when every selected file is within the limit',
        () async {
          final vm = buildViewModel(
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [
                XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'a.jpg'),
              ],
            ),
          );

          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          final result =
              vm.addAssetSnapshot.data! as Success<AssetSelectionOutcome>;
          expect(result.value.rejectedForLimitCount, 0);
          expect(result.value.hasOversizedRejections, isFalse);
          expect(result.value.hasAssetLimitRejections, isFalse);
          expect(result.value.hasRejections, isFalse);
          expect(result.value.rejectedNames, isEmpty);
        },
      );

      test('picker cancellation keeps the new form clean', () async {
        final vm = buildViewModel();
        addTearDown(vm.dispose);
        final identity = vm.state.clientSubmissionId;
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(vm.assets, isEmpty);
        expect(vm.hasUnsavedChanges, isFalse);
        expect(vm.state.clientSubmissionId, identity);
      });
    });

    group('removeAssetAt', () {
      test(
        'rejects negative and upper-bound indexes without removal',
        () async {
          final vm = buildViewModel(
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [
                XFile.fromData(
                  Uint8List.fromList([1, 2, 3]),
                  name: 'asset.jpg',
                ),
              ],
            ),
          );
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          final asset = vm.assets.single;

          await requestAndWait(
            () => vm.requestRemoveAssetAt(-1),
            () => vm.isRemovingAsset,
          );

          expect(vm.removeAssetAtSnapshot.hasFailure, isTrue);
          expect(
            (vm.removeAssetAtSnapshot.data! as Error<void>).error.toString(),
            contains('RangeError'),
          );

          await requestAndWait(
            () => vm.requestRemoveAssetAt(1),
            () => vm.isRemovingAsset,
          );

          expect(vm.removeAssetAtSnapshot.hasFailure, isTrue);
          expect(
            (vm.removeAssetAtSnapshot.data! as Error<void>).error.toString(),
            contains('RangeError'),
          );
          expect(vm.assets, [asset]);
        },
      );

      test('removes the file at the specified index', () async {
        var callCount = 0;
        final vm = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async {
              callCount++;
              return callCount == 1
                  ? [
                      XFile.fromData(
                        Uint8List.fromList([1, 2, 3]),
                        name: 'a.jpg',
                      ),
                    ]
                  : [
                      XFile.fromData(
                        Uint8List.fromList([4, 5, 6]),
                        name: 'b.jpg',
                      ),
                    ];
            },
          ),
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        final nameAtIndex1 = vm.assets[1].file.name;

        await requestAndWait(
          () => vm.requestRemoveAssetAt(0),
          () => vm.isRemovingAsset,
        );

        expect(vm.assets, hasLength(1));
        expect(vm.assets.first.file.name, nameAtIndex1);
        expect(vm.removeAssetAtSnapshot.completed, isTrue);
      });

      test('allows a removed file to be added again', () async {
        final bytes = Uint8List.fromList([1, 2, 3]);
        final vm = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [
              XFile.fromData(bytes, name: 'a.jpg'),
            ],
          ),
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(vm.assets, hasLength(1));

        await requestAndWait(
          () => vm.requestRemoveAssetAt(0),
          () => vm.isRemovingAsset,
        );
        expect(vm.assets, isEmpty);

        // Same content must now be accepted because the digest was removed.
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(vm.assets, hasLength(1));
      });

      test(
        'a deferred removal behind intake targets the captured digest',
        () async {
          final original = _photo(1);
          final next = _GatedPhoto(2);
          var calls = 0;
          final owner = _buildInMemory(
            picker: FakeImagePicker(
              onPickMultipleMedia: () async =>
                  ++calls == 1 ? [original] : [next],
            ),
          );
          await requestAndWait(
            owner.requestAddAsset,
            () => owner.isAddingAsset,
          );
          final digest = owner.assets.single.digest;
          expect(owner.requestAddAsset(), isTrue);
          await next.entered.future;
          expect(owner.requestRemoveAssetAt(0), isTrue);
          expect(owner.assets.single.digest, digest);
          next.release.complete();
          await _settle(() => owner.isAddingAsset || owner.isRemovingAsset);
          expect(owner.removeAssetAtSnapshot.completed, isTrue);
          expect(owner.assets.single.file, same(next));
          expect(owner.assets.single.digest, isNot(digest));
        },
      );

      test('queued removal has no authority after the form rotates', () async {
        final gated = _GatedPhoto(2);
        final first = _photo(1);
        final vm = buildViewModel(
          restoredFields: ContentSubmissionFormData(
            boundIdentity: 'lost-owner',
          ),
          restoredAssets: [(file: first, digest: 'first')],
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [gated],
          ),
        );
        addTearDown(vm.dispose);
        final prior = vm.state.clientSubmissionId;
        expect(vm.requestAddAsset(), isTrue);
        await gated.entered.future;
        expect(vm.requestRemoveAssetAt(0), isTrue);
        vm.discardUnavailableForm();
        gated.release.complete();
        await _settle(() => vm.isAddingAsset || vm.isRemovingAsset);
        expect(vm.state.clientSubmissionId, isNot(prior));
        expect(vm.assets, isEmpty);
      });
    });

    group('disposal', () {
      test('does not start any user operation after disposal', () async {
        final picker = FakeImagePicker();
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          imagePicker: picker,
          contentSubmissionRepository: repository,
        );
        final identity = vm.state.clientSubmissionId;
        vm.dispose();
        expect(vm.requestAddAsset(), isFalse);
        expect(vm.requestRemoveAssetAt(0), isFalse);
        expect(vm.requestSubmit(), isFalse);
        await settleContentSubmissionTurns();
        expect(vm.state.clientSubmissionId, identity);
        expect(picker.pickMultipleMediaLimits, isEmpty);
        expect(repository.submitCallCount, 0);
      });

      test(
        'does not publish a picker result received after disposal',
        () async {
          final pendingPicker = Completer<List<XFile>>();
          final imagePicker = FakeImagePicker(
            onPickMultipleMedia: () => pendingPicker.future,
          );
          final vm = buildViewModel(imagePicker: imagePicker);

          var notifications = 0;
          vm.addListener(() => notifications++);

          final add = requestAndWait(
            vm.requestAddAsset,
            () => vm.isAddingAsset,
          );
          while (imagePicker.pickMultipleMediaLimits.isEmpty) {
            await Future<void>.delayed(Duration.zero);
          }
          notifications = 0;
          vm.dispose();
          pendingPicker.complete([
            XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'late.jpg'),
          ]);
          await add;
          await settleContentSubmissionTurns();

          expect(vm.assets, isEmpty);
          expect(notifications, 0);
        },
      );

      test(
        'does not publish a file whose read finishes after disposition',
        () async {
          final photo = _GatedPhoto(1);
          final vm = buildViewModel(
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [photo],
            ),
          );
          expect(vm.requestAddAsset(), isTrue);
          await photo.entered.future;
          final snapshot = vm.addAssetSnapshot;
          vm.dispose();
          photo.release.complete();
          await settleContentSubmissionTurns();
          expect(vm.addAssetSnapshot, same(snapshot));
          expect(vm.assets, isEmpty);
        },
      );
    });

    test(
      'an ordinary Android pick does not read the interrupted cache',
      () async {
        final current = _photo(1);
        var cacheReads = 0;
        final picker = FakeImagePicker(
          onPickMultipleMedia: () async => [current],
          onRetrieveLostData: () async {
            cacheReads++;
            return LostDataResponse(file: _photo(2));
          },
        );
        final vm = buildViewModel(imagePicker: picker);
        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        expect(vm.assets.single.file, same(current));
        expect(cacheReads, 0);
      },
    );

    group('form state field isolation', () {
      test('setting one field preserves all previously set fields', () {
        final vm = buildViewModel()
          ..setCategory(ContentCategory.history)
          ..setCity('Rome')
          ..setName('Colosseum');
        const descriptionDelta = <Map<String, dynamic>>[
          <String, dynamic>{'insert': 'Ancient arena\n'},
        ];
        vm
          ..setDescription(
            description: 'Ancient arena',
            descriptionDelta: descriptionDelta,
          )
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');

        expect(vm.state.category, ContentCategory.history);
        expect(vm.state.city, 'Rome');
        expect(vm.state.name, 'Colosseum');
        expect(vm.state.description, 'Ancient arena');
        expect(vm.state.descriptionDelta, descriptionDelta);
        expect(vm.state.userEmail, 'jane@example.com');
        expect(vm.state.userName, 'Jane');
      });

      test('sets description projections atomically', () {
        final vm = buildViewModel();
        const descriptionDelta = <Map<String, dynamic>>[
          <String, dynamic>{'insert': 'Descrizione\n'},
        ];

        vm
          ..setCity('Isernia')
          ..setDescription(
            description: 'Descrizione',
            descriptionDelta: descriptionDelta,
          );

        expect(vm.state.city, 'Isernia');
        expect(vm.state.description, 'Descrizione');
        expect(vm.state.descriptionDelta, descriptionDelta);
      });

      test('setting a field does not clear previously set date fields', () {
        final vm = buildViewModel()
          ..setStartCalendarDate(EventCalendarDate(2026, 7, 25))
          ..setStartClockTime(EventClockTime(10, 30))
          ..setEndCalendarDate(EventCalendarDate(2026, 7, 26))
          ..setCity('Campobasso');

        expect(vm.startCalendarDate, EventCalendarDate(2026, 7, 25));
        expect(vm.endCalendarDate, EventCalendarDate(2026, 7, 26));
        expect(vm.state.city, 'Campobasso');
      });

      test('setting date fields does not clear previously set text fields', () {
        final vm = buildViewModel()
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setDescription(
            description: 'Ancient arena',
            descriptionDelta: const <Map<String, dynamic>>[
              <String, dynamic>{'insert': 'Ancient arena\n'},
            ],
          )
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane')
          ..setStartCalendarDate(EventCalendarDate(2026, 7, 25))
          ..setStartClockTime(EventClockTime(10, 30))
          ..setEndCalendarDate(EventCalendarDate(2026, 7, 26));

        expect(vm.startCalendarDate, EventCalendarDate(2026, 7, 25));
        expect(vm.endCalendarDate, EventCalendarDate(2026, 7, 26));
        expect(vm.state.city, 'Rome');
        expect(vm.state.name, 'Colosseum');
        expect(vm.state.description, 'Ancient arena');
        expect(vm.state.userEmail, 'jane@example.com');
        expect(vm.state.userName, 'Jane');
      });

      test('clearing one field to null preserves other fields', () {
        final vm = buildViewModel()
          ..setCategory(ContentCategory.history)
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setCategory(null);

        expect(vm.state.category, isNull);
        expect(vm.state.city, 'Rome');
        expect(vm.state.name, 'Colosseum');
      });

      test('seeding the form retains an enabled incomplete event', () {
        final original = buildViewModel()..setEventEnabled(enabled: true);
        addTearDown(original.dispose);
        final restored = buildViewModel(restoredFields: original.state);
        addTearDown(restored.dispose);
        expect(restored.isEvent, isTrue);
        expect(restored.startCalendarDate, isNull);
        expect(restored.state, original.state);
      });

      test('repairs end day when a start edit overtakes it', () {
        final vm = buildViewModel()
          ..setStartCalendarDate(EventCalendarDate(2026, 7, 25))
          ..setStartClockTime(EventClockTime(10, 30))
          ..setEndCalendarDate(EventCalendarDate(2026, 7, 26))
          ..setStartCalendarDate(EventCalendarDate(2026, 7, 27));

        expect(vm.startCalendarDate, EventCalendarDate(2026, 7, 27));
        expect(vm.endCalendarDate, EventCalendarDate(2026, 7, 27));
      });

      test('clearing description clears both projections', () {
        final vm = buildViewModel()
          ..setDescription(
            description: 'Descrizione',
            descriptionDelta: const <Map<String, dynamic>>[
              <String, dynamic>{'insert': 'Descrizione\n'},
            ],
          )
          ..setDescription(description: null, descriptionDelta: null);

        expect(vm.state.description, isNull);
        expect(vm.state.descriptionDelta, isNull);
      });
    });

    group('in-memory dirty state', () {
      test('starts clean and becomes clean again after reversing edits', () {
        final vm = buildViewModel();
        addTearDown(vm.dispose);
        expect(vm.hasUnsavedChanges, isFalse);
        vm.setName('Local');
        expect(vm.hasUnsavedChanges, isTrue);
        vm.setName(null);
        expect(vm.hasUnsavedChanges, isFalse);
      });

      test(
        'dirty state includes both field changes and image selection',
        () async {
          final vm = buildViewModel(
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [_photo(1)],
            ),
          );
          addTearDown(vm.dispose);
          vm.setCity('Isernia');
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          vm.setCity(null);
          expect(vm.hasUnsavedChanges, isTrue);
          vm.setName('Edited');
          await requestAndWait(
            () => vm.requestRemoveAssetAt(0),
            () => vm.isRemovingAsset,
          );
          expect(vm.hasUnsavedChanges, isTrue);
          vm.setName(null);
          expect(vm.hasUnsavedChanges, isFalse);
        },
      );

      test('a no-op setter preserves derived dirty state without a save', () {
        final vm = buildViewModel()..setCity(null);

        expect(vm.hasUnsavedChanges, isFalse);

        vm
          ..setCity('Rome')
          ..setCity('Rome');
        expect(vm.hasUnsavedChanges, isTrue);
      });

      test(
        'an empty qualified state preserves its identity and stays clean',
        () {
          final state = ContentSubmissionFormData();
          final vm = buildViewModel(restoredFields: state);
          addTearDown(vm.dispose);
          expect(vm.state.clientSubmissionId, state.clientSubmissionId);
          expect(vm.hasUnsavedChanges, isFalse);
        },
      );
    });

    group('submit', () {
      for (final failure in [
        'rejection',
        'malformed acknowledgement',
        'transport',
      ]) {
        test(
          'zero-asset $failure preserves identity until backend replay',
          () async {
            final httpClient = RecordingSupabaseFunctionsHttpClient();
            if (failure == 'transport') {
              httpClient.error = const SocketException('response lost');
            } else {
              httpClient.queueJson(
                failure == 'rejection'
                    ? {'code': 'RATE_LIMIT_EXCEEDED', 'message': 'Rejected'}
                    : {'submission_id': 0},
                status: failure == 'rejection' ? 429 : 200,
              );
            }
            final client = SupabaseClient(
              'https://test-project.supabase.co',
              'test-key',
              httpClient: httpClient,
              authOptions: const AuthClientOptions(autoRefreshToken: false),
            );
            addTearDown(client.dispose);
            final guest = makeAuthSession(
              makeAuthUser(id: 'test-guest', isAnonymous: true),
            );
            await client.auth.setInitialSession(jsonEncode(guest.toJson()));
            final log = MockLogger();
            final repository = ContentSubmissionRepositoryImpl(
              logger: log,
              supabaseClient: client,
              cloudinaryUploadClient: FakeCloudinaryUploadClient(),
            );
            final vm =
                buildViewModel(
                    contentSubmissionRepository: repository,
                    logger: log,
                  )
                  ..setCity('Rome')
                  ..setName('Colosseum')
                  ..setUserEmail('jane@example.com')
                  ..setUserName('Jane');
            addTearDown(vm.dispose);
            final identity = vm.state.clientSubmissionId;
            await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
            expect(vm.submitSnapshot.hasFailure, isTrue);
            expect(vm.state.clientSubmissionId, identity);
            expect(
              log.eventsOfType<ContentSubmissionUploadFailed>().single.outcome,
              failure == 'rejection'
                  ? AssociationOutcome.rejected
                  : AssociationOutcome.unconfirmed,
            );
            expect(log.eventsOfType<ContentSubmissionConfirmed>(), isEmpty);
            expect(
              log.eventsOfType<ContentSubmissionReplayAcknowledged>(),
              isEmpty,
            );
            expect(commandLogger.calls, isEmpty);

            httpClient
              ..error = null
              ..queueJson({'submission_id': 9, 'replayed': true});
            await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
            expect(vm.submitSnapshot.completed, isTrue);
            expect(vm.state.clientSubmissionId, isNot(identity));
            expect(httpClient.requests, hasLength(2));
            for (final request in httpClient.requests) {
              final body = request.body! as Map;
              expect(body['client_submission_id'], identity);
              expect(body['assets'], isEmpty);
              // The retry stays under the identity the attempt was bound to.
              expect(
                request.headers['authorization'],
                'Bearer ${guest.accessToken}',
              );
            }
            expect(
              log.eventsOfType<ContentSubmissionUploadFailed>(),
              hasLength(1),
            );
            expect(
              log.eventsOfType<ContentSubmissionReplayAcknowledged>(),
              hasLength(1),
            );
            expect(log.eventsOfType<ContentSubmissionConfirmed>(), isEmpty);
            expect(commandLogger.calls, isEmpty);
          },
        );
      }

      test(
        'derives immediate retry as false for idle, running, and success',
        () async {
          final repository = ControllableSubmissionRepository();
          final vm = buildViewModel(contentSubmissionRepository: repository)
            ..setCity('Rome')
            ..setName('Colosseum')
            ..setUserEmail('jane@example.com')
            ..setUserName('Jane');

          final submission = requestAndWait(
            vm.requestSubmit,
            () => vm.isSubmitting,
          );
          while (repository.submitCallCount == 0) {
            await Future<void>.delayed(Duration.zero);
          }

          expect(vm.isSubmitting, isTrue);

          repository.completeSubmission(const Result.success(null));
          await submission;

          expect(vm.submitSnapshot.completed, isTrue);
        },
      );

      test(
        'derives immediate retry as false for local submit failures',
        () async {
          final eligibility = buildViewModel();

          await requestAndWait(
            eligibility.requestSubmit,
            () => eligibility.isSubmitting,
          );

          expect(eligibility.submitSnapshot.hasFailure, isTrue);
        },
      );

      test(
        'derives immediate retry as false for upload terminal failures',
        () async {
          final repository = FakeContentSubmissionRepository(
            uploadImageTaskResults: <ImageUploadTask>[
              FakeImageUploadTask.completed(
                Result.error(TestException('preparation failed')),
              ),
              FakeImageUploadTask.completed(
                Result.error(TestException('direct upload failed')),
              ),
            ],
          );
          final vm =
              buildViewModel(
                  contentSubmissionRepository: repository,
                  imagePicker: FakeImagePicker(
                    onPickMultipleMedia: () async => <XFile>[
                      XFile.fromData(
                        Uint8List.fromList(<int>[1]),
                        name: 'a.jpg',
                      ),
                    ],
                  ),
                )
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setUserEmail('jane@example.com')
                ..setUserName('Jane');
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(repository.submitCallCount, 0);
        },
      );

      for (final failure in <({String name, Exception error})>[
        (name: 'final submit error', error: TestException('submit failed')),
        (
          name: 'malformed acknowledgement',
          error: const FormatException('malformed acknowledgement'),
        ),
        (
          name: 'final submit timeout',
          error: TimeoutException('final submit timed out'),
        ),
        (
          name: 'final submit socket error',
          error: const SocketException('final submit transport failed'),
        ),
        (name: 'unknown error', error: TestException('unknown failure')),
      ]) {
        test('derives immediate retry as false for ${failure.name}', () async {
          final vm =
              buildViewModel(
                  contentSubmissionRepository: FakeContentSubmissionRepository(
                    submitResult: Result.error(failure.error),
                  ),
                )
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setUserEmail('jane@example.com')
                ..setUserName('Jane');

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
        });
      }

      test(
        'blocks enabled incomplete events before any upload begins',
        () async {
          final submissionRepository = FakeContentSubmissionRepository();
          final vm =
              buildViewModel(contentSubmissionRepository: submissionRepository)
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setUserEmail('jane@example.com')
                ..setUserName('Jane')
                ..setEventEnabled(enabled: true)
                ..setStartCalendarDate(EventCalendarDate(2026, 7, 25));

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(submissionRepository.submitCalled, isFalse);
          expect(submissionRepository.uploadedImages, isEmpty);
        },
      );

      test('rejects DST-gap edits without replacing the valid event draft', () {
        final vm = buildViewModel()
          ..setStartCalendarDate(EventCalendarDate(2025, 3, 30))
          ..setStartClockTime(EventClockTime(1, 30));
        final prior = vm.state.eventDates;
        var notifications = 0;
        vm
          ..addListener(() => notifications++)
          ..setStartClockTime(EventClockTime(2, 30));

        expect(vm.state.eventDates, prior);
        expect(vm.eventTimeIssue, EventTimeIssue.nonexistentLocalTime);
        expect(notifications, 1);
      });

      test(
        'rejects DST-overlap edits without replacing the valid event draft',
        () {
          final vm = buildViewModel()
            ..setStartCalendarDate(EventCalendarDate(2025, 10, 26))
            ..setStartClockTime(EventClockTime(1, 30));
          final prior = vm.state.eventDates;

          vm.setStartClockTime(EventClockTime(2, 30));

          expect(vm.state.eventDates, prior);
          expect(vm.eventTimeIssue, EventTimeIssue.ambiguousLocalTime);
        },
      );

      test('blocks upload while a live DST issue remains', () async {
        final submissionRepository = FakeContentSubmissionRepository();
        final vm =
            buildViewModel(contentSubmissionRepository: submissionRepository)
              ..setCity('Rome')
              ..setName('Colosseum')
              ..setUserEmail('jane@example.com')
              ..setUserName('Jane')
              ..setStartCalendarDate(EventCalendarDate(2025, 3, 30))
              ..setStartClockTime(EventClockTime(1, 30))
              ..setStartClockTime(EventClockTime(2, 30));

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.eventTimeIssue, EventTimeIssue.nonexistentLocalTime);
        expect(submissionRepository.submitCalled, isFalse);
        expect(submissionRepository.uploadedImages, isEmpty);
      });

      test(
        'fails without calling upload when all required fields are missing',
        () async {
          final submissionRepository = FakeContentSubmissionRepository();
          final vm = buildViewModel(
            contentSubmissionRepository: submissionRepository,
          );

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.completed, isFalse);
          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(submissionRepository.submitCalled, isFalse);

          final result = vm.submitSnapshot.data;
          expect(result, isA<Error<void>>());
          final error = (result! as Error<void>).error;
          expect(error.toString(), contains('city'));
          expect(error.toString(), contains('name'));
          expect(error.toString(), contains('userEmail'));
          expect(error.toString(), contains('userName'));
        },
      );

      test(
        'reports only the specific missing field when one is left null',
        () async {
          final submissionRepository = FakeContentSubmissionRepository();
          final vm =
              buildViewModel(contentSubmissionRepository: submissionRepository)
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setUserEmail('jane@example.com');
          // userName intentionally left null

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(submissionRepository.submitCalled, isFalse);

          final error = (vm.submitSnapshot.data! as Error<void>).error;
          expect(error.toString(), contains('userName'));
          expect(error.toString(), isNot(contains('city')));
          expect(error.toString(), isNot(contains('name')));
          expect(error.toString(), isNot(contains('userEmail')));
        },
      );

      test('calls upload when all required fields are present', () async {
        final submissionRepository = FakeContentSubmissionRepository();
        final vm =
            buildViewModel(contentSubmissionRepository: submissionRepository)
              ..setCity('Rome')
              ..setName('Colosseum');
        const descriptionDelta = <Map<String, dynamic>>[
          <String, dynamic>{'insert': 'Ancient arena\n'},
        ];
        vm
          ..setDescription(
            description: 'Ancient arena',
            descriptionDelta: descriptionDelta,
          )
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.submitSnapshot.completed, isTrue);
        expect(vm.submitSnapshot.hasFailure, isFalse);
        expect(submissionRepository.submitCalled, isTrue);
        expect(
          submissionRepository.submittedContentSubmissions.last.description,
          'Ancient arena',
        );
        expect(
          submissionRepository
              .submittedContentSubmissions
              .last
              .descriptionDelta,
          descriptionDelta,
        );
      });

      test('fields captured at admission survive a later live edit', () async {
        final f = await ContentSubmissionCommandFixture.ready();
        addTearDown(f.vm.dispose);
        final intent = f.vm.reserveSubmit()!;
        f.vm.setCity('Isernia');
        f.vm.setName('New name');
        expect(f.vm.commitSubmit(intent), isTrue);
        await _settle(() => f.vm.isSubmitting);
        expect(f.repository.submittedContentSubmissions.single.city, 'Rome');
        expect(f.repository.submittedContentSubmissions.single.name, 'D0');
        expect(f.vm.state.city, 'Isernia');
        expect(f.vm.state.name, 'New name');
        expect(f.vm.submitSnapshot.domainError, same(f.remoteFailure));
      });

      test(
        'uses captured ordered assets and payload after a Cloudinary gap',
        () async {
          final uploadTask = FakeImageUploadTask.pending();
          final submissions = FakeContentSubmissionRepository(
            submitResult: Result.error(Exception('remote failure')),
            uploadImageTaskResult: uploadTask,
          );
          final vm =
              buildViewModel(
                  contentSubmissionRepository: submissions,
                  imagePicker: FakeImagePicker(
                    onPickMultipleMedia: () async => <XFile>[
                      XFile.fromData(
                        Uint8List.fromList(<int>[1, 2, 3]),
                        name: 'captured.jpg',
                      ),
                    ],
                  ),
                )
                ..setCategory(ContentCategory.history)
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setDescription(
                  description: 'Captured description',
                  descriptionDelta: const <Map<String, dynamic>>[
                    <String, dynamic>{'insert': 'Captured description\n'},
                  ],
                )
                ..setUserEmail('jane@example.com')
                ..setUserName('Jane');
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          final identity = vm.state.clientSubmissionId;

          final submit = requestAndWait(
            vm.requestSubmit,
            () => vm.isSubmitting,
          );
          while (submissions.uploadedImages.isEmpty) {
            await Future<void>.delayed(Duration.zero);
          }
          vm
            ..setCity('Isernia')
            ..setName('Castello')
            ..setUserEmail('other@example.com')
            ..setUserName('Other');
          await requestAndWait(
            () => vm.requestRemoveAssetAt(0),
            () => vm.isRemovingAsset,
          );
          uploadTask.complete(
            const Result.success(
              SubmissionAsset(
                secureUrl: 'https://assets.example/captured.jpg',
                width: 1,
                height: 1,
              ),
            ),
          );
          await submit;

          expect(submissions.submittedClientSubmissionIds, [identity]);
          final captured = submissions.submittedContentSubmissions.single;
          expect(captured.category, ContentCategory.history);
          expect(captured.city, 'Rome');
          expect(captured.name, 'Colosseum');
          expect(captured.description, 'Captured description');
          expect(captured.descriptionDelta, const <Map<String, dynamic>>[
            <String, dynamic>{'insert': 'Captured description\n'},
          ]);
          expect(captured.userEmail, 'jane@example.com');
          expect(captured.userName, 'Jane');
          expect(
            submissions.submittedSubmissionAssets.single.single.secureUrl,
            'https://assets.example/captured.jpg',
          );
          expect(vm.assets, isEmpty);
          expect(vm.state.city, 'Isernia');
          expect(vm.state.clientSubmissionId, identity);
          expect(vm.hasUnsavedChanges, isTrue);
        },
      );

      test(
        'pending upload rejects a second submit and allows retry after failure',
        () async {
          final uploadTask = FakeImageUploadTask.pending();
          final repository = FakeContentSubmissionRepository(
            uploadImageTaskResult: uploadTask,
          );
          final vm =
              buildViewModel(
                  contentSubmissionRepository: repository,
                  imagePicker: FakeImagePicker(
                    onPickMultipleMedia: () async => [
                      XFile.fromData(Uint8List.fromList([1]), name: 'a.jpg'),
                    ],
                  ),
                )
                ..setCity('Rome')
                ..setName('Colosseum')
                ..setUserEmail('jane@example.com')
                ..setUserName('Jane');
          await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
          final identity = vm.state.clientSubmissionId;

          final submission = requestAndWait(
            vm.requestSubmit,
            () => vm.isSubmitting,
          );
          while (repository.uploadedImages.isEmpty) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(vm.requestSubmit(), isFalse);

          expect(vm.state.clientSubmissionId, identity);
          uploadTask.complete(Result.error(Exception('Cloudinary failed')));
          await submission;

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(repository.submitCallCount, 0);
          expect(vm.reserveSubmit(), isNotNull);
          expect(vm.state.clientSubmissionId, identity);
        },
      );

      test(
        'a pending final request rejects a second submit until it fails',
        () async {
          final repository = ControllableSubmissionRepository();
          final vm = buildViewModel(contentSubmissionRepository: repository)
            ..setCity('Rome')
            ..setName('Colosseum')
            ..setUserEmail('jane@example.com')
            ..setUserName('Jane');
          final identity = vm.state.clientSubmissionId;

          final submission = requestAndWait(
            vm.requestSubmit,
            () => vm.isSubmitting,
          );
          while (repository.submitCallCount == 0) {
            await Future<void>.delayed(Duration.zero);
          }
          expect(vm.requestSubmit(), isFalse);

          expect(vm.state.clientSubmissionId, identity);
          repository.completeSubmission(
            Result.error(Exception('submit failed')),
          );
          await submission;

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(repository.submittedClientSubmissionIds, [identity]);
          expect(vm.reserveSubmit(), isNotNull);
        },
      );

      test('pending handoff reserves submit until cancelled', () {
        final vm = buildViewModel(restoredFields: makeSubmittableFormData());
        addTearDown(vm.dispose);
        final intent = vm.reserveSubmit()!;
        expect(vm.requestSubmit(), isFalse);
        vm.cancelSubmit(intent);
        expect(vm.submitSnapshot.idle, isTrue);
        expect(vm.reserveSubmit(), isNotNull);
      });

      test(
        'releases ownership when Cloudinary throws an Exception or Error',
        () async {
          final originalOnError = FlutterError.onError;
          FlutterError.onError = (_) {};
          addTearDown(() => FlutterError.onError = originalOnError);

          for (final error in <Object>[
            Exception('unexpected exception'),
            StateError('unexpected error'),
          ]) {
            final repository = FakeContentSubmissionRepository(
              uploadImageTaskResult: FakeImageUploadTask.throwing(error),
            );
            final vm =
                buildViewModel(
                    contentSubmissionRepository: repository,
                    imagePicker: FakeImagePicker(
                      onPickMultipleMedia: () async => [
                        XFile.fromData(Uint8List.fromList([1]), name: 'a.jpg'),
                      ],
                    ),
                  )
                  ..setCity('Rome')
                  ..setName('Colosseum')
                  ..setUserEmail('jane@example.com')
                  ..setUserName('Jane');
            await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
            final identity = vm.state.clientSubmissionId;

            await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

            expect(vm.submitSnapshot.hasFailure, isTrue);
            expect(vm.state.clientSubmissionId, identity);
            final retry = vm.reserveSubmit();
            expect(retry, isNotNull);
            vm.cancelSubmit(retry!);
            expect(vm.state.clientSubmissionId, identity);
          }
        },
      );

      test('releases ownership when final submit throws an Object', () async {
        final originalOnError = FlutterError.onError;
        FlutterError.onError = (_) {};
        addTearDown(() => FlutterError.onError = originalOnError);
        final repository = FakeContentSubmissionRepository(
          submitThrownError: Object(),
        );
        final vm = buildViewModel(contentSubmissionRepository: repository)
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');
        final state = vm.state;
        final identity = state.clientSubmissionId;

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.submitSnapshot.hasFailure, isTrue);
        expect(repository.submitCallCount, 1);
        expect(vm.state, state.copyWith(boundIdentity: 'test-guest'));
        expect(vm.state.clientSubmissionId, identity);
        expect(vm.assets, isEmpty);

        final retry = vm.reserveSubmit();
        expect(retry, isNotNull);
        vm.cancelSubmit(retry!);

        expect(vm.state.clientSubmissionId, identity);
      });

      test('retires exactly the acknowledged session after rejecting a '
          'concurrent submit', () async {
        final repository = ControllableSubmissionRepository();
        final vm = buildViewModel(contentSubmissionRepository: repository)
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');
        final identity = vm.state.clientSubmissionId;

        final submission = requestAndWait(
          vm.requestSubmit,
          () => vm.isSubmitting,
        );
        while (repository.submitCallCount == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(vm.requestSubmit(), isFalse);
        repository.completeSubmission(const Result.success(null));
        await submission;

        expect(vm.submitSnapshot.completed, isTrue);
        expect(vm.state.clientSubmissionId, isNot(identity));
      });

      test('retires same-session B after A is acknowledged without copying B '
          'into the fresh session', () async {
        final repository = ControllableSubmissionRepository();
        final vm = buildViewModel(contentSubmissionRepository: repository)
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');
        final identity = vm.state.clientSubmissionId;

        final submission = requestAndWait(
          vm.requestSubmit,
          () => vm.isSubmitting,
        );
        while (repository.submitCallCount == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        vm
          ..setCity('Isernia')
          ..setName('Castello')
          ..setUserEmail('other@example.com')
          ..setUserName('Other');
        repository.completeSubmission(const Result.success(null));
        await submission;

        expect(repository.submittedClientSubmissionIds, [identity]);
        expect(repository.submittedContentSubmissions.single.city, 'Rome');
        expect(vm.submitSnapshot.completed, isTrue);
        expect(vm.state.clientSubmissionId, isNot(identity));
        expect(vm.state.city, isNull);
        expect(vm.state.name, isNull);
        expect(vm.state.userEmail, isNull);
        expect(vm.state.userName, isNull);
        expect(vm.hasUnsavedChanges, isFalse);
      });

      test('keeps ordered live sources across partial upload and final-submit '
          'retries', () async {
        final temporaryDirectory = await Directory.systemTemp.createTemp(
          'content-submission-retry-source-test-',
        );
        addTearDown(() => temporaryDirectory.delete(recursive: true));
        final firstBytes = <int>[7, 8, 9];
        final secondBytes = <int>[4, 5, 6];
        final firstSource = File(
          '${temporaryDirectory.path}/first-picker-source.jpg',
        )..writeAsBytesSync(firstBytes);
        final secondSource = File(
          '${temporaryDirectory.path}/second-picker-source.jpg',
        )..writeAsBytesSync(secondBytes);
        final submissionRepository = FakeContentSubmissionRepository(
          submitResult: Result.error(Exception('submission failed')),
          uploadImageTaskResults: [
            FakeImageUploadTask.completed(
              Result.error(Exception('first cloudinary failure')),
            ),
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(secureUrl: 'first', width: 1, height: 1),
              ),
            ),
            FakeImageUploadTask.completed(
              Result.error(Exception('cloudinary failed')),
            ),
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(secureUrl: 'first', width: 1, height: 1),
              ),
            ),
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(secureUrl: 'second', width: 1, height: 1),
              ),
            ),
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(secureUrl: 'first', width: 1, height: 1),
              ),
            ),
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(secureUrl: 'second', width: 1, height: 1),
              ),
            ),
          ],
        );
        final vm =
            buildViewModel(
                contentSubmissionRepository: submissionRepository,
                imagePicker: FakeImagePicker(
                  onPickMultipleMedia: () async => [
                    XFile(firstSource.path),
                    XFile(secondSource.path),
                  ],
                ),
              )
              ..setCity('Rome')
              ..setName('Colosseum')
              ..setUserEmail('jane@example.com')
              ..setUserName('Jane');

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        final submittedIdentity = vm.state.clientSubmissionId;
        final selectedPaths = vm.assets
            .map((asset) => asset.file.path)
            .toList();
        expect(selectedPaths, hasLength(2));

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
        expect(vm.submitSnapshot.hasFailure, isTrue);
        expect(submissionRepository.submitCalled, isFalse);
        expect(vm.state.clientSubmissionId, submittedIdentity);
        expect(submissionRepository.uploadedImages.map((file) => file.path), [
          selectedPaths.first,
        ]);
        expect(
          await Future.wait(
            submissionRepository.uploadedImages.map(
              (file) => file.readAsBytes(),
            ),
          ),
          [firstBytes],
        );
        expect(vm.assets.map((asset) => asset.file.path), selectedPaths);

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
        expect(vm.submitSnapshot.hasFailure, isTrue);
        expect(submissionRepository.submitCalled, isFalse);
        expect(vm.state.clientSubmissionId, submittedIdentity);
        expect(vm.assets.map((asset) => asset.file.path), selectedPaths);
        expect(
          await Future.wait(
            selectedPaths.map((path) => File(path).readAsBytes()),
          ),
          [firstBytes, secondBytes],
        );

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
        expect(vm.submitSnapshot.hasFailure, isTrue);
        expect(submissionRepository.submitCalled, isTrue);
        expect(submissionRepository.submitCallCount, 1);
        expect(submissionRepository.submittedClientSubmissionIds, [
          submittedIdentity,
        ]);
        expect(vm.assets.map((asset) => asset.file.path), selectedPaths);

        submissionRepository.submitResult = const Result.success(null);
        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.submitSnapshot.completed, isTrue);
        expect(submissionRepository.submitCallCount, 2);
        expect(submissionRepository.submittedClientSubmissionIds, [
          submittedIdentity,
          submittedIdentity,
        ]);
        expect(
          submissionRepository.submittedSubmissionAssets.last.map(
            (asset) => asset.secureUrl,
          ),
          ['first', 'second'],
        );
        expect(submissionRepository.uploadedImages.map((file) => file.path), [
          selectedPaths.first,
          ...selectedPaths,
          ...selectedPaths,
          ...selectedPaths,
        ]);
      });

      test(
        'retains description projections after a failed submission',
        () async {
          final submissionRepository = FakeContentSubmissionRepository(
            submitResult: Result.error(Exception('upload failed')),
          );
          final vm = buildViewModel(
            contentSubmissionRepository: submissionRepository,
          );
          const descriptionDelta = <Map<String, dynamic>>[
            <String, dynamic>{'insert': 'Da ritentare\n'},
          ];

          vm
            ..setCity('Rome')
            ..setName('Colosseum')
            ..setDescription(
              description: 'Da ritentare',
              descriptionDelta: descriptionDelta,
            )
            ..setUserEmail('jane@example.com')
            ..setUserName('Jane');

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(vm.state.description, 'Da ritentare');
          expect(vm.state.descriptionDelta, descriptionDelta);
        },
      );
    });

    group('guest identity binding', () {
      test('model and mapper keep the binding', () {
        final bound = makeSubmittableFormData(boundIdentity: 'guest-a');
        expect(bound, isNot(makeSubmittableFormData()));
        expect(bound.copyWith(), bound);
        expect(
          makeSubmittableFormData().copyWith(boundIdentity: 'guest-a'),
          bound,
        );
        expect(bound.toString(), isNot(contains('guest-a')));
      });

      test('bound form with a lost identity never signs in or sends', () async {
        final guest = FakeGuestIdentityRepository();
        final drafts = makeSubmittableFormData(boundIdentity: 'guest-a');
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          restoredFields: drafts,
          contentSubmissionRepository: repository,
          guestIdentityRepository: guest,
        );
        addTearDown(vm.dispose);

        expect(vm.boundIdentityUnavailable, isTrue);

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.submitSnapshot.hasFailure, isTrue);
        expect(guest.signInCalls, 0);
        expect(guest.requestedBindings, ['guest-a']);
        expect(repository.submitCallCount, 0);
      });

      test(
        'sign-in failure sends nothing and leaves the draft unbound',
        () async {
          final guest = FakeGuestIdentityRepository(
            signInResult: Result.error(Exception('refused')),
          );
          final drafts = makeSubmittableFormData();
          final repository = FakeContentSubmissionRepository();
          final vm = buildViewModel(
            restoredFields: drafts,
            contentSubmissionRepository: repository,
            guestIdentityRepository: guest,
          );
          addTearDown(vm.dispose);

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(guest.signInCalls, 1);
          expect(repository.submitCallCount, 0);
          expect(repository.uploadIdentities, isEmpty);
          expect(vm.state.boundIdentity, isNull);
          expect(vm.boundIdentityUnavailable, isFalse);
        },
      );

      test('an account change after a lost response sends nothing', () async {
        final guest = FakeGuestIdentityRepository();
        final repository = FakeContentSubmissionRepository(
          submitResult: Result.error(Exception('response lost')),
        );
        final vm = buildViewModel(
          restoredFields: makeSubmittableFormData(),
          contentSubmissionRepository: repository,
          guestIdentityRepository: guest,
        );
        addTearDown(vm.dispose);

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
        expect(repository.submittedIdentities, ['test-guest']);

        guest.currentIdentity = 'guest-b';
        expect(vm.boundIdentityUnavailable, isTrue);
        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(repository.submittedIdentities, ['test-guest']);
        expect(guest.signInCalls, 1);
        expect(vm.state.boundIdentity, 'test-guest');
      });

      for (final startingGuest in [false, true]) {
        test('an Admin login completing after admission is never adopted '
            '(starting guest: $startingGuest)', () async {
          final auth = startControllableAdminAuth(
            initialUser: startingGuest ? makeAuthUser(isAnonymous: true) : null,
          );
          if (!startingGuest) auth.setUser(null);
          final admittedIdentity = auth.client.currentUser?.id;
          final password = Completer<AuthResponse>();
          auth.onPassword = () => password.future;
          expect(
            auth.viewModel.requestLogin((
              email: 'editor@example.com',
              password: 'secret',
            )),
            isTrue,
          );
          await pumpEventQueue();

          final drafts = makeSubmittableFormData();
          final repository = FakeContentSubmissionRepository();
          final vm = ContentSubmissionViewModel(
            logger: MockLogger(),
            contentSubmissionRepository: repository,
            restoredFields: drafts,
            guestIdentityRepository: auth.guestIdentityRepository,
            imagePicker: FakeImagePicker(),
          );
          addTearDown(vm.dispose);

          final intent = vm.reserveSubmit()!;
          final admin = makeAuthUser(isAdmin: true);
          auth.setUser(admin);
          password.complete(
            AuthResponse(user: admin, session: auth.client.currentSession),
          );
          await pumpEventQueue();
          expect(auth.client.currentUser?.id, isNot(admittedIdentity));

          expect(vm.commitSubmit(intent), isTrue);
          while (vm.isSubmitting) {
            await pumpEventQueue();
          }

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(repository.submitCallCount, 0);
          expect(repository.uploadIdentities, isEmpty);
          expect(auth.anonymousCalls, 0);
          expect(vm.state.boundIdentity, isNull);
        });
      }

      test('notifies only when binding availability changes', () async {
        final guest = FakeGuestIdentityRepository(currentIdentity: 'guest-a');
        final vm = buildViewModel(
          restoredFields: makeSubmittableFormData(boundIdentity: 'guest-a'),
          guestIdentityRepository: guest,
        );
        addTearDown(vm.dispose);

        await pumpEventQueue();
        var notifications = 0;
        vm.addListener(() => notifications++);

        guest.currentIdentity = null;
        await pumpEventQueue();
        expect(vm.boundIdentityUnavailable, isTrue);
        expect(notifications, 1);

        guest.currentIdentity = 'guest-b';
        await pumpEventQueue();
        expect(notifications, 1);

        guest.currentIdentity = 'guest-a';
        await pumpEventQueue();
        expect(vm.boundIdentityUnavailable, isFalse);
        expect(notifications, 2);
      });

      test('a draft bound to A is never sent under B', () async {
        final guest = FakeGuestIdentityRepository(currentIdentity: 'guest-b');
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          restoredFields: makeSubmittableFormData(boundIdentity: 'guest-a'),
          contentSubmissionRepository: repository,
          guestIdentityRepository: guest,
        );
        addTearDown(vm.dispose);

        expect(vm.boundIdentityUnavailable, isTrue);

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(repository.submitCallCount, 0);
        expect(guest.signInCalls, 0);
        expect(vm.state.boundIdentity, 'guest-a');
      });

      test(
        'transient failure keeps the binding and retries under it',
        () async {
          final guest = FakeGuestIdentityRepository();
          final drafts = makeSubmittableFormData();
          final repository = FakeContentSubmissionRepository(
            submitResult: Result.error(Exception('offline')),
          );
          final vm = buildViewModel(
            restoredFields: drafts,
            contentSubmissionRepository: repository,
            guestIdentityRepository: guest,
          );
          addTearDown(vm.dispose);

          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);
          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(vm.state.boundIdentity, 'test-guest');
          expect(vm.boundIdentityUnavailable, isFalse);

          // A later checkpoint keeps the binding.
          vm.setName('Edited');

          repository.submitResult = const Result.success(null);
          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.completed, isTrue);
          expect(guest.signInCalls, 1);
          expect(guest.requestedBindings, [null, 'test-guest']);
          expect(repository.submittedIdentities, ['test-guest', 'test-guest']);
        },
      );

      test('staff session submits publicly without a guest sign-in', () async {
        final guest = FakeGuestIdentityRepository(currentIdentity: 'staff');
        final repository = FakeContentSubmissionRepository();
        final vm = buildViewModel(
          restoredFields: makeSubmittableFormData(),
          contentSubmissionRepository: repository,
          guestIdentityRepository: guest,
        );
        addTearDown(vm.dispose);

        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.submitSnapshot.completed, isTrue);
        expect(guest.signInCalls, 0);
        expect(repository.submittedIdentities, ['staff']);
      });

      test('every upload and the submit carry the bound identity', () async {
        final f = await ContentSubmissionCommandFixture.ready(
          remoteResult: const Result.success(null),
        );
        addTearDown(f.vm.dispose);

        await requestAndWait(f.vm.requestSubmit, () => f.vm.isSubmitting);

        const bound = ContentSubmissionCommandFixture.guest;
        expect(f.repository.uploadIdentities, [bound, bound]);
        expect(f.repository.submittedIdentities, [bound]);
      });

      test('an account change after the first upload never moves later '
          'uploads to the successor', () async {
        final f = await ContentSubmissionCommandFixture.ready(
          remoteResult: const Result.success(null),
        );
        addTearDown(f.vm.dispose);
        final first = FakeImageUploadTask.pending();
        f.repository.uploadImageTaskResults.add(first);

        final submit = requestAndWait(
          f.vm.requestSubmit,
          () => f.vm.isSubmitting,
        );
        while (f.repository.uploadIdentities.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        f.guestIdentity.currentIdentity = 'successor';
        first.complete(
          const Result.success(
            SubmissionAsset(secureUrl: '', width: 2048, height: 2048),
          ),
        );
        await submit;

        const bound = ContentSubmissionCommandFixture.guest;
        expect(f.repository.uploadIdentities, [bound, bound]);
        expect(f.repository.submittedIdentities, [bound]);
      });

      test(
        'discarding an unavailable draft starts a new unbound one',
        () async {
          final guest = FakeGuestIdentityRepository();
          final repository = FakeContentSubmissionRepository();
          final vm = buildViewModel(
            restoredFields: makeSubmittableFormData(boundIdentity: 'guest-a'),
            contentSubmissionRepository: repository,
            guestIdentityRepository: guest,
          );
          addTearDown(vm.dispose);

          final oldId = vm.state.clientSubmissionId;
          expect(vm.boundIdentityUnavailable, isTrue);

          vm.discardUnavailableForm();

          expect(vm.boundIdentityUnavailable, isFalse);
          expect(vm.state.boundIdentity, isNull);
          expect(vm.state.clientSubmissionId, isNot(oldId));

          vm
            ..setCity('Rome')
            ..setName('Colosseum')
            ..setUserEmail('jane@example.com')
            ..setUserName('Jane');
          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.submitSnapshot.completed, isTrue);
          expect(guest.signInCalls, 1);
          expect(repository.submittedClientSubmissionIds, [isNot(oldId)]);
          expect(repository.submittedIdentities, ['test-guest']);
        },
      );
    });

    group('setAcceptedTerms', () {
      test('stores the value on the state and emits it to listeners', () {
        final vm = buildViewModel()..setAcceptedTerms(value: true);

        expect(vm.state.acceptedTerms, isTrue);
      });

      test('passing null resets the field to null', () {
        final vm = buildViewModel()..setAcceptedTerms(value: true);
        expect(vm.state.acceptedTerms, isTrue);

        vm.setAcceptedTerms(value: null);
        expect(vm.state.acceptedTerms, isNull);
      });
    });

    group('in-memory reset', () {
      test('clears assets and form state on success', () async {
        final file = XFile.fromData(
          Uint8List.fromList([1, 2, 3]),
          name: 'a.jpg',
        );
        final logger = MockLogger();
        final vm = buildViewModel(
          imagePicker: FakeImagePicker(onPickMultipleMedia: () async => [file]),
          logger: logger,
        );

        await requestAndWait(vm.requestAddAsset, () => vm.isAddingAsset);
        vm.setCity('Campobasso');
        logger.reset();
        vm
          ..setCity('Rome')
          ..setName('Colosseum')
          ..setUserEmail('jane@example.com')
          ..setUserName('Jane');
        await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

        expect(vm.assets, isEmpty);
        expect(vm.state.city, isNull);
        expect(vm.submitSnapshot.completed, isTrue);
        expect(vm.submitSnapshot.hasFailure, isFalse);
        expect(logger.calls, isEmpty);
      });

      test(
        'clears a live event-time issue before a place submission',
        () async {
          final submissionRepository = FakeContentSubmissionRepository();
          final vm =
              buildViewModel(contentSubmissionRepository: submissionRepository)
                ..setStartCalendarDate(EventCalendarDate(2025, 3, 30))
                ..setStartClockTime(EventClockTime(1, 30))
                ..setStartClockTime(EventClockTime(2, 30));
          expect(vm.eventTimeIssue, EventTimeIssue.nonexistentLocalTime);

          vm
            ..setEventEnabled(enabled: false)
            ..setCity('Rome')
            ..setName('Colosseum')
            ..setUserEmail('jane@example.com')
            ..setUserName('Jane');
          await requestAndWait(vm.requestSubmit, () => vm.isSubmitting);

          expect(vm.eventTimeIssue, isNull);
          expect(vm.submitSnapshot.completed, isTrue);
          expect(submissionRepository.submitCalled, isTrue);
        },
      );
    });
  });
}

ContentSubmissionViewModel _buildInMemory({
  FakeContentSubmissionRepository? repo,
  FakeGuestIdentityRepository? auth,
  FakeImagePicker? picker,
  ContentSubmissionFormData? restoredFields,
  Iterable<Asset> restoredAssets = const [],
}) {
  final owner = ContentSubmissionViewModel(
    logger: MockLogger(),
    contentSubmissionRepository: repo ?? FakeContentSubmissionRepository(),
    guestIdentityRepository: auth ?? FakeGuestIdentityRepository(),
    imagePicker: picker ?? FakeImagePicker(),
    restoredFields: restoredFields,
    restoredAssets: restoredAssets,
  );
  addTearDown(owner.dispose);
  return owner;
}

void _fill(ContentSubmissionViewModel owner) {
  owner
    ..setCity('Campobasso')
    ..setName('Test event')
    ..setUserEmail('test@example.test')
    ..setUserName('Test user')
    ..setAcceptedTerms(value: true);
}

XFile _photo(int byte) =>
    XFile.fromData(Uint8List.fromList([byte]), path: '/test-$byte.jpg');

Future<void> _settle(bool Function() running) async {
  for (var turn = 0; turn < 30 && running(); turn++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(running(), isFalse);
}

final class _GatedPhoto extends XFile {
  _GatedPhoto(int byte)
    : super.fromData(Uint8List.fromList([byte]), path: '/gated-$byte.jpg');

  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<int> length() async {
    entered.complete();
    await release.future;
    return await super.length();
  }
}
