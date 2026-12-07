import 'dart:async';
import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoButton, CupertinoDatePicker, CupertinoDatePickerMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/main.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/event/widgets/events_screen.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/logging/log_event.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/support/admin_native_transport.dart';
import '../test/support/fake_cache_manager.dart';
import '../test/support/mock_logger.dart';
import '../test/support/objectbox_test_store.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'private surfaces, retired feedback and Admin preserve public routes',
    (tester) async {
      final transport = AdminNativeTransport();
      final local = await TestObjectBoxEnvironment.create();
      addTearDown(local.dispose);
      final logger = MockLogger();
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
                TestObjectBox(local.store),
                transport.client,
                settings,
                FakeCacheManager(),
                consent,
              ),
            ],
            child: const MoliseIsApp(),
          ),
        );

        Future<void> waitFor(bool Function() condition, String label) async {
          final timer = Stopwatch()..start();
          while (!condition() && timer.elapsed < const Duration(seconds: 20)) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          if (!condition()) fail('Timed out waiting for $label');
        }

        Future<void> tap(Finder finder) async {
          await waitFor(() => finder.evaluate().isNotEmpty, '$finder mounted');
          if (finder.hitTestable().evaluate().isEmpty) {
            await tester.ensureVisible(finder);
          }
          await waitFor(
            () => finder.hitTestable().evaluate().isNotEmpty,
            '$finder hit-testable',
          );
          await tester.tap(finder);
          await tester.pump();
        }

        await waitFor(
          () => find.byType(ExploreScreen).evaluate().isNotEmpty,
          'initial Explore route',
        );
        final router = GoRouter.of(tester.element(find.byType(ExploreScreen)));
        final dashboard = find.byType(AdminDashboardScreen);
        final editor = find.byType(AdminSubmissionEditorRoute);
        final dashboardBack = find.descendant(
          of: dashboard,
          matching: find.byType(CustomBackButton),
        );
        final editorBack = find.descendant(
          of: editor,
          matching: find.byType(CustomBackButton),
        );
        final settingsPage = find.byType(SettingsScreen);
        final eventsPage = find.byType(EventsScreen);
        final target = find.widgetWithText(
          AdminSubmissionListItem,
          'Disposable place',
        );

        router.go(RoutePaths.events);
        await waitFor(() => eventsPage.evaluate().isNotEmpty, 'Events branch');
        final eventsIdentity = tester.element(eventsPage);
        unawaited(router.push(RoutePaths.settings));
        await waitFor(() => settingsPage.evaluate().isNotEmpty, 'Settings');
        final settingsIdentity = tester.element(settingsPage);
        final settingsRoute = ModalRoute.of(settingsIdentity);

        Future<void> enterWorkspace() async {
          await waitFor(
            () =>
                settingsPage.evaluate().length == 1 &&
                ModalRoute.of(tester.element(settingsPage))?.isCurrent ==
                    true &&
                dashboard.evaluate().isEmpty &&
                editor.evaluate().isEmpty,
            'current Settings route after any outgoing Workspace',
          );
          await tap(
            find.descendant(
              of: settingsPage,
              matching: find.text('Area redazione'),
            ),
          );
          await waitFor(
            () => transport.userLookups > 0,
            'production Admin verification',
          );
          await tester.pump();
          if (!transport.verification.isCompleted) {
            transport.verification.complete();
          }
          await waitFor(() => dashboard.evaluate().isNotEmpty, 'Dashboard');
        }

        Future<void> openSubmission() async {
          await tap(target);
          await waitFor(() {
            if (editor.evaluate().length != 1) return false;
            final element = tester.element(editor);
            final route = ModalRoute.of(element);
            final owner =
                (element.widget as AdminSubmissionEditorRoute).viewModel;
            return route?.isCurrent == true &&
                route?.animation?.isCompleted == true &&
                owner.hasLoadedDetail;
          }, 'current Editor with loaded submission detail');
        }

        Future<void> revealReject(Finder reject) async {
          if (reject.evaluate().isEmpty) {
            final actions = find.byKey(
              const ValueKey('admin_secondary_toggle'),
            );
            await waitFor(
              () => actions.evaluate().isNotEmpty,
              'secondary Admin actions',
            );
            await tap(actions);
          }
          await waitFor(
            () => reject.evaluate().isNotEmpty,
            'moderation action',
          );
          await tester.ensureVisible(reject);
        }

        Future<void> switchAccount(
          String account, {
          required Element oldDashboard,
          required Element oldEditor,
          required bool Function() authorityIsLive,
        }) async {
          await supabase.client.auth.recoverSession(
            transport.sessionJson(account),
          );
          await tester.pump();
          await tester.pump();
          await waitFor(
            () =>
                !oldEditor.mounted &&
                !oldDashboard.mounted &&
                !authorityIsLive(),
            'originating private Workspace retirement',
          );
        }

        await enterWorkspace();
        await openSubmission();
        final privateNavigator = Navigator.of(tester.element(editor));
        expect(
          privateNavigator,
          isNot(
            same(Navigator.of(tester.element(editor), rootNavigator: true)),
          ),
        );

        final eventToggle = find.descendant(
          of: editor,
          matching: find.widgetWithText(Row, 'È un evento?'),
        );
        final eventCheckbox = find.descendant(
          of: eventToggle,
          matching: find.byType(Checkbox),
        );
        await tester.ensureVisible(eventCheckbox);
        await tap(eventCheckbox);
        final cupertino =
            Platform.isIOS && tester.element(editor).windowSizeClass.isCompact;
        final dateChip = find.text('Seleziona data di inizio');
        await tester.ensureVisible(dateChip);
        await tap(dateChip);
        final dateDialog = cupertino
            ? find.byWidgetPredicate(
                (widget) =>
                    widget is CupertinoDatePicker &&
                    widget.mode == CupertinoDatePickerMode.date,
              )
            : find.byType(DatePickerDialog);
        await waitFor(
          () => dateDialog.evaluate().isNotEmpty,
          'private date picker',
        );
        expect(
          Navigator.of(tester.element(dateDialog)),
          same(privateNavigator),
        );
        await tap(
          cupertino
              ? find.widgetWithText(CupertinoButton, 'Annulla')
              : find.descendant(of: dateDialog, matching: find.text('Cancel')),
        );
        await waitFor(() => dateDialog.evaluate().isEmpty, 'date dismissal');
        expect(editor, findsOneWidget);

        await tap(dateChip);
        await waitFor(() => dateDialog.evaluate().isNotEmpty, 'date selection');
        await tap(
          cupertino
              ? find.widgetWithText(CupertinoButton, 'Conferma')
              : find.descendant(of: dateDialog, matching: find.text('OK')),
        );
        await waitFor(
          () => dateDialog.evaluate().isEmpty,
          'date confirmation dismissed',
        );
        await waitFor(
          () => find.text('Seleziona ora di inizio').evaluate().isNotEmpty,
          'time action after date selection',
        );
        await tap(find.text('Seleziona ora di inizio'));
        final timeDialog = cupertino
            ? find.byWidgetPredicate(
                (widget) =>
                    widget is CupertinoDatePicker &&
                    widget.mode == CupertinoDatePickerMode.time,
              )
            : find.byType(TimePickerDialog);
        await waitFor(
          () => timeDialog.evaluate().isNotEmpty,
          'private time picker',
        );
        expect(
          Navigator.of(tester.element(timeDialog)),
          same(privateNavigator),
        );
        await tap(
          cupertino
              ? find.widgetWithText(CupertinoButton, 'Annulla')
              : find.descendant(of: timeDialog, matching: find.text('Cancel')),
        );
        await waitFor(() => timeDialog.evaluate().isEmpty, 'time dismissal');
        expect(editor, findsOneWidget);

        await tap(editorBack);
        await waitFor(
          () => find.byType(UnsavedChangesDialog).evaluate().isNotEmpty,
          'dirty exit decision',
        );
        await tap(find.text('Esci senza salvare'));
        await waitFor(() {
          if (editor.evaluate().isNotEmpty ||
              dashboard.evaluate().length != 1) {
            return false;
          }
          final route = ModalRoute.of(tester.element(dashboard));
          return route?.isCurrent == true &&
              route?.animation?.isCompleted == true &&
              dashboardBack.hitTestable().evaluate().isNotEmpty;
        }, 'outgoing Editor removed and Dashboard current');
        await tap(dashboardBack);
        await waitFor(
          () => settingsRoute?.isCurrent == true,
          'ordinary Workspace departure to retained Settings',
        );
        expect(tester.element(settingsPage), same(settingsIdentity));
        expect(
          ModalRoute.of(tester.element(settingsPage)),
          same(settingsRoute),
        );
        expect(router.state.uri.path, RoutePaths.settings);
        router.pop();
        await waitFor(
          () => eventsPage.evaluate().isNotEmpty,
          'Events branch restored',
        );
        expect(router.state.uri.path, RoutePaths.events);
        expect(tester.element(eventsPage), same(eventsIdentity));

        unawaited(router.push(RoutePaths.settings));
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'Settings reopened',
        );
        await enterWorkspace();
        final moderationDashboard = tester.element(dashboard);
        final moderationAuth = tester
            .element(dashboard)
            .read<AdminAuthViewModel>();
        final moderationAuthority = tester
            .widget<AdminDashboardScreen>(dashboard)
            .authority;
        await openSubmission();
        final moderationEditor = tester.element(editor);
        final reject = find.widgetWithText(FilledButton, 'Rifiuta');
        await revealReject(reject);
        if (reject.evaluate().isEmpty) {
          final owner = tester
              .widget<AdminSubmissionEditorRoute>(editor)
              .viewModel;
          fail(
            'No moderation action: status=${owner.status}, '
            'edit=${owner.isEditMode}, dirty=${owner.isDirty}, '
            'loaded=${owner.hasLoadedDetail}, '
            'canReject=${owner.canRequestReject}',
          );
        }
        await tap(reject);
        final confirmation = find.text(
          'Confermi di voler rifiutare questo contributo?',
        );
        await waitFor(
          () => confirmation.evaluate().isNotEmpty,
          'moderation confirmation',
        );
        expect(
          Navigator.of(tester.element(confirmation)),
          same(Navigator.of(tester.element(editor))),
        );
        await tap(find.widgetWithText(TextButton, 'Annulla'));
        await waitFor(
          () => confirmation.evaluate().isEmpty,
          'moderation cancelled',
        );
        expect(
          transport.requests.where((r) => r.$1 == 'changeStatus'),
          isEmpty,
        );

        await tap(reject);
        await waitFor(
          () => confirmation.evaluate().isNotEmpty,
          'confirmation to retire',
        );
        final confirm = tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Conferma'))
            .onPressed!;
        final moderationCount = transport.requests
            .where((request) => request.$1 == 'changeStatus')
            .length;
        final replaced = supabase.client.auth.recoverSession(
          transport.sessionJson(AdminNativeTransport.successor),
        );
        expect(
          supabase.client.auth.currentUser?.id,
          AdminNativeTransport.successor,
        );
        confirm();
        await Future<void>.value();
        expect(
          transport.requests.where((request) => request.$1 == 'changeStatus'),
          hasLength(moderationCount),
        );
        await replaced;
        await tester.pump();
        await tester.pump();
        await waitFor(
          () =>
              !moderationEditor.mounted &&
              !moderationDashboard.mounted &&
              !moderationAuth.ownsLiveAuthority(moderationAuthority),
          'confirmation owner retirement',
        );
        expect(confirmation, findsNothing);
        expect(editor, findsNothing);
        await waitFor(
          () => dashboard.evaluate().isNotEmpty,
          'successor Dashboard after authority retirement',
        );

        router.pop();
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'Settings after authority retirement',
        );
        await enterWorkspace();
        final feedbackDashboard = tester.element(dashboard);
        final feedbackAuth = tester
            .element(dashboard)
            .read<AdminAuthViewModel>();
        final feedbackAuthority = tester
            .widget<AdminDashboardScreen>(dashboard)
            .authority;
        await openSubmission();
        final feedbackEditor = tester.element(editor);

        transport.failModeration = true;
        final beforeVisibleFailure = logger
            .eventsOfType<AdminBackendRequestFailed>()
            .where((event) => event.operation == 'changeStatus')
            .length;
        await revealReject(reject);
        await tap(reject);
        await waitFor(
          () => confirmation.evaluate().isNotEmpty,
          'confirmation for visible failure feedback',
        );
        await tap(find.widgetWithText(FilledButton, 'Conferma'));
        await waitFor(
          () =>
              logger
                  .eventsOfType<AdminBackendRequestFailed>()
                  .where((event) => event.operation == 'changeStatus')
                  .length >
              beforeVisibleFailure,
          'visible rejection failure response',
        );
        final snackBar = find.byType(SnackBar);
        await waitFor(() => snackBar.evaluate().isNotEmpty, 'private feedback');
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsOneWidget,
        );
        final privateMessenger = ScaffoldMessenger.maybeOf(
          tester.element(editor),
        );
        expect(
          ScaffoldMessenger.maybeOf(tester.element(snackBar)),
          same(privateMessenger),
        );
        await switchAccount(
          AdminNativeTransport.original,
          oldDashboard: feedbackDashboard,
          oldEditor: feedbackEditor,
          authorityIsLive: () =>
              feedbackAuth.ownsLiveAuthority(feedbackAuthority),
        );
        expect(snackBar, findsNothing);
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsNothing,
        );

        router.pop();
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'Settings for held failure scenario',
        );
        await enterWorkspace();
        final heldDashboard = tester.element(dashboard);
        final heldAuth = tester.element(dashboard).read<AdminAuthViewModel>();
        final heldAuthority = tester
            .widget<AdminDashboardScreen>(dashboard)
            .authority;
        await openSubmission();
        final heldEditor = tester.element(editor);
        transport
          ..moderationResponse = Completer<void>()
          ..failModeration = true;
        final heldReject = find.widgetWithText(FilledButton, 'Rifiuta');
        await revealReject(heldReject);
        await tap(heldReject);
        await waitFor(
          () => confirmation.evaluate().isNotEmpty,
          'held rejection confirmation',
        );
        await tap(find.widgetWithText(FilledButton, 'Conferma'));
        await waitFor(
          () => transport.requests.any(
            (r) => r == ('changeStatus', AdminNativeTransport.original),
          ),
          'originating rejection request entered transport',
        );
        await switchAccount(
          AdminNativeTransport.successor,
          oldDashboard: heldDashboard,
          oldEditor: heldEditor,
          authorityIsLive: () => heldAuth.ownsLiveAuthority(heldAuthority),
        );

        router.pop();
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'Settings for successor Workspace',
        );
        await enterWorkspace();
        expect(dashboard, findsOneWidget);
        expect(router.state.uri.path, RoutePaths.admin);
        final successorDashboard = tester.element(dashboard);
        final successorMessenger = ScaffoldMessenger.maybeOf(
          tester.element(dashboard),
        );
        final settledModerationFailures = logger
            .eventsOfType<AdminBackendRequestFailed>()
            .where((event) => event.operation == 'changeStatus')
            .length;

        transport.moderationResponse!.complete();
        await waitFor(
          () =>
              logger
                  .eventsOfType<AdminBackendRequestFailed>()
                  .where((event) => event.operation == 'changeStatus')
                  .length >
              settledModerationFailures,
          'retired rejection response reaches the repository',
        );
        await tester.pump();
        expect(dashboard, findsOneWidget);
        expect(tester.element(dashboard), same(successorDashboard));
        expect(router.state.uri.path, RoutePaths.admin);
        expect(
          ScaffoldMessenger.maybeOf(tester.element(dashboard)),
          same(successorMessenger),
        );
        expect(editor, findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsNothing,
        );

        await openSubmission();
        expect(editor, findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        router.pop();
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'Settings after pending-work retirement',
        );
        expect(router.state.uri.path, RoutePaths.settings);
        router.pop();
        await waitFor(
          () => eventsPage.evaluate().isNotEmpty,
          'Events branch after retirement',
        );
        expect(router.state.uri.path, RoutePaths.events);
        expect(tester.element(eventsPage), same(eventsIdentity));

        final publicForm = find.byType(ContentSubmissionScreen);
        unawaited(router.push(RoutePaths.contentSubmission));
        await waitFor(() => publicForm.evaluate().isNotEmpty, 'public form');
        final publicFormIdentity = tester.element(publicForm);
        unawaited(router.push(RoutePaths.settings));
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'public Settings above form',
        );
        final publicRequestStart = transport.requests.length;
        await enterWorkspace();
        await tap(dashboardBack);
        await waitFor(
          () => settingsPage.evaluate().isNotEmpty,
          'public Settings after clean Admin departure',
        );
        router.pop();
        await waitFor(
          () => publicForm.evaluate().isNotEmpty,
          'public form restored',
        );
        expect(tester.element(publicForm), same(publicFormIdentity));
        expect(router.state.uri.path, RoutePaths.contentSubmission);
        expect(
          transport.requests.skip(publicRequestStart),
          everyElement(('list', AdminNativeTransport.successor)),
        );
      } finally {
        if (transport.moderationResponse?.isCompleted == false) {
          transport.moderationResponse!.complete();
        }
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
