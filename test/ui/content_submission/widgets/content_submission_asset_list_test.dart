import 'dart:async' show Completer;
import 'dart:io' show File;

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_asset_list.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_asset_list_item.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/core/ui/custom_circular_progress_indicator.dart';
import 'package:moliseis/ui/core/ui/empty_box.dart';
import 'package:moliseis/ui/core/ui/media/bounded_cover_image.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../../../support/command_test_support.dart';
import '../../../support/content_submission_command_harness.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/mock_logger.dart';
import '../../../support/test_image_files.dart';

void main() {
  final ownerDisposals = <void Function()>[];
  setUp(ownerDisposals.clear);
  Widget buildTestApp(
    ContentSubmissionViewModel viewModel, {
    MockLogger? logger,
  }) {
    return Provider<Logger>.value(
      value: logger ?? MockLogger(),
      child: Builder(
        builder: (context) => MaterialApp(
          scaffoldMessengerKey: $scaffoldMessengerKey,
          theme: AppThemeData.light(context: context),
          home: Scaffold(
            body: ContentSubmissionAssetList(viewModel: viewModel),
          ),
        ),
      ),
    );
  }

  ContentSubmissionViewModel buildViewModel({
    FakeImagePicker? imagePicker,
    ContentSubmissionFormData? restoredFields,
    Iterable<Asset> restoredAssets = const [],
    MockLogger? logger,
  }) {
    final owner = ContentSubmissionViewModel(
      logger: logger ?? MockLogger(),
      contentSubmissionRepository: FakeContentSubmissionRepository(),
      restoredFields: restoredFields,
      guestIdentityRepository: FakeGuestIdentityRepository(),
      restoredAssets: restoredAssets,
      imagePicker: imagePicker ?? FakeImagePicker(),
    );
    ownerDisposals.add(owner.dispose);
    return owner;
  }

  group('ContentSubmissionAssetList', () {
    testOwnerUI(
      'B7 Provider replacement precedes retained asset State rebind',
      (tester) async {
        final files = TestImageFiles.create();
        addTearDown(files.dispose);
        final a = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [files.createPng()],
          ),
        );
        final b = buildViewModel();
        await requestAndPump(tester, a.requestAddAsset, () => a.isAddingAsset);
        final app = buildTestApp(a);
        await tester.pumpWidget(
          ChangeNotifierProvider<ContentSubmissionViewModel>.value(
            value: a,
            child: app,
          ),
        );
        final stale = tester
            .widget<ContentSubmissionAssetListItem>(
              find.byType(ContentSubmissionAssetListItem),
            )
            .onRemove!;
        await tester.pumpWidget(
          ChangeNotifierProvider<ContentSubmissionViewModel>.value(
            value: b,
            child: app,
          ),
        );
        expect(
          tester
              .widget<ContentSubmissionAssetList>(
                find.byType(ContentSubmissionAssetList),
              )
              .viewModel,
          same(a),
        );
        final snapshot = a.removeAssetAtSnapshot;
        stale();
        await pumpCommandTurns(tester);
        expect(a.removeAssetAtSnapshot, same(snapshot));
        expect(a.assets, hasLength(1));
        expect(b.assets, isEmpty);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('B6 retained removal after unmount invokes no request', (
      tester,
    ) async {
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final vm = buildViewModel(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [files.createPng()],
        ),
      );
      await requestAndPump(tester, vm.requestAddAsset, () => vm.isAddingAsset);
      await tester.pumpWidget(buildTestApp(vm));
      final stale = tester
          .widget<ContentSubmissionAssetListItem>(
            find.byType(ContentSubmissionAssetListItem),
          )
          .onRemove!;
      final snapshot = vm.removeAssetAtSnapshot;
      await tester.pumpWidget(const SizedBox.shrink());
      stale();
      await pumpCommandTurns(tester);
      expect(vm.removeAssetAtSnapshot, same(snapshot));
      expect(vm.assets, hasLength(1));
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    for (final sameIdentity in [false, true]) {
      testOwnerUI(
        'B7 retained removal ignores replacement same ID $sameIdentity',
        (tester) async {
          final files = TestImageFiles.create();
          addTearDown(files.dispose);
          const identity = '2a1b0c3d-4e5f-4a6b-8c9d-0e1f2a3b4c5d';
          final a = buildViewModel(
            restoredFields: ContentSubmissionFormData(
              clientSubmissionId: identity,
            ),
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [files.createPng(name: 'A.png')],
            ),
          );
          final b = buildViewModel(
            restoredFields: sameIdentity
                ? ContentSubmissionFormData(clientSubmissionId: identity)
                : null,
            imagePicker: FakeImagePicker(
              onPickMultipleMedia: () async => [files.createPng(name: 'B.png')],
            ),
          );
          await requestAndPump(
            tester,
            a.requestAddAsset,
            () => a.isAddingAsset,
          );
          await requestAndPump(
            tester,
            b.requestAddAsset,
            () => b.isAddingAsset,
          );
          await tester.pumpWidget(buildTestApp(a));
          final stale = tester
              .widget<ContentSubmissionAssetListItem>(
                find.byType(ContentSubmissionAssetListItem),
              )
              .onRemove!;
          await tester.pumpWidget(buildTestApp(b));
          final aSnapshot = a.removeAssetAtSnapshot;
          final bSnapshot = b.removeAssetAtSnapshot;
          final digest = b.assets.single.digest;
          stale();
          await pumpCommandTurns(tester);
          expect(a.removeAssetAtSnapshot, same(aSnapshot));
          expect(b.removeAssetAtSnapshot, same(bSnapshot));
          expect(b.assets.single.digest, digest);
          expect(find.byType(SnackBar), findsNothing);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    testOwnerUI('B8 retained valid removal survives an ordinary rebuild', (
      tester,
    ) async {
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final vm = buildViewModel(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [files.createPng(name: 'A.png')],
        ),
      );
      await requestAndPump(tester, vm.requestAddAsset, () => vm.isAddingAsset);
      await tester.pumpWidget(buildTestApp(vm));
      final retained = tester
          .widget<ContentSubmissionAssetListItem>(
            find.byType(ContentSubmissionAssetListItem),
          )
          .onRemove!;
      await tester.pumpWidget(buildTestApp(vm));
      retained();
      expect(vm.isRemovingAsset, isTrue);
      await tester.pumpAndSettle();
      expect(vm.assets, isEmpty);
      expect(vm.removeAssetAtSnapshot.completed, isTrue);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'B9 retained callback ignores replacement session on same owner',
      (tester) async {
        final files = TestImageFiles.create();
        addTearDown(files.dispose);
        final vm = buildViewModel(
          restoredFields: ContentSubmissionFormData(
            boundIdentity: 'unavailable-owner',
          ),
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [files.createPng()],
          ),
        );
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );
        await tester.pumpWidget(buildTestApp(vm));
        final stale = tester
            .widget<ContentSubmissionAssetListItem>(
              find.byType(ContentSubmissionAssetListItem),
            )
            .onRemove!;
        final identity = vm.state.clientSubmissionId;
        vm.discardUnavailableForm();
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );
        expect(vm.state.clientSubmissionId, isNot(identity));
        final digest = vm.assets.single.digest;
        final snapshot = vm.removeAssetAtSnapshot;
        stale();
        await pumpCommandTurns(tester);
        expect(vm.assets.single.digest, digest);
        expect(vm.removeAssetAtSnapshot, same(snapshot));
        expect(find.byType(SnackBar), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'B2 obsolete selection warning never reaches replacement owner',
      (tester) async {
        final pending = Completer<List<XFile>>();
        final a = buildViewModel(
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () => pending.future,
          ),
        );
        final b = buildViewModel();
        await tester.pumpWidget(buildTestApp(a));
        await tester.tap(find.byIcon(Symbols.add_a_photo));
        await pumpCommandTurns(tester);
        expect(a.isAddingAsset, isTrue);
        await tester.pumpWidget(buildTestApp(b));
        pending.complete([
          XFile.fromData(
            Uint8List.fromList([1]),
            name: 'private.png',
            length: kCloudinaryMaxUploadBytes + 1,
          ),
        ]);
        await tester.pumpAndSettle();
        expect(a.addAssetSnapshot.completed, isTrue);
        expect(b.addAssetSnapshot.idle, isTrue);
        expect(b.assets, isEmpty);
        expect(find.byType(SnackBar), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('B6 retained removal callback cannot remove reused index', (
      tester,
    ) async {
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final vm = buildViewModel(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [
            files.createPng(name: 'A.png'),
            files.createPng(name: 'B.png'),
          ],
        ),
      );
      await requestAndPump(tester, vm.requestAddAsset, () => vm.isAddingAsset);
      expect(vm.assets, hasLength(2));
      await tester.pumpWidget(buildTestApp(vm));
      final stale = tester
          .widgetList<ContentSubmissionAssetListItem>(
            find.byType(ContentSubmissionAssetListItem),
          )
          .first
          .onRemove!;
      await requestAndPump(
        tester,
        () => vm.requestRemoveAssetAt(0),
        () => vm.isRemovingAsset,
      );
      final remaining = vm.assets.single.digest;
      var notifications = 0;
      vm.addListener(() => notifications++);
      final removalSnapshot = vm.removeAssetAtSnapshot;
      stale();
      await tester.pumpAndSettle();
      expect(vm.assets.single.digest, remaining);
      expect(notifications, 0);
      expect(vm.removeAssetAtSnapshot, same(removalSnapshot));
      expect(vm.isRemovingAsset, isFalse);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      vm.dispose();
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('B1 retained asset State observes replacement owner', (
      tester,
    ) async {
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final a = buildViewModel();
      final b = buildViewModel(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [files.createPng(name: 'B.png')],
        ),
      );
      await tester.pumpWidget(buildTestApp(a));
      await tester.pumpWidget(buildTestApp(b));
      await requestAndPump(tester, b.requestAddAsset, () => b.isAddingAsset);
      await tester.pumpAndSettle();
      expect(b.assets, hasLength(1));
      expect(
        find.byType(ContentSubmissionAssetListItem),
        findsOneWidget,
        reason: 'replacement owner must drive retained State',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      a.dispose();
      b.dispose();
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('shows add-photo button when idle with no asset', (
      tester,
    ) async {
      final vm = buildViewModel();

      await tester.pumpWidget(buildTestApp(vm));

      expect(find.byIcon(Symbols.add_a_photo), findsOneWidget);
      expect(find.byType(CustomCircularProgressIndicator), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('shows spinner while addMedia is running', (tester) async {
      final completer = Completer<List<XFile>>();
      final vm = buildViewModel(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () => completer.future,
        ),
      );

      // Execute without awaiting so the command stays in the running state.
      expect(vm.requestAddAsset(), isTrue);

      await tester.pumpWidget(buildTestApp(vm));

      expect(find.byType(CustomCircularProgressIndicator), findsOneWidget);
      expect(find.byIcon(Symbols.add_a_photo), findsNothing);

      // Resolve the picker and allow the widget to settle.
      completer.complete([]);
      await tester.pumpAndSettle();

      expect(find.byType(CustomCircularProgressIndicator), findsNothing);
      expect(find.byIcon(Symbols.add_a_photo), findsOneWidget);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('shows a warning snack bar on file size limit reached', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const message = 'Le foto oltre i 10 MB sono state escluse';
      const rejectedName = 'oversized-secret.png';
      final logger = MockLogger();
      final vm = buildViewModel(
        logger: logger,
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [
            XFile.fromData(
              Uint8List.fromList([1]),
              path: '/tmp/$rejectedName',
              length: kCloudinaryMaxUploadBytes + 1,
            ),
          ],
        ),
      );

      await tester.pumpWidget(buildTestApp(vm, logger: logger));
      await tester.tap(
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byIcon(Symbols.warning), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(find.text(rejectedName), findsNothing);
      final text = tester.widget<Text>(find.text(message));
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('shows a warning snack bar on assets number limit reached and '
        'hides add photo', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const message = 'Le foto oltre il limite di 5 sono state escluse';
      final imageFiles = TestImageFiles.create();
      addTearDown(imageFiles.dispose);
      final selectedFiles = List<XFile>.generate(
        ContentSubmissionViewModel.maximumAssetCount + 1,
        (index) => imageFiles.createPng(name: 'count-$index.png'),
      );
      final logger = MockLogger();
      final vm = buildViewModel(
        logger: logger,
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => selectedFiles,
        ),
      );

      await tester.pumpWidget(buildTestApp(vm, logger: logger));
      await tester.tap(
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byIcon(Symbols.warning), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(
        vm.assets,
        hasLength(ContentSubmissionViewModel.maximumAssetCount),
      );
      expect(find.byIcon(Symbols.add_a_photo), findsNothing);
      final text = tester.widget<Text>(find.text(message));
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('shows a combined asset rejection warning snack bar', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const sizeMessage = 'Le foto oltre i 10 MB sono state escluse';
      const countMessage = 'Le foto oltre il limite di 5 sono state escluse';
      const combinedMessage =
          'Le foto oltre i 10 MB o il limite di 5 sono state escluse';
      final imageFiles = TestImageFiles.create();
      addTearDown(imageFiles.dispose);
      final validFiles = List<XFile>.generate(
        ContentSubmissionViewModel.maximumAssetCount - 1,
        (index) => imageFiles.createPng(name: 'combined-$index.png'),
      );
      final logger = MockLogger();
      final vm = buildViewModel(
        logger: logger,
        restoredAssets: [
          for (var index = 0; index < 2; index++)
            (
              file: imageFiles.createPng(name: 'previous-$index.png'),
              digest: 'previous-$index',
            ),
        ],
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [
            XFile.fromData(
              Uint8List.fromList([1]),
              path: '/tmp/combined-oversized.png',
              length: kCloudinaryMaxUploadBytes + 1,
            ),
            ...validFiles,
          ],
        ),
      );

      await tester.pumpWidget(buildTestApp(vm, logger: logger));
      await tester.tap(
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byIcon(Symbols.warning), findsOneWidget);
      expect(find.text(combinedMessage), findsOneWidget);
      expect(find.text(sizeMessage), findsNothing);
      expect(find.text(countMessage), findsNothing);
      final text = tester.widget<Text>(find.text(combinedMessage));
      expect(text.maxLines, 2);
      expect(text.overflow, TextOverflow.ellipsis);

      await tester.pump(const Duration(seconds: 3));
      // Expose any queued follow-up without advancing through its full timer.
      $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text(combinedMessage), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('renders a selected thumbnail from the original picker file', (
      tester,
    ) async {
      final imageFiles = TestImageFiles.create();
      addTearDown(imageFiles.dispose);
      final pickerFile = imageFiles.createPng(name: 'valid.png');
      final logger = MockLogger();
      final vm = buildViewModel(
        logger: logger,
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [pickerFile],
        ),
      );

      await tester.pumpWidget(buildTestApp(vm, logger: logger));
      await tester.tap(
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
      );
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(vm.assets, hasLength(1));
      final selectedPath = vm.assets.single.file.path;
      expect(selectedPath, pickerFile.path);
      expect(File(selectedPath).existsSync(), isTrue);
      expect(find.byType(ContentSubmissionAssetListItem), findsOneWidget);
      final renderedImage = tester.widget<Image>(find.byType(Image));
      expect(renderedImage.image, isA<BoundedCoverImage>());
      final fileImage =
          (renderedImage.image as BoundedCoverImage).imageProvider;
      expect(fileImage, isA<FileImage>());
      expect((fileImage as FileImage).file.path, selectedPath);
      expect(find.byType(SnackBar), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('hides add photo with five restored live files', (
      tester,
    ) async {
      final imageFiles = TestImageFiles.create();
      addTearDown(imageFiles.dispose);
      final assets = <Asset>[];
      for (
        var index = 0;
        index < ContentSubmissionViewModel.maximumAssetCount;
        index++
      ) {
        final file = imageFiles.createPng(name: 'restored-$index.png');
        assets.add((
          file: file,
          digest: sha1.convert(File(file.path).readAsBytesSync()).toString(),
        ));
      }
      final vm = buildViewModel(restoredAssets: assets);
      await tester.pumpWidget(buildTestApp(vm));
      await tester.drag(find.byType(ListView), const Offset(-2000, 0));
      await tester.pump(Duration.zero);
      await tester.pump(const Duration(milliseconds: 250));

      expect(
        vm.assets,
        hasLength(ContentSubmissionViewModel.maximumAssetCount),
      );
      expect(vm.assets, assets);
      expect(
        vm.assets.map((asset) => File(asset.file.path).existsSync()),
        everyElement(isTrue),
      );
      expect(
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
        findsNothing,
      );
      expect(find.byType(EmptyBox), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });
}
