import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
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
/// Run without defines for the routing and discard flow. On a disposable
/// emulator, `ADMIN_ANDROID_OS` asks an ADB driver to background or resume the
/// app at the `ADMIN_OS` markers. For `ADMIN_RESTART_PHASE=prepare`, preserve
/// installation data, force-stop the app after `ADMIN_OS_PICKER_RESTART_READY`,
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
        debugPrint('ADMIN_OS_PICKER_RESTART_READY');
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
                  editorSession: AdminEditorSession(),
                  imagePicker: picker,
                  auth: context.read<AdminAuthViewModel>(),
                ),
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
          () => owner.name == text && owner.hasDiscardableWork,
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
          final owner = tester
              .widget<AdminSubmissionEditorRoute>(editor)
              .viewModel;
          await until(
            () => owner.selectedAssets.length == 1 && owner.canRequestExit,
            'controlled photo admitted in the live editor',
          );
          expect(owner.selectedAssets.single.digest, pickerDigest);
          expect(owner.name, 'Restarted local fields');
          expect(owner.sessionId, isNotNull);
          await processMarker.writeAsString('$pid', flush: true);
          await File(
            '${restartDirectory.path}/editor-session',
          ).writeAsString(owner.sessionId!, flush: true);
          await tap(asset);
          await Completer<void>().future.timeout(const Duration(seconds: 45));
        }
        expect(editor, findsNothing);
        await tap(find.text('Nuovo contributo'));
        await visible(name);
        final owner = tester
            .widget<AdminSubmissionEditorRoute>(editor)
            .viewModel;
        expect(tester.widget<TextField>(name).controller?.text, isEmpty);
        expect(owner.selectedAssets, isEmpty);
        expect(
          owner.sessionId,
          isNot(
            await File(
              '${restartDirectory.path}/editor-session',
            ).readAsString(),
          ),
        );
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

      /// Saves and proves that Progress shows that Save as completed.
      Future<int> saveAndComplete(String label) async {
        final owner = tester
            .widget<AdminSubmissionEditorRoute>(editor)
            .viewModel;
        final save = find.widgetWithText(FilledButton, label);
        if (save.hitTestable().evaluate().isEmpty) {
          final decisions = find.byKey(const ValueKey('admin_open_decisions'));
          if (decisions.hitTestable().evaluate().isNotEmpty) {
            await tap(decisions);
          }
        }
        if (save.evaluate().isNotEmpty) await tester.ensureVisible(save);
        await tap(save);
        await until(
          () => progress.evaluate().isNotEmpty,
          'Save Progress opened',
        );
        await visible(find.textContaining('Contributo salvato.'));
        final shown = tester.widget<AdminSubmissionSaveProgressScreen>(
          progress,
        );
        expect(shown.sessionId, owner.sessionId);
        expect(shown.attemptId, owner.saveExecutionId);
        expect(owner.savePhase, AdminSavePhase.completed);
        expect(owner.recoveryState, AdminEditorRecoveryState.none);
        expect(owner.recoveryObservation, isNull);
        return shown.attemptId!;
      }

      await editName('Native update');
      await tester.pump();
      await saveAndComplete('Salva modifiche');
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
      await editName('Unsaved native fields');
      await tap(editorBack);
      final dirty = find.byType(UnsavedChangesDialog);
      await visible(find.text('Annulla'));
      expect(Navigator.of(tester.element(dirty)), same(privateNavigator));
      await tap(find.text('Annulla'));
      await visible(name);
      expect(
        tester.widget<TextField>(name).controller?.text,
        'Unsaved native fields',
      );
      await tap(editorBack);
      await tap(find.text('Esci senza salvare'));
      await waitForEditorDeparture();
      await visible(updated);
      await tap(updated);
      await visible(name);
      final reopened = tester
          .widget<AdminSubmissionEditorRoute>(editor)
          .viewModel;
      await until(
        () => reopened.hasLoadedDetail,
        'Reopened remote fields loaded',
      );
      expect(tester.widget<TextField>(name).controller?.text, 'Native update');
      await tap(editorBack);
      await waitForEditorDeparture();

      // A new submission: Create, then an Update of the adopted target. The
      // transport keeps the earlier row, so later steps are unaffected.
      final beforeCreate = transport.requests.length;
      final updatesBeforeCreate = transport.updates.length;
      await tap(find.text('Nuovo contributo'));
      await editName('Native create');
      final city = find.widgetWithText(TextField, 'Città');
      await tester.ensureVisible(city);
      await tester.enterText(city, 'Campobasso');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      final createElement = tester.element(editor);
      final creating = tester
          .widget<AdminSubmissionEditorRoute>(editor)
          .viewModel;
      final createSession = creating.sessionId;
      final createAttempt = await saveAndComplete('Crea contributo');
      expect(creating.submissionId, AdminNativeTransport.createdId);
      expect(creating.sessionId, createSession);
      await tap(find.text('Torna all’editor'));
      await visible(name);
      expect(tester.element(editor), same(createElement));
      await editName('Native create updated');
      final updateAttempt = await saveAndComplete('Salva modifiche');
      expect(updateAttempt, greaterThan(createAttempt));
      expect(creating.submissionId, AdminNativeTransport.createdId);
      expect(creating.sessionId, createSession);
      expect(
        transport.requests
            .skip(beforeCreate)
            .map((request) => request.$1)
            .where((operation) => operation != 'list'),
        // Each Save ends with its refresh of the saved row.
        ['create', 'getById', 'update', 'getById'],
      );
      expect(transport.updates.skip(updatesBeforeCreate), [
        (AdminNativeTransport.createdId, AdminNativeTransport.createdAt),
      ]);
      await tap(find.text('Torna all’editor'));
      await visible(name);
      expect(tester.element(editor), same(createElement));
      await tap(editorBack);
      await waitForEditorDeparture();
      await visible(updated);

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
      expect(tester.widget<TextField>(name).controller?.text, 'Native update');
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
      final dateDialog = find.byType(DatePickerDialog);
      await until(
        () => dateDialog.evaluate().isNotEmpty,
        'public date picker visible',
      );
      expect(
        Navigator.of(tester.element(dateDialog)),
        same(Navigator.of(tester.element(publicForm), rootNavigator: true)),
      );
      await tap(find.descendant(of: dateDialog, matching: find.text('Cancel')));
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
