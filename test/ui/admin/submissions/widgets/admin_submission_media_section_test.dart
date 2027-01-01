import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_photos.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_media_section.dart';
import 'package:moliseis/ui/core/ui/media/bounded_cover_image.dart';
import 'package:moliseis/ui/core/utils/content_submission_asset_size.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_media_app.dart';
import '../../../../support/admin_save_route_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/content_submission_command_harness.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/test_image_files.dart';

AdminSaveRouteHarness _previewHarness({
  required FakeImagePicker picker,
  required Future<Result<File>> Function(AdminSelectedAsset) resolve,
}) => AdminSaveRouteHarness(
  imagePicker: picker,
  editorViewModelBuilder:
      ({
        required repository,
        required contentSubmissionRepository,
        required editorSession,
        required auth,
        imagePicker,
      }) => _PreviewingAdminEditor(
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        editorSession: editorSession,
        auth: auth,
        imagePicker: imagePicker,
        resolve: resolve,
      ),
);

Future<void> _showNewEditorMedia(
  WidgetTester tester,
  AdminSaveRouteHarness harness,
) async {
  await tester.idle();
  expect(
    harness.owner.activate(
      accountId: harness.auth.viewModel.authority!.accountId,
    ),
    isA<Success<void>>(),
  );
  await tester.pumpWidget(adminMediaApp(harness.owner));
  await tester.pumpAndSettle();
}

Future<AdminSelectedAsset> _pickLiveAsset(
  WidgetTester tester,
  AdminSaveRouteHarness harness,
) async {
  final owner = harness.owner;
  await requestAndPump(
    tester,
    () => owner.photos.requestAdd(activation: owner.activation),
    () => owner.operations.addAsset.snapshot.isRunning,
  );
  await tester.pump();
  return owner.photos.selected.single;
}

class _PreviewingAdminEditor extends AdminSubmissionEditorViewModel {
  _PreviewingAdminEditor({
    required super.repository,
    required super.contentSubmissionRepository,
    required super.editorSession,
    required super.auth,
    required this.resolve,
    super.imagePicker,
  });

  final Future<Result<File>> Function(AdminSelectedAsset) resolve;

  late final _previews = _PreviewingPhotos(super.photos, resolve);

  @override
  AdminEditorPhotos get photos => _previews;
}

/// The real photos of the editor, with a controlled preview file.
class _PreviewingPhotos implements AdminEditorPhotos {
  _PreviewingPhotos(this._photos, this._resolve);

  final AdminEditorPhotos _photos;
  final Future<Result<File>> Function(AdminSelectedAsset) _resolve;

  @override
  Future<Result<File>> selectedFile(AdminSelectedAsset asset) =>
      _resolve(asset);

  @override
  List<AdminSubmissionAsset> get remote => _photos.remote;
  @override
  List<AdminSelectedAsset> get selected => _photos.selected;
  @override
  int get count => _photos.count;
  @override
  bool? get hasCapacity => _photos.hasCapacity;
  @override
  bool get pickerWaiting => _photos.pickerWaiting;
  @override
  void retirePickerOf(Object source) => _photos.retirePickerOf(source);
  @override
  void abandonPicker() => _photos.abandonPicker();
  @override
  bool isAssociationMissing(AdminSelectedAsset asset) =>
      _photos.isAssociationMissing(asset);
  @override
  bool requestRemoveSelected(
    AdminSelectedAsset asset, {
    required AdminEditorActivation? activation,
  }) => _photos.requestRemoveSelected(asset, activation: activation);
  @override
  bool requestDelete(int id, {required AdminEditorActivation? activation}) =>
      _photos.requestDelete(id, activation: activation);
  @override
  bool requestAdd({
    required AdminEditorActivation? activation,
    Object? source,
    bool Function()? ownerValid,
  }) => _photos.requestAdd(
    activation: activation,
    source: source,
    ownerValid: ownerValid,
  );
}

