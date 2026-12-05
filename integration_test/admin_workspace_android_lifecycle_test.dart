import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/admin_submission_draft_entity.dart';
import 'package:moliseis/data/data-sources/admin_submission_staged_asset_entity.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/main.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/support/admin_native_transport.dart';
import '../test/support/command_test_support.dart';
import '../test/support/fake_cache_manager.dart';
import '../test/support/mock_logger.dart';
import '../test/support/objectbox_test_store.dart';

/// Native Android acceptance for system Back and the production image picker.
/// The bounded host driver responds to ADMIN_ANDROID_PICKER_* markers with one
/// actual Photo Picker selection or cancellation at a time.
/// Run with `python3 tool/pr54_android_lifecycle_driver.py --serial emulator-5564`.
/// Add `--picker-only` for picker scenarios or `--back-only` for Back controls.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const pickerOnly = bool.fromEnvironment('ADMIN_ANDROID_PICKER_ONLY');
  const backOnly = bool.fromEnvironment('ADMIN_ANDROID_BACK_ONLY');
  const skipPickerCancel = bool.fromEnvironment(
    'ADMIN_ANDROID_SKIP_NATIVE_PICKER_CANCEL',
  );
  const expectedPickerDigest = String.fromEnvironment(
    'ADMIN_ANDROID_PICKER_SHA1',
  );

  testWidgets(
    'Android Back and picker settlement stay with their originating owner',
    (tester) async {
      final transport = AdminNativeTransport();
      final local = await TestObjectBoxEnvironment.create();
      addTearDown(local.dispose);
      final logger = MockLogger();
      final restoreReporting = installCommandTestReporting(logger);
      final settings = SettingsRepositoryImpl(
        SettingsLocalDataSource(local.store, logger: logger),
      );
      expect((await settings.initialize()).isSuccess, isTrue);
      final supabase = await Supabase.initialize(
        url: 'https://${AdminNativeTransport.host}',
        publishableKey: 'fixture-only',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          persistSession: false,
        ),
        httpClient: transport.client,
        debug: false,
      );
      final auth = supabase.client.auth;
      await auth.recoverSession(
        transport.sessionJson(AdminNativeTransport.original),
      );
      final consent = SetCrashReportingUseCase(
        settingsRepository: settings,
        sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
        initiallyEnabled: false,
        closeSentry: () async {},
      );
      AppLifecycleListener? lifecycle;
      try {
        await tester.pumpWidget(
          MultiProvider(
            providers: providers(
              logger,
              supabase,
              TestObjectBox(local.store),
              transport.client,
              settings,
              FakeCacheManager(),
              consent,
            ),
            child: const MoliseIsApp(),
          ),
        );

        Future<void> pumpFrame() async {
          final pendingFrame = tester.pump();
          tester.binding.platformDispatcher.scheduleFrame();
          try {
            await pendingFrame.timeout(const Duration(seconds: 5));
          } on TimeoutException {
            tester.binding.platformDispatcher.scheduleFrame();
            await pendingFrame.timeout(const Duration(seconds: 5));
            throw TimeoutException(
              'Flutter frame did not arrive within 5 seconds',
            );
          }
        }

        Future<void> until(
          bool Function() condition,
          String reason, {
          Duration timeout = const Duration(seconds: 25),
        }) async {
          final clock = Stopwatch()..start();
          while (!condition() && clock.elapsed < timeout) {
            try {
              await pumpFrame();
            } on TimeoutException {
              fail(
                '$reason stalled while pumping. Requests: '
                '${transport.requests}',
              );
            }
          }
          if (!condition()) {
            fail('$reason. Requests: ${transport.requests}');
          }
        }

        Future<void> visible(Finder finder) => until(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Visible $finder',
        );
        String pickerDiagnostics(AdminSubmissionEditorViewModel owner) {
          final snapshot = owner.addAssetSnapshot;
          final loggerEvents = logger.calls
              .map((call) => call.event.runtimeType)
              .toList();
          final loggerErrorTypes = logger.calls
              .map((call) => call.error?.runtimeType)
              .whereType<Type>()
              .toList();
          return [
            'pickerWaiting=${owner.pickerWaiting}',
            'stagedAssetCount=${owner.stagedAssets.length}',
            'imageCount=${owner.imageCount}',
            'snapshotRunning=${snapshot.isRunning}',
            'snapshotErrorType=${snapshot.error?.runtimeType}',
            'snapshotDataType=${snapshot.data?.runtimeType}',
            'loggerEvents=$loggerEvents',
            'loggerErrorTypes=$loggerErrorTypes',
          ].join(', ');
        }

        Future<void> tap(Finder finder) async {
          await until(() => finder.evaluate().isNotEmpty, 'Mounted $finder');
          if (finder.hitTestable().evaluate().isEmpty) {
            await tester.ensureVisible(finder);
          }
          await visible(finder);
          await tester.tap(finder);
          await pumpFrame();
        }

        final explore = find.byType(ExploreScreen);
        final settingsPage = find.byType(SettingsScreen);
        final dashboard = find.byType(AdminDashboardScreen);
        final editor = find.byType(AdminSubmissionEditorRoute);
        final progress = find.byType(AdminSubmissionSaveProgressScreen);
        final name = find.widgetWithText(TextField, 'Luogo o evento');
        final target = find.widgetWithText(
          AdminSubmissionListItem,
          'Disposable place',
        );
        final workspaceEntry = find.descendant(
          of: settingsPage,
          matching: find.text('Area redazione'),
        );

        Future<void> openWorkspace() async {
          await until(
            () =>
                settingsPage.evaluate().length == 1 &&
                ModalRoute.of(tester.element(settingsPage))?.isCurrent == true,
            'Settings owns the current route',
          );
          await tester.scrollUntilVisible(
            workspaceEntry,
            160,
            scrollable: find
                .descendant(of: settingsPage, matching: find.byType(Scrollable))
                .first,
          );
          await tap(workspaceEntry);
          await until(() => transport.userLookups > 0, 'Auth lookup started');
          if (!transport.verification.isCompleted) {
            transport.verification.complete();
          }
          await visible(target);
        }

        await visible(explore);
        final appContext = tester.element(explore);
        final authOwner = Provider.of<AdminAuthViewModel>(
          appContext,
          listen: false,
        );
        await tap(find.byTooltip('Altro'));
        await tap(find.text('Impostazioni'));
        await openWorkspace();
        if (!pickerOnly) {
          await tap(target);
          await visible(name);
          final editorOwner = tester
              .widget<AdminSubmissionEditorRoute>(editor)
              .viewModel;
          final editorElement = tester.element(editor);
          final privateNavigator = Navigator.of(editorElement);

          editorOwner.setName(
            'Dirty system Back acceptance',
            activation: editorOwner.activation,
          );
          await tester.pump();
          await until(
            () => editorOwner.hasUncheckpointedChanges,
            'Editor accepted dirty input',
          );
          expect(editorOwner.canRequestExit, isTrue);
          final exitGuard = find.descendant(
            of: editor,
            matching: find.byWidgetPredicate(
              (widget) => widget is PopScope<Object?> && !widget.canPop,
            ),
          );
          await until(
            () => exitGuard.evaluate().isNotEmpty,
            'Dirty Editor blocks route Back before the native key event',
          );
          debugPrint('ADMIN_ANDROID_DIRTY_BACK_READY');
          await visible(find.byType(UnsavedChangesDialog));
          expect(editor, findsOneWidget);
          expect(
            Navigator.of(tester.element(find.byType(UnsavedChangesDialog))),
            same(privateNavigator),
          );
          await tap(find.text('Annulla'));
          await visible(name);
          expect(tester.element(editor), same(editorElement));

          transport.updateResponse = Completer<void>();
          editorOwner.setName(
            'Busy Progress Back acceptance',
            activation: editorOwner.activation,
          );
          await tester.pump();
          final save = find.widgetWithText(FilledButton, 'Salva modifiche');
          await tap(save);
          await visible(progress);
          await until(
            () => transport.requests.any((request) => request.$1 == 'update'),
            'Update entered the controlled HTTP transport',
          );
          expect(
            Navigator.of(tester.element(progress)),
            same(privateNavigator),
          );
          debugPrint('ADMIN_ANDROID_BUSY_BACK_READY');
          await tester.pump(const Duration(seconds: 2));
          expect(progress, findsOneWidget);
          expect(
            transport.requests.where((request) => request.$1 == 'update'),
            [('update', AdminNativeTransport.original)],
          );
          transport.updateResponse!.complete();
          await visible(find.text('Torna all’editor'));
          await tap(find.text('Torna all’editor'));
          await visible(name);
          expect(tester.element(editor), same(editorElement));
          await tap(find.byType(CustomBackButton));
          await visible(target);
        }
        if (backOnly) {
          expect(tester.takeException(), isNull);
          return;
        }
        await tap(find.text('Nuovo contributo'));
        await visible(name);
        final pickerOwner = tester
            .widget<AdminSubmissionEditorRoute>(editor)
            .viewModel;
        final originalSessionId = pickerOwner.sessionId;
        final originalAuthority = authOwner.authority;
        expect(originalSessionId, isNotNull);
        expect(originalAuthority, isNotNull);
        final addAsset = find.byKey(
          const ValueKey('admin_submission_add_asset'),
        );
        Future<void> requestNativePick(
          String? marker, {
          bool waitUntilPickerIsVisible = true,
        }) async {
          await tester.scrollUntilVisible(
            addAsset,
            220,
            scrollable: find
                .descendant(
                  of: find.byKey(
                    const ValueKey('admin_submission_editor_scroll'),
                  ),
                  matching: find.byType(Scrollable),
                )
                .first,
          );
          final previousExecution = pickerOwner.addAssetExecutionId;
          if (marker != null) debugPrint(marker);
          await tap(addAsset);
          await until(
            () => pickerOwner.addAssetExecutionId != previousExecution,
            'Native picker request admitted',
          );
          if (waitUntilPickerIsVisible) {
            await until(
              () => pickerOwner.pickerWaiting,
              'Native picker is pending',
            );
          }
        }

        await requestNativePick('ADMIN_ANDROID_PICKER_SELECT_READY');
        await until(
          () =>
              pickerOwner.stagedAssets.length == 1 &&
              !pickerOwner.pickerWaiting,
          'Selected media was attributed to the original draft. '
          '${pickerDiagnostics(pickerOwner)}',
          timeout: const Duration(seconds: 120),
        );
        final selectedDigest = pickerOwner.stagedAssets.single.digest;
        if (expectedPickerDigest.isNotEmpty) {
          expect(selectedDigest, expectedPickerDigest);
        }
        expect(pickerOwner.imageCount, 1);
        final draftBox = local.store.box<AdminSubmissionDraftEntity>();
        final stagedBox = local.store.box<AdminSubmissionStagedAssetEntity>();
        final originalDraft = draftBox.getAll().singleWhere(
          (draft) => draft.sessionId == originalSessionId,
        );
        final originalStagedAsset = stagedBox.getAll().singleWhere(
          (asset) => asset.sessionId == originalSessionId,
        );
        expect(originalDraft.accountId, AdminNativeTransport.original);
        expect(originalStagedAsset.accountId, AdminNativeTransport.original);
        expect(originalStagedAsset.digest, selectedDigest);

        if (!skipPickerCancel) {
          await requestNativePick('ADMIN_ANDROID_PICKER_CANCEL_READY');
          await until(
            () => !pickerOwner.pickerWaiting,
            'Native picker cancellation settled. '
            '${pickerDiagnostics(pickerOwner)}',
            timeout: const Duration(seconds: 120),
          );
          expect(pickerOwner.stagedAssets.single.digest, selectedDigest);
          expect(pickerOwner.imageCount, 1);
        }

        final authorityChanged = Completer<bool>();
        final appResumed = Completer<void>();
        var replaceForNativePicker = false;
        var replacementStarted = false;
        void observeNativePickerLifecycle(String phase) {
          if (!replaceForNativePicker) return;
          debugPrint(
            'ADMIN_OS_PICKER_LIFECYCLE_$phase '
            'waiting=${pickerOwner.pickerWaiting}',
          );
          if (!pickerOwner.pickerWaiting || replacementStarted) return;
          replacementStarted = true;
          unawaited(
            auth
                .recoverSession(
                  transport.sessionJson(AdminNativeTransport.successor),
                )
                .then((_) {
                  authOwner.reconcileLiveAuthority();
                  authorityChanged.complete(
                    !authOwner.ownsLiveAuthority(originalAuthority),
                  );
                }),
          );
        }

        lifecycle = AppLifecycleListener(
          onInactive: () => observeNativePickerLifecycle('INACTIVE'),
          onPause: () => observeNativePickerLifecycle('PAUSE'),
          onResume: () {
            if (replaceForNativePicker && !appResumed.isCompleted) {
              debugPrint('ADMIN_OS_PICKER_LIFECYCLE_RESUME');
              WidgetsBinding.instance.scheduleFrame();
              appResumed.complete();
            }
          },
        );
        replaceForNativePicker = true;
        await requestNativePick(null, waitUntilPickerIsVisible: false);
        final originalAuthorityRetired = await authorityChanged.future.timeout(
          const Duration(seconds: 20),
        );
        expect(originalAuthorityRetired, isTrue);
        // This marker is emitted only after the production auth owner confirms
        // the original grant is withdrawn. The host can now settle the picker.
        debugPrint('ADMIN_ANDROID_PICKER_RETIRE_READY');
        await appResumed.future.timeout(const Duration(seconds: 120));
        debugPrint('ADMIN_ANDROID_APP_RESUMED');
        await until(
          () => editor.evaluate().isEmpty,
          'Originating Editor retired after account replacement',
        );
        debugPrint('ADMIN_ANDROID_ORIGINAL_EDITOR_RETIRED');
        expect(
          stagedBox.getAll().where(
            (asset) => asset.accountId == AdminNativeTransport.original,
          ),
          hasLength(1),
        );
        expect(stagedBox.get(originalStagedAsset.id)?.digest, selectedDigest);
        expect(
          draftBox.getAll().where(
            (draft) => draft.sessionId == originalSessionId,
          ),
          hasLength(1),
        );

        await until(
          () =>
              dashboard.evaluate().isNotEmpty &&
              authOwner.authority?.accountId == AdminNativeTransport.successor,
          'Successor authority owns the replacement Dashboard',
        );
        debugPrint('ADMIN_ANDROID_SUCCESSOR_DASHBOARD_READY');
        await visible(target);
        final successorNewContribution = find.descendant(
          of: dashboard,
          matching: find.text('Nuovo contributo'),
        );
        await visible(successorNewContribution);
        debugPrint('ADMIN_ANDROID_SUCCESSOR_CONTROL_READY');
        expect(find.byKey(const ValueKey('admin_recovery_card')), findsNothing);
        debugPrint('ADMIN_ANDROID_SUCCESSOR_TAP_READY');
        await tap(successorNewContribution);
        debugPrint('ADMIN_ANDROID_SUCCESSOR_TAP_DONE');
        await visible(name);
        final successorOwner = tester
            .widget<AdminSubmissionEditorRoute>(editor)
            .viewModel;
        expect(successorOwner.stagedAssets, isEmpty);
        final successorAssetButton = find.byKey(
          const ValueKey('admin_submission_add_asset'),
        );
        await tester.scrollUntilVisible(
          successorAssetButton,
          220,
          scrollable: find
              .descendant(
                of: find.byKey(
                  const ValueKey('admin_submission_editor_scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        debugPrint('ADMIN_ANDROID_PICKER_SUCCESSOR_READY');
        await tap(successorAssetButton);
        await until(
          () => successorOwner.pickerWaiting,
          'Successor picker admitted',
        );
        await until(
          () =>
              successorOwner.stagedAssets.length == 1 &&
              !successorOwner.pickerWaiting,
          'New owner can complete a native pick after late settlement. '
          '${pickerDiagnostics(successorOwner)}',
          timeout: const Duration(seconds: 120),
        );
        expect(successorOwner.imageCount, 1);
        final successorDraft = draftBox.getAll().singleWhere(
          (draft) => draft.sessionId == successorOwner.sessionId,
        );
        final successorStagedAsset = stagedBox.getAll().singleWhere(
          (asset) => asset.sessionId == successorOwner.sessionId,
        );
        expect(successorDraft.accountId, AdminNativeTransport.successor);
        expect(successorStagedAsset.accountId, AdminNativeTransport.successor);
        expect(successorStagedAsset.sessionId, isNot(originalSessionId));
        expect(stagedBox.get(originalStagedAsset.id)?.digest, selectedDigest);

        expect(tester.takeException(), isNull);
      } finally {
        lifecycle?.dispose();
        final update = transport.updateResponse;
        if (update != null && !update.isCompleted) update.complete();
        await tester.pumpWidget(const SizedBox.shrink());
        await supabase.dispose();
        restoreReporting();
      }
    },
    skip: expectedPickerDigest.isEmpty && !backOnly,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
