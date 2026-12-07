import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoButton, CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/admin_submission_draft_entity.dart';
import 'package:moliseis/data/data-sources/admin_submission_staged_asset_entity.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/generated/objectbox.g.dart' show openStore;
import 'package:moliseis/main.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/route_error_screen.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/geo_map/widgets/geo_map_location_picker.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/ui/sync/widgets/sync_screen.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/support/admin_native_transport.dart';
import '../test/support/command_test_support.dart';
import '../test/support/fake_cache_manager.dart';
import '../test/support/fake_image_picker.dart';
import '../test/support/mock_logger.dart';
import '../test/support/objectbox_test_store.dart';
import '../test/support/test_image_files.dart';

/// Production routing, Auth, repositories, Sync and native ObjectBox with
/// controlled Supabase responses and telemetry disabled.
///
/// Run without defines for the routing and checkpoint flow. On a disposable
/// emulator, `ADMIN_ANDROID_OS` asks an ADB driver to background or resume the
/// app at the `ADMIN_OS` markers. For `ADMIN_RESTART_PHASE=prepare`, preserve
/// installation data, force-stop the app after `ADMIN_OS_CHECKPOINT_READY`,
/// verify its PID is gone, then run `ADMIN_RESTART_PHASE=resume` on that same
/// installation. The restart phases use a controlled image source.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const exerciseAndroidOs = bool.fromEnvironment('ADMIN_ANDROID_OS');
  const restartPhase = String.fromEnvironment('ADMIN_RESTART_PHASE');
  const controlledPicker = restartPhase != '';

  testWidgets('Workspace survives local routes and retires for Sync', (
    tester,
  ) async {
    final firstSyncResponse = Completer<void>();
    final transport = AdminNativeTransport()
      ..failSync = true
      ..syncResponse = firstSyncResponse;
    final support = await getApplicationSupportDirectory();
    final restartDirectory = Directory('${support.path}/admin-native-restart');
    final files = TestImageFiles.create();
    addTearDown(files.dispose);
    final controlledImage = files.createPng();
    final pickerDigest = sha1
        .convert(await controlledImage.readAsBytes())
        .toString();
    var pickCount = 0;
    final picker = FakeImagePicker(
      onPickImage: () {
        if (restartPhase != 'prepare') {
          throw StateError('Unexpected picker invocation after relaunch');
        }
        if (pickCount++ == 0) return Future.value(controlledImage);
        debugPrint('ADMIN_OS_CHECKPOINT_READY');
        return Completer<XFile?>().future;
      },
    );
    final processMarker = File('${restartDirectory.path}/process-id');
    final local = restartPhase.isEmpty
        ? await TestObjectBoxEnvironment.create()
        : null;
    if (local != null) addTearDown(local.dispose);
    if (restartPhase == 'prepare') {
      await restartDirectory.create();
    } else if (restartPhase == 'resume') {
      expect(await processMarker.readAsString(), isNot('$pid'));
    } else {
      expect(restartPhase, isEmpty);
    }
    final store =
        local?.store ?? await openStore(directory: restartDirectory.path);
    if (local == null) addTearDown(store.close);
    final logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
    final settings = SettingsRepositoryImpl(
      SettingsLocalDataSource(store, logger: logger),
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
    addTearDown(supabase.dispose);
    await supabase.client.auth.recoverSession(
      transport.sessionJson(AdminNativeTransport.original),
    );
    final consent = SetCrashReportingUseCase(
      settingsRepository: settings,
      sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
      initiallyEnabled: false,
      closeSentry: () async {},
    );
    try {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ...providers(
              logger,
              supabase,
              TestObjectBox(store),
              transport.client,
              settings,
              FakeCacheManager(),
              consent,
            ),
            if (controlledPicker)
              ChangeNotifierProvider<AdminSubmissionEditorViewModel>(
                create: (context) => AdminSubmissionEditorViewModel(
                  repository: context.read(),
                  contentSubmissionRepository: context.read(),
                  draftSession: context.read(),
                  imagePicker: picker,
                )..bindAuth(context.read<AdminAuthViewModel>()),
              ),
          ],
          child: const MoliseIsApp(),
        ),
      );
      Future<void> until(bool Function() condition, String reason) async {
        final clock = Stopwatch()..start();
        while (!condition() && clock.elapsed < const Duration(seconds: 20)) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final errors = logger.calls
            .where((call) => call.error != null)
            .map((call) => (call.event.runtimeType, call.error.runtimeType));
        if (!condition()) {
          final labels = tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .whereType<String>()
              .take(18)
              .toList();
          fail(
            '$reason. Diagnostics: $errors. '
            'Requests: ${transport.requests}. Visible labels: $labels',
          );
        }
      }

      Future<void> visible(Finder finder) => until(
        () => finder.hitTestable().evaluate().isNotEmpty,
        'visible $finder',
      );
      Future<void> tap(Finder finder) async {
        await until(() => finder.evaluate().isNotEmpty, 'mounted $finder');
        if (finder.hitTestable().evaluate().isEmpty) {
          await tester.ensureVisible(finder);
        }
        await visible(finder);
        await tester.tap(finder);
        await tester.pump();
      }

      final explore = find.byType(ExploreScreen);
      final dashboard = find.byType(AdminDashboardScreen);
      final settingsPage = find.byType(SettingsScreen);
      final editor = find.byType(AdminSubmissionEditorRoute);
      final progress = find.byType(AdminSubmissionSaveProgressScreen);
      final dashboardBack = find.descendant(
        of: dashboard,
        matching: find.byType(CustomBackButton),
      );
      final editorBack = find.descendant(
        of: editor,
        matching: find.byType(CustomBackButton),
      );
      final target = find.widgetWithText(
        AdminSubmissionListItem,
        'Disposable place',
      );
      final updated = find.widgetWithText(
        AdminSubmissionListItem,
        'Native update',
      );
      Future<void> waitForEditorDeparture() => until(
        () =>
            editor.evaluate().isEmpty &&
            dashboard.evaluate().length == 1 &&
            ModalRoute.of(tester.element(dashboard))?.isCurrent == true,
        'outgoing Editor removed and Dashboard current',
      );

      if (restartPhase != 'resume') {
        await visible(find.text('Aggiornamento dei contenuti in corso...'));
        firstSyncResponse.complete();
        await visible(find.text('Riprova'));
        expect(find.byType(SyncScreen), findsOneWidget);
        expect(transport.requests, isEmpty);
        transport.failSync = false;
        await tap(find.text('Riprova'));
        await visible(find.text('Molise Is'));
        await until(
          () => explore.evaluate().isNotEmpty,
          'startup returned to Explore',
        );
        expect(
          settings.contentSyncCursorAt,
          DateTime.parse(AdminNativeTransport.cursor),
        );
        expect(transport.syncCalls, 2);
      } else {
        firstSyncResponse.complete();
        expect(transport.requests, isEmpty);
        expect(editor, findsNothing);
      }
      await until(() => explore.evaluate().isNotEmpty, 'Home is displayed');
      final rootContext = tester.element(explore);
      final router = GoRouter.of(rootContext);
      await tap(find.byTooltip('Altro'));
      await tap(find.text('Impostazioni'));
      await until(() => settingsPage.evaluate().isNotEmpty, 'Settings opened');
      final retainedSettings = tester.element(settingsPage);
      final workspaceEntry = find.descendant(
        of: settingsPage,
        matching: find.text('Area redazione'),
      );
      Future<void> openWorkspace() async {
        await until(() {
          if (settingsPage.evaluate().length != 1 ||
              dashboard.evaluate().isNotEmpty ||
              editor.evaluate().isNotEmpty) {
            return false;
          }
          return ModalRoute.of(tester.element(settingsPage))?.isCurrent == true;
        }, 'Settings owns the current route');
        await tester.scrollUntilVisible(
          workspaceEntry,
          160,
          scrollable: find
              .descendant(of: settingsPage, matching: find.byType(Scrollable))
              .first,
        );
        await tap(workspaceEntry);
      }

      await openWorkspace();
      await until(
        () => transport.userLookups == 1,
        'fresh online lookup started',
      );
      expect(router.state.uri.path, RoutePaths.admin);
      expect(dashboard, findsNothing);
      expect(transport.requests, isEmpty);
      transport.verification.complete();
      final name = find.widgetWithText(TextField, 'Luogo o evento');
      Future<void> editName(String text) async {
        await visible(name);
        await until(() {
          if (editor.evaluate().length != 1) return false;
          final route = ModalRoute.of(tester.element(editor));
          return route?.isCurrent == true &&
              route?.animation?.isCompleted == true;
        }, 'Editor route current and visible');
        final owner = tester
            .widget<AdminSubmissionEditorRoute>(editor)
            .viewModel;
        await until(
          () =>
              owner.canRequestExit &&
              (!owner.isEditMode || owner.hasLoadedDetail),
          'Editor ready to accept the edit',
        );
        await tester.enterText(name, text);
        await until(
          () => owner.name == text && owner.hasUncheckpointedChanges,
          'Editor accepted the input',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        final popScope = find.descendant(
          of: editor,
          matching: find.byWidgetPredicate(
            (widget) => widget is PopScope<Object?> && !widget.canPop,
          ),
        );
        await until(
          () => popScope.evaluate().isNotEmpty,
          'dirty Back guard rendered',
        );
      }

      if (restartPhase.isNotEmpty) {
        final drafts = store.box<AdminSubmissionDraftEntity>();
        final staged = store.box<AdminSubmissionStagedAssetEntity>();
        if (restartPhase == 'prepare') {
          await tap(find.text('Nuovo contributo'));
          await visible(name);
          await editName('Restarted local fields');
          final asset = find.byKey(
            const ValueKey('admin_submission_add_asset'),
          );
          final scrollable = find
              .descendant(
                of: find.byKey(
                  const ValueKey('admin_submission_editor_scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first;
          await tester.scrollUntilVisible(asset, 250, scrollable: scrollable);
          await tap(asset);
          await until(() => staged.count() == 1, 'controlled photo staged');
          final owner = tester
              .widget<AdminSubmissionEditorRoute>(editor)
              .viewModel;
          await until(() => owner.canRequestExit, 'staging operation settled');
          await tester.scrollUntilVisible(asset, 250, scrollable: scrollable);
          final draft = drafts.getAll().single;
          final descriptor = staged.getAll().single;
          expect(draft.accountId, descriptor.accountId);
          expect(draft.sessionId, descriptor.sessionId);
          expect(draft.payload, contains('Restarted local fields'));
          final file = File(
            '${support.path}/admin_submission/staged/${descriptor.relativePath}',
          );
          expect(
            sha1.convert(await file.readAsBytes()).toString(),
            pickerDigest,
          );
          await processMarker.writeAsString('$pid', flush: true);
          await File(
            '${restartDirectory.path}/draft-session',
          ).writeAsString(draft.sessionId, flush: true);
          await tap(asset);
          await Completer<void>().future.timeout(const Duration(seconds: 45));
        }
        await tap(find.text('Riprendi'));
        await visible(name);
        expect(
          tester.widget<TextField>(name).controller?.text,
          'Restarted local fields',
        );
        final draft = drafts.getAll().single;
        expect(draft.accountId, AdminNativeTransport.original);
        expect(
          draft.sessionId,
          await File('${restartDirectory.path}/draft-session').readAsString(),
        );
        final descriptor = staged.getAll().single;
        expect(descriptor.accountId, draft.accountId);
        expect(descriptor.sessionId, draft.sessionId);
        final file = File(
          '${support.path}/admin_submission/staged/${descriptor.relativePath}',
        );
        expect(sha1.convert(await file.readAsBytes()).toString(), pickerDigest);
        expect(
          transport.requests,
          everyElement(('list', AdminNativeTransport.original)),
        );
        await supabase.client.auth.recoverSession(
          transport.sessionJson(AdminNativeTransport.successor),
        );
        await until(() => editor.evaluate().isEmpty, 'original Editor retired');
        router.go(RoutePaths.settings);
        await openWorkspace();
        await visible(target);
        expect(find.text('Riprendi'), findsNothing);
        expect(drafts.getAll().single.sessionId, draft.sessionId);
        expect(staged.getAll().single.id, descriptor.id);
        await supabase.client.auth.recoverSession(
          transport.sessionJson(AdminNativeTransport.original),
        );
        router.go(RoutePaths.settings);
        await openWorkspace();
        await tap(find.text('Riprendi'));
        await visible(name);
        expect(
          tester.widget<TextField>(name).controller?.text,
          'Restarted local fields',
        );
        expect(drafts.getAll().single.sessionId, draft.sessionId);
        expect(staged.getAll().single.id, descriptor.id);
        expect(sha1.convert(await file.readAsBytes()).toString(), pickerDigest);
        expect(
          transport.requests.where((request) => request.$1 != 'list'),
          isEmpty,
        );
        return;
      }
      await tap(target);
      await visible(name);
      final editorElement = tester.element(editor);
      final privateNavigator = Navigator.of(editorElement);
      expect(
        privateNavigator,
        isNot(same(Navigator.of(editorElement, rootNavigator: true))),
      );
      await editName('Native update');
      await tester.pump();
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      if (save.hitTestable().evaluate().isEmpty) {
        final decisions = find.byKey(const ValueKey('admin_open_decisions'));
        if (decisions.hitTestable().evaluate().isNotEmpty) await tap(decisions);
      }
      if (save.evaluate().isNotEmpty) await tester.ensureVisible(save);
      await tap(save);
      await until(() => progress.evaluate().isNotEmpty, 'Save Progress opened');
      expect(Navigator.of(tester.element(progress)), same(privateNavigator));
      expect(router.state.uri.path, RoutePaths.admin);
      await tap(find.text('Torna all’editor'));
      await visible(name);
      expect(tester.element(editor), same(editorElement));
      expect(transport.requests.where((request) => request.$1 == 'update'), [
        ('update', AdminNativeTransport.original),
      ]);
      final readsBeforeBack = transport.requests
          .where((request) => request.$1 == 'list')
          .length;
      await tap(editorBack);
      await waitForEditorDeparture();
      await visible(updated);
      expect(
        transport.requests.where((request) => request.$1 == 'list').length,
        greaterThan(readsBeforeBack),
      );
      await tap(updated);
      await visible(name);
      await editName('Native checkpoint');
      await tap(editorBack);
      final dirty = find.byType(UnsavedChangesDialog);
      await visible(find.text('Salva ed esci'));
      expect(Navigator.of(tester.element(dirty)), same(privateNavigator));
      await tap(find.text('Salva ed esci'));
      await waitForEditorDeparture();
      await visible(updated);
      final draftBox = store.box<AdminSubmissionDraftEntity>();
      final draft = draftBox.getAll().single;
      expect(draft.accountId, AdminNativeTransport.original);
      expect(draft.submissionId, 42);
      expect(draft.payload, contains('Native checkpoint'));
      await tap(updated);
      await visible(name);
      expect(
        tester.widget<TextField>(name).controller?.text,
        'Native checkpoint',
      );
      await editName('Discard this change');
      await tap(editorBack);
      await tap(find.text('Esci senza salvare'));
      await waitForEditorDeparture();
      await visible(updated);
      expect(draftBox.getAll().single.sessionId, draft.sessionId);
      expect(draftBox.getAll().single.payload, draft.payload);
      await tap(dashboardBack);
      await visible(find.text('Impostazioni'));
      expect(tester.element(settingsPage), same(retainedSettings));
      expect(ModalRoute.of(retainedSettings)?.isCurrent, isTrue);

      if (exerciseAndroidOs) {
        await openWorkspace();
        await tap(updated);
        await visible(name);
        final beforeBackground = tester.element(editor);
        final pause = Completer<void>();
        final resume = Completer<void>();
        var loseAuthority = false;
        var replacementStarted = false;
        final authorityLost = Completer<void>();
        // A pause can arrive before the test starts waiting for replacement.
        authorityLost.future.ignore();
        final revokedResume = Completer<void>();
        final lifecycle = AppLifecycleListener(
          onPause: () {
            if (loseAuthority) {
              if (replacementStarted) return;
              replacementStarted = true;
              unawaited(() async {
                try {
                  await supabase.client.auth.recoverSession(
                    transport.sessionJson(
                      AdminNativeTransport.original,
                      admin: false,
                    ),
                  );
                  debugPrint('ADMIN_OS_AUTH_REPLACED');
                  authorityLost.complete();
                } on Object catch (error, stackTrace) {
                  // Platform callbacks can run outside the test's error zone.
                  authorityLost.completeError(error, stackTrace);
                }
              }());
            } else if (!pause.isCompleted) {
              pause.complete();
              debugPrint('ADMIN_OS_CONTINUOUS_PAUSED');
            }
          },
          onResume: () {
            if (loseAuthority && !revokedResume.isCompleted) {
              revokedResume.complete();
            } else if (pause.isCompleted && !resume.isCompleted) {
              resume.complete();
            }
          },
        );
        try {
          debugPrint('ADMIN_OS_CONTINUOUS_READY');
          await resume.future.timeout(const Duration(seconds: 35));
          await visible(name);
          expect(tester.element(editor), same(beforeBackground));
          final requests = transport.requests.length;
          loseAuthority = true;
          debugPrint('ADMIN_OS_REVOKE_READY');
          await authorityLost.future.timeout(const Duration(seconds: 35));
          await revokedResume.future.timeout(const Duration(seconds: 35));
          await until(() => editor.evaluate().isEmpty, 'resume retired Editor');
          expect(dashboard, findsNothing);
          expect(transport.requests, hasLength(requests));
          expect(
            draftBox.getAll().single.accountId,
            AdminNativeTransport.original,
          );
          await supabase.client.auth.recoverSession(
            transport.sessionJson(AdminNativeTransport.original),
          );
          router.go(RoutePaths.settings);
          await visible(find.text('Impostazioni'));
        } finally {
          lifecycle.dispose();
        }
      }

      router.go(RoutePaths.settings);
      await until(
        () =>
            router
                .routerDelegate
                .currentConfiguration
                .matches
                .first
                .matchedLocation ==
            RoutePaths.settings,
        'standalone Settings is the public base for Sync',
      );
      await openWorkspace();
      await tap(updated);
      await visible(name);
      final editorContext = tester.element(editor);
      final sync = editorContext.read<SyncViewModel>();
      final syncEditorNavigator = Navigator.of(editorContext);
      final locationAction = find.text('Seleziona sulla mappa');
      final formScroll = find
          .descendant(
            of: find.byKey(const ValueKey('admin_submission_editor_scroll')),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        locationAction,
        220,
        scrollable: formScroll,
      );
      await tap(locationAction);
      final locationPicker = find.byType(GeoMapLocationPicker);
      await until(
        () => locationPicker.evaluate().isNotEmpty,
        'private map visible',
      );
      expect(
        Navigator.of(tester.element(locationPicker)),
        same(syncEditorNavigator),
      );
      final activeSyncResponse = Completer<void>();
      transport.syncResponse = activeSyncResponse;
      sync.sync.run(true);
      await visible(find.text('Aggiornamento dei contenuti in corso...'));
      await until(
        () => editor.evaluate().isEmpty && dashboard.evaluate().isEmpty,
        'Sync retired private Workspace',
      );
      expect(locationPicker, findsNothing);
      activeSyncResponse.complete();
      await visible(find.text('Impostazioni'));
      expect(transport.syncCalls, 3);
      expect(router.state.uri.path, RoutePaths.settings);

      final auth = supabase.client.auth;
      final beforeSwitch = transport.requests.length;
      await auth.recoverSession(
        transport.sessionJson(AdminNativeTransport.successor),
      );
      await openWorkspace();
      expect(find.byKey(const ValueKey('admin_recovery_card')), findsNothing);
      await tap(updated);
      await visible(name);
      expect(tester.widget<TextField>(name).controller?.text, 'Native update');
      expect(draftBox.get(draft.id)?.payload, draft.payload);
      expect(
        transport.requests.skip(beforeSwitch),
        everyElement(
          anyOf(
            ('list', AdminNativeTransport.successor),
            ('getById', AdminNativeTransport.successor),
          ),
        ),
      );
      await auth.recoverSession(
        transport.sessionJson(AdminNativeTransport.original),
      );
      await until(() => editor.evaluate().isEmpty, 'successor Editor retired');
      router.go(RoutePaths.settings);
      await openWorkspace();
      await tap(updated);
      await visible(name);
      expect(
        tester.widget<TextField>(name).controller?.text,
        'Native checkpoint',
      );
      expect(draftBox.get(draft.id)?.sessionId, draft.sessionId);
      expect(draftBox.get(draft.id)?.payload, draft.payload);
      await tap(editorBack);
      await waitForEditorDeparture();
      await visible(updated);
      final pushedDashboard = tester.element(dashboard);
      router.go(RoutePaths.admin);
      final workspace = find.byType(AdminWorkspaceScreen);
      await until(() {
        if (pushedDashboard.mounted || workspace.evaluate().length != 1) {
          return false;
        }
        final route = ModalRoute.of(tester.element(workspace));
        return route?.isFirst == true &&
            route?.isCurrent == true &&
            route?.animation?.isCompleted == true;
      }, 'standalone Workspace replaced the pushed presentation');
      await visible(updated);
      await tap(dashboardBack);
      await until(
        () => explore.evaluate().isNotEmpty,
        'standalone Home fallback',
      );
      expect(router.state.uri.path, RoutePaths.home);
      final beforePublic = transport.requests.length;
      router.go(RoutePaths.contentSubmission);
      final publicForm = find.byType(ContentSubmissionScreen);
      await until(
        () => publicForm.evaluate().isNotEmpty,
        'public form visible',
      );
      final publicEditEvent = find.descendant(
        of: find.widgetWithText(Row, 'È un evento?'),
        matching: find.byType(Checkbox),
      );
      final publicScroll = find
          .descendant(of: publicForm, matching: find.byType(Scrollable))
          .first;
      await tester.scrollUntilVisible(
        publicEditEvent,
        200,
        scrollable: publicScroll,
      );
      await tap(publicEditEvent);
      final dateChoice = find.widgetWithText(
        InputChip,
        'Seleziona data di inizio',
      );
      await tester.scrollUntilVisible(
        dateChoice,
        200,
        scrollable: publicScroll,
      );
      await tap(dateChoice);
      final cupertino =
          Platform.isIOS &&
          tester.element(publicForm).windowSizeClass.isCompact;
      final dateDialog = cupertino
          ? find.byWidgetPredicate(
              (widget) =>
                  widget is CupertinoDatePicker &&
                  widget.mode == CupertinoDatePickerMode.date,
            )
          : find.byType(DatePickerDialog);
      await until(
        () => dateDialog.evaluate().isNotEmpty,
        'public date picker visible',
      );
      expect(
        Navigator.of(tester.element(dateDialog)),
        same(Navigator.of(tester.element(publicForm), rootNavigator: true)),
      );
      await tap(
        cupertino
            ? find.widgetWithText(CupertinoButton, 'Annulla')
            : find.descendant(of: dateDialog, matching: find.text('Cancel')),
      );
      await until(
        () => dateDialog.evaluate().isEmpty,
        'public picker dismissed',
      );
      expect(publicForm, findsOneWidget);
      expect(transport.requests, hasLength(beforePublic));
      router.go(RoutePaths.home);
      await tap(find.text('Esci senza salvare'));
      await until(
        () => explore.evaluate().isNotEmpty,
        'public flow returned Home',
      );
      for (final obsolete in [
        '/admin/login',
        '/admin/submissions/new',
        '/admin/submissions/save-progress',
      ]) {
        router.go(obsolete);
        await until(
          () => find.byType(RouteErrorScreen).evaluate().isNotEmpty,
          'ordinary error for $obsolete',
        );
        expect(editor, findsNothing);
        expect(progress, findsNothing);
      }
      final beforeDenial = transport.requests.length;
      transport.denyAdmin = true;
      router.go(RoutePaths.admin);
      await visible(find.textContaining('Impossibile verificare l’accesso'));
      expect(dashboard, findsNothing);
      expect(editor, findsNothing);
      expect(transport.requests.skip(beforeDenial), [
        ('list', AdminNativeTransport.original),
      ]);
      expect(tester.takeException(), isNull);
    } finally {
      final pendingSync = transport.syncResponse;
      if (pendingSync != null && !pendingSync.isCompleted) {
        pendingSync.complete();
      }
      if (!transport.verification.isCompleted) {
        transport.verification.complete();
      }
      await tester.pumpWidget(const SizedBox.shrink());
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