void main() {
  late AdminSaveRouteHarness harness;
  late TestImageFiles files;
  setUp(() => files = TestImageFiles.create());
  tearDown(() => files.dispose());

  testOwnerUI('real editor retains resolution across edits, notifications '
      'and upload receipts', (tester) async {
    final selected = files.createPng();
    final file = File(selected.path);
    var resolutions = 0;
    harness = _previewHarness(
      picker: FakeImagePicker(onPickImage: () async => selected),
      resolve: (_) async {
        resolutions++;
        return Result.success(file);
      },
    );
    await _showNewEditorMedia(tester, harness);
    final asset = await _pickLiveAsset(tester, harness);
    await tester.pump();
    expect(resolutions, 1);
    final image = find.descendant(
      of: find.byType(AdminSubmissionMediaSection),
      matching: find.byType(Image),
    );
    expect(image, findsOneWidget);
    for (var edit = 0; edit < 3; edit++) {
      final activation = harness.owner.activation;
      harness.owner.fields.setName('Title $edit', activation: activation);
      harness.owner.fields.setCity('City $edit', activation: activation);
      harness.owner.fields.setDescription(
        description: 'Description $edit',
        descriptionDelta: null,
        activation: activation,
      );
      await tester.pump();
    }
    expect(resolutions, 1);
    expect(
      harness.local.session.saveAssetProgress(
        asset,
        AdminSelectedAssetProgress(
          upload: const SubmissionAsset(
            secureUrl: 'https://example.com/confirmed.jpg',
            width: 4000,
            height: 3000,
          ),
        ),
        activation: harness.owner.activation!,
      ),
      isA<Success<void>>(),
    );
    harness.owner.fields.setName(
      'Notification after receipt',
      activation: harness.owner.activation,
    );
    await tester.pump();
    expect(harness.owner.photos.selected.single.progress, isNotNull);
    expect(resolutions, 1);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  for (final dpr in [1.0, 2.0, 3.0]) {
    testOwnerUI(
      'selected thumbnail requests physical decode size at DPR $dpr',
      (tester) async {
        final selected = files.createPng();
        final file = File(selected.path);
        harness = _previewHarness(
          picker: FakeImagePicker(onPickImage: () async => selected),
          resolve: (_) async => Result.success(file),
        );
        await _showNewEditorMedia(tester, harness);
        await _pickLiveAsset(tester, harness);
        tester.view.devicePixelRatio = dpr;
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpAndSettle();
        final image = tester.widget<Image>(find.byType(Image));
        final resize = image.image as BoundedCoverImage;
        expect(resize.width, (86 * dpr).ceil());
        expect(resize.height, (86 * dpr).ceil());
        expect(image.width, contentSubmissionAssetSize.width);
        expect(image.height, contentSubmissionAssetSize.height);
        expect(image.fit, BoxFit.cover);
        expect(resize.width, lessThan(300));
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  testOwnerUI(
    'unavailable preview can be replaced through the picker at full capacity',
    (tester) async {
      final selected = List.generate(
        kMaximumSubmissionAssetCount,
        (_) => files.createPng(),
      );
      final replacement = files.createPng();
      final filesByDigest = {
        for (final image in [...selected, replacement])
          sha1.convert(File(image.path).readAsBytesSync()).toString(): File(
            image.path,
          ),
      };
      final digests = filesByDigest.keys.toList();
      final unavailableDigest = digests.first;
      var unavailableResolutions = 0;
      final pickerBatches = [
        selected,
        [replacement],
      ];
      final picker = FakeImagePicker(
        onPickMultiImage: () async => pickerBatches.removeAt(0),
      );
      harness = _previewHarness(
        picker: picker,
        resolve: (asset) async {
          if (asset.digest == unavailableDigest) {
            unavailableResolutions++;
            return Result.error(Exception('Missing selected file'));
          }
          return Result.success(filesByDigest[asset.digest]!);
        },
      );
      await _showNewEditorMedia(tester, harness);
      final add = find.byTooltip('Inserisci una foto');
      await tester.tap(add);
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      expect(
        harness.owner.photos.selected.map((asset) => asset.digest),
        digests.take(kMaximumSubmissionAssetCount),
      );
      expect(add, findsNothing);
      final unavailable = find.bySemanticsLabel('Immagine non disponibile');
      expect(unavailable, findsOneWidget);
      expect(find.byTooltip('Riprova anteprima foto'), findsNothing);

      harness.owner.fields.setName(
        'Unrelated',
        activation: harness.owner.activation,
      );
      await tester.pump();
      expect(unavailableResolutions, 1);
      final unavailableItem = find.byKey(
        ValueKey('admin_selected_$unavailableDigest'),
      );
      final remove = find.descendant(
        of: unavailableItem,
        matching: find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
      );
      await tester.tap(remove);
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      expect(unavailable, findsNothing);
      expect(add.hitTestable(), findsOneWidget);

      await tester.tap(add);
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      expect(picker.pickMultiImageLimits, hasLength(2));
      expect(
        harness.owner.photos.selected.map((asset) => asset.digest),
        digests.skip(1),
      );
      expect(find.byType(Image), findsNWidgets(kMaximumSubmissionAssetCount));
      expect(unavailableResolutions, 1);
      expect(harness.content.uploadedImages, isEmpty);
      expect(harness.repository.addAssetCalls, isEmpty);
      expect(harness.repository.deleteAssetCalls, isEmpty);
      expect(harness.repository.createInputs, isEmpty);
      expect(harness.repository.updateInputs, isEmpty);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'replacement file resolves independently and ignores obsolete completion',
    (tester) async {
      final old = Completer<Result<File>>();
      final resolved = <String>[];
      final selectedFiles = [files.createPng(), files.createPng()];
      final replacementFile = File(files.createPng().path);
      harness = _previewHarness(
        picker: FakeImagePicker(
          onPickMultiImage: () async => [selectedFiles.removeAt(0)],
        ),
        resolve: (asset) {
          resolved.add(asset.digest);
          return resolved.length == 1
              ? old.future
              : Future.value(Result.success(replacementFile));
        },
      );
      await _showNewEditorMedia(tester, harness);
      final asset = await _pickLiveAsset(tester, harness);
      await tester.pump();
      expect(
        harness.owner.photos.requestRemoveSelected(
          asset,
          activation: harness.owner.activation,
        ),
        isTrue,
      );
      await pumpCommandTurns(tester);
      expect(
        harness.owner.photos.requestAdd(activation: harness.owner.activation),
        isTrue,
      );
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      final replacement = harness.owner.photos.selected.single;
      harness.owner.fields.setName(
        'Replacement',
        activation: harness.owner.activation,
      );
      await tester.pumpAndSettle();
      expect(resolved.last, replacement.digest);
      expect(resolved, [asset.digest, replacement.digest]);
      final oldFile = File(files.createPng().path);
      old.complete(Result.success(oldFile));
      await tester.pumpAndSettle();
      final resize =
          tester.widget<Image>(find.byType(Image)).image as BoundedCoverImage;
      expect(
        (resize.imageProvider as FileImage).file.path,
        replacementFile.path,
      );
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'same file re-resolves after activation replacement without stale pixels',
    (tester) async {
      final selected = files.createPng();
      final old = Completer<Result<File>>();
      final current = Completer<Result<File>>();
      var resolutions = 0;
      harness = _previewHarness(
        picker: FakeImagePicker(onPickImage: () async => selected),
        resolve: (_) {
          resolutions++;
          return resolutions == 1 ? old.future : current.future;
        },
      );
      await _showNewEditorMedia(tester, harness);
      final first = await _pickLiveAsset(tester, harness);
      await tester.pump();
      final previous = harness.owner.activation!;
      harness.owner.revoke();
      expect(
        harness.owner.activate(accountId: previous.owner.accountId),
        isA<Success<void>>(),
      );
      await tester.pump();
      expect(harness.owner.activation!.generation, isNot(previous.generation));
      final second = await _pickLiveAsset(tester, harness);
      await tester.pump();
      expect(second.digest, first.digest);
      expect(resolutions, 2);
      old.complete(Result.success(File(files.createPng().path)));
      await tester.pump();
      expect(find.byType(Image), findsNothing);
      final newestFile = File(files.createPng().path);
      current.complete(Result.success(newestFile));
      await tester.pumpAndSettle();
      final resize =
          tester.widget<Image>(find.byType(Image)).image as BoundedCoverImage;
      expect((resize.imageProvider as FileImage).file.path, newestFile.path);
      expect(resolutions, 2);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );

  for (final completed in [false, true]) {
    testOwnerUI(
      'different editor owner rejects previous preview (completed: $completed)',
      (tester) async {
        final firstXFile = files.createPng();
        final firstFile = File(firstXFile.path);
        final previous = Completer<Result<File>>();
        final next = Completer<Result<File>>();
        var replacementResolutions = 0;
        harness = _previewHarness(
          picker: FakeImagePicker(onPickImage: () async => firstXFile),
          resolve: (_) => completed
              ? Future.value(Result.success(firstFile))
              : previous.future,
        );
        final replacement = _previewHarness(
          picker: FakeImagePicker(onPickImage: () async => firstXFile),
          resolve: (_) {
            replacementResolutions++;
            return next.future;
          },
        );
        try {
          await _showNewEditorMedia(tester, harness);
          await _pickLiveAsset(tester, harness);
          await tester.pumpAndSettle();
          expect(find.byType(Image), completed ? findsOneWidget : findsNothing);
          expect(
            replacement.owner.activate(
              accountId: replacement.auth.viewModel.authority!.accountId,
            ),
            isA<Success<void>>(),
          );
          await tester.pumpWidget(adminMediaApp(replacement.owner));
          await _pickLiveAsset(tester, replacement);
          await tester.pump();
          expect(replacementResolutions, 1);
          expect(find.byType(Image), findsNothing);
          if (!completed) {
            previous.complete(Result.success(firstFile));
            await tester.pump();
            expect(find.byType(Image), findsNothing);
          }
          final nextFile = File(files.createPng().path);
          next.complete(Result.success(nextFile));
          await tester.pumpAndSettle();
          final resize =
              tester.widget<Image>(find.byType(Image)).image
                  as BoundedCoverImage;
          expect((resize.imageProvider as FileImage).file.path, nextFile.path);
          expect(replacementResolutions, 1);
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          replacement.dispose();
          await pumpCommandTurns(tester);
          await tester.pump(const Duration(milliseconds: 50));
        }
      },
      disposeOwners: () => harness.dispose(),
    );
  }
}
