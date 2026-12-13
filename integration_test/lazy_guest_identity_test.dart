import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/main.dart';
import 'package:moliseis/ui/admin/auth/widgets/admin_login_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/checkbox_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_asset_list_item.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_cta_button.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/custom_ink_well.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../test/support/admin_native_transport.dart';
import '../test/support/command_test_support.dart';
import '../test/support/content_submission_form_support.dart';
import '../test/support/fake_cache_manager.dart';
import '../test/support/lazy_guest_native_transport.dart';
import '../test/support/mock_logger.dart';
import '../test/support/objectbox_test_store.dart';
import '../test/support/test_image_files.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final (guest, firstContribution) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    testWidgets(
      firstContribution
          ? 'first contribution creates a guest, then Admin login and logout'
          : 'pending Admin login with initial '
                '${guest ? 'guest A' : 'no session'}',
      (tester) async {
        final local = await TestObjectBoxEnvironment.create();
        addTearDown(local.dispose);
        final logger = MockLogger();
        addTearDown(installCommandTestReporting(logger));
        final settings = SettingsRepositoryImpl(
          SettingsLocalDataSource(local.store, logger: logger),
        );
        expect((await settings.initialize()).isSuccess, isTrue);
        final transport = LazyGuestNativeTransport(
          allowGuestSignup: firstContribution,
        );
        addTearDown(transport.client.close);
        final supabase = await Supabase.initialize(
          url: 'https://${AdminNativeTransport.host}',
          publishableKey: 'fixture-only',
          authOptions: const FlutterAuthClientOptions(
            persistSession: false,
            autoRefreshToken: false,
          ),
          httpClient: transport.client,
          debug: false,
        );
        addTearDown(supabase.dispose);

        if (guest) {
          await supabase.client.auth.recoverSession(
            jsonEncode(
              LazyGuestNativeTransport.session(LazyGuestNativeTransport.guest),
            ),
          );
        }
        if (guest || firstContribution) {
          _installImageFixture(binding.defaultBinaryMessenger);
        }
        final auth = supabase.client.auth;
        String currentPrincipal() =>
            LazyGuestNativeTransport.label(auth.currentUser?.id);
        final initial = guest ? 'A' : 'none';
        expect(currentPrincipal(), initial);

        Future<void> until(bool Function() condition, String reason) async {
          final clock = Stopwatch()..start();
          while (!condition() && clock.elapsed < const Duration(seconds: 15)) {
            await tester.pump(const Duration(milliseconds: 16));
          }
          expect(condition(), isTrue, reason: reason);
        }

        Future<void> visible(Finder finder) => until(
          () => finder.hitTestable().evaluate().isNotEmpty,
          'Visible control: $finder',
        );

        Future<void> tap(Finder finder) async {
          await visible(finder);
          await tester.tap(finder);
          await tester.pump();
        }

        Future<void> waitForRoute(Finder finder, String reason) => until(() {
          if (finder.evaluate().isEmpty) return false;
          final route = ModalRoute.of(tester.element(finder));
          return route?.isCurrent == true &&
              route?.animation?.isCompleted != false &&
              route?.secondaryAnimation?.isDismissed != false;
        }, reason);

        Future<void> center(Finder finder) async {
          await Scrollable.ensureVisible(
            tester.element(finder),
            alignment: 0.5,
          );
          await tester.pump();
        }

        await tester.pumpWidget(
          MultiProvider(
            providers: providers(
              logger,
              supabase,
              TestObjectBox(local.store),
              transport.client,
              settings,
              FakeCacheManager(),
              SetCrashReportingUseCase(
                settingsRepository: settings,
                sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
                initiallyEnabled: false,
                closeSentry: () async {},
              ),
            ),
            child: const MoliseIsApp(),
          ),
        );
        try {
          final explore = find.byType(ExploreScreen);
          final settingsPage = find.byType(SettingsScreen);
          final login = find.byType(AdminLoginScreen);
          await until(
            () => explore.evaluate().isNotEmpty,
            'Sync returned to Explore',
          );
          expect(transport.catalog.syncCalls, 1);
          Finder inPage(Finder page, Finder child) =>
              find.descendant(of: page, matching: child);

          Future<void> startAdminLogin() async {
            await tap(find.byTooltip('Altro'));
            await tap(find.text('Impostazioni'));
            await until(
              () => settingsPage.evaluate().isNotEmpty,
              'Settings opened',
            );
            final workspace = find.descendant(
              of: settingsPage,
              matching: find.text('Area redazione'),
            );
            await tester.scrollUntilVisible(
              workspace,
              160,
              scrollable: find
                  .descendant(
                    of: settingsPage,
                    matching: find.byType(Scrollable),
                  )
                  .first,
            );
            await tap(workspace);
            await visible(find.widgetWithText(TextFormField, 'Password'));
            await tester.enterText(
              find.widgetWithText(TextFormField, 'E-mail'),
              'editor@example.invalid',
            );
            await tester.enterText(
              find.widgetWithText(TextFormField, 'Password'),
              'synthetic-password',
            );
            await tap(find.text('Accedi'));
            await until(
              () => transport.loginEntered.isCompleted,
              'Password HTTP request held',
            );
          }

          if (!firstContribution) {
            await startAdminLogin();
            expect(currentPrincipal(), initial);
            expect(transport.releaseLogin.isCompleted, isFalse);

            await tap(inPage(login, find.byType(CustomBackButton)));
            await tap(inPage(settingsPage, find.byType(CustomBackButton)));
            await waitForRoute(explore, 'Explore is ready while login is held');
          }
          final suggestion = inPage(
            find.byType(ContentSubmissionCTAButton),
            find.byType(CustomInkWell),
          );
          await tester.scrollUntilVisible(
            suggestion,
            200,
            scrollable: inPage(explore, find.byType(Scrollable)).first,
          );
          // Keep the CTA below Explore's pinned search bar.
          await center(suggestion);
          await tap(suggestion);

          final form = find.byKey(const ValueKey('content_submission_scroll'));
          await waitForRoute(form, 'Public form opened');
          final owner = tester
              .widget<ContentSubmissionScreen>(
                find.byType(ContentSubmissionScreen),
              )
              .viewModel;
          final scroll = inPage(form, find.byType(Scrollable)).first;
          const title = 'Synthetic acceptance place';
          for (final (label, value) in [
            ('Città', 'Campobasso'),
            ('Luogo o evento', title),
            ('E-mail', 'contributor@example.invalid'),
            ('Autore', 'Acceptance fixture'),
          ]) {
            final field = find.widgetWithText(TextFormField, label);
            await tester.scrollUntilVisible(field, 200, scrollable: scroll);
            await tester.enterText(field, value);
            await tester.pump();
          }
          final terms = inPage(
            find.byType(CheckboxFormField),
            find.byType(Checkbox),
          );
          await tester.scrollUntilVisible(terms, 200, scrollable: scroll);
          await center(terms);
          await tap(terms);

          if (guest || firstContribution) {
            final addImage = find.byKey(
              const ValueKey('content-submission-asset-list-add-button'),
            );
            await tester.scrollUntilVisible(addImage, -200, scrollable: scroll);
            await center(addImage);
            await tap(addImage);
            await until(
              () => find
                  .byType(ContentSubmissionAssetListItem)
                  .evaluate()
                  .isNotEmpty,
              'Fixture image was selected',
            );
          }
          final submit = find.widgetWithText(FilledButton, 'Invia');
          expect(
            (await scrollToSubmitButton(tester, scrollable: scroll)).onPressed,
            isNotNull,
          );
          expect(transport.attempts, isEmpty);
          expect(transport.anonymousSignups, 0);
          final admission = tester.element(form).read<SupabaseAuthAdmission>();
          await tap(submit);
          if (firstContribution) {
            await until(
              () => transport.anonymousSignups == 1,
              'First submission reached anonymous signup',
            );
            expect(auth.currentSession, isNull);
            expect(admission.isAvailable, isFalse);
            expect(transport.attempts, isEmpty);
            expect(owner.state.boundIdentity, isNull);

            transport.releaseSignup.complete();
            await until(
              () => transport.preparationEntered.isCompleted,
              'First upload preparation reached HTTP after guest signup',
            );
            expect(currentPrincipal(), 'A');
            expect(auth.currentUser?.isAnonymous, isTrue);
            expect(admission.isAvailable, isTrue);
            final bound = owner.state;
            expect(bound.boundIdentity, auth.currentUser!.id);
            expect(bound.name, title);
            expect(bound.clientSubmissionId, isNotEmpty);
            expect(transport.attempts, [('prepare', 'A')]);

            transport.releasePreparation.complete();
            await visible(find.text('Nuovo suggerimento'));
            expect(transport.attempts, [('prepare', 'A'), ('submit', 'A')]);
            expect(transport.submissionId, bound.clientSubmissionId);
            expect(owner.state.name, isNull);

            await tap(find.text('Torna alla home'));
            await waitForRoute(explore, 'Returned to Explore after submission');
            await tester.scrollUntilVisible(
              inPage(explore, find.byTooltip('Altro')),
              -250,
              scrollable: inPage(explore, find.byType(Scrollable)).first,
            );
            await startAdminLogin();
            expect(currentPrincipal(), 'A');
            transport.releaseLogin.complete();
            final dashboard = find.byType(AdminDashboardScreen);
            final dashboardMenu = inPage(dashboard, find.byTooltip('Altro'));
            final dashboardLogout = inPage(
              dashboard,
              find.byTooltip('Esegui il logout'),
            );
            await until(
              () =>
                  dashboardMenu.hitTestable().evaluate().isNotEmpty ||
                  dashboardLogout.hitTestable().evaluate().isNotEmpty,
              'Verified Admin dashboard opened',
            );
            expect(currentPrincipal(), 'B');
            await until(() => admission.isAvailable, 'Admin login settled');
            if (dashboardMenu.hitTestable().evaluate().isNotEmpty) {
              await tap(dashboardMenu);
              await tap(find.text('Logout'));
            } else {
              await tap(dashboardLogout);
            }
            await visible(find.widgetWithText(TextFormField, 'Password'));
            await until(() => admission.isAvailable, 'Admin logout settled');
            expect(auth.currentSession, isNull);
            expect(currentPrincipal(), 'none');
            expect(transport.anonymousSignups, 1);
            expect(transport.logoutPrincipals, ['B']);
            debugPrint(
              'GUEST_FIRST signups=1 attempt=${transport.attempts} '
              'binding=before-prepare admission=released '
              'logout=${transport.logoutPrincipals} final=none',
            );
            return;
          }
          final progress = find.byType(ContentSubmissionProgressScreen);
          final returnToForm = find.text('Torna al modulo');
          if (guest) {
            await until(
              () => transport.preparationEntered.isCompleted,
              'Upload preparation reached HTTP while login was held',
            );
            expect(transport.attempts, [('prepare', 'A')]);
            expect(transport.releasePreparation.isCompleted, isFalse);
          } else {
            await visible(returnToForm);
            expect(transport.attempts, isEmpty);
          }
          expect(transport.releaseLogin.isCompleted, isFalse);
          expect(currentPrincipal(), initial);
          final before = owner.state;
          expect(LazyGuestNativeTransport.label(before.boundIdentity), initial);
          expect(before.name, title);
          expect(before.clientSubmissionId, isNotEmpty);

          transport.releaseLogin.complete();
          await until(
            () => currentPrincipal() == 'B',
            'Admin B installed after release',
          );
          if (guest) transport.releasePreparation.complete();
          await visible(returnToForm);
          expect(
            find.text("Si è verificato un problema durante l'invio"),
            findsOneWidget,
          );
          expect(transport.attempts, guest ? [('prepare', 'A')] : isEmpty);
          expect(transport.anonymousSignups, 0);
          final after = owner.state;
          expect(after.name, title);
          expect(after.clientSubmissionId, before.clientSubmissionId);
          expect(LazyGuestNativeTransport.label(after.boundIdentity), initial);
          debugPrint(
            'GUEST_RACE initial=$initial admin=held-then-released '
            'final=B signups=0 attempt=${transport.attempts}',
          );
          await tap(returnToForm);
          await until(
            () => progress.evaluate().isEmpty,
            'Returned to the same live form',
          );
          final submitButton = await scrollToSubmitButton(
            tester,
            scrollable: scroll,
          );
          if (guest) {
            expect(submitButton.onPressed, isNull);
            final abandon = find.text('Scarta e inizia un nuovo suggerimento');
            await tester.scrollUntilVisible(abandon, -200, scrollable: scroll);
            expect(find.textContaining('potrebbe essere già'), findsOneWidget);
            expect(transport.attempts, [('prepare', 'A')]);
            debugPrint('GUEST_RACE initial=A draft=bound-to-A retry=disabled');
          } else {
            expect(submitButton.onPressed, isNotNull);
            await tap(submit);
            await visible(find.text('Nuovo suggerimento'));
            expect(transport.attempts, [('submit', 'B')]);
            expect(transport.submissionId, before.clientSubmissionId);
            expect(owner.state.name, isNull);
            expect(transport.anonymousSignups, 0);
            debugPrint(
              'GUEST_RACE initial=none draft=unbound '
              'explicit-retry=[(submit, B)]',
            );
          }
        } finally {
          if (!transport.releaseSignup.isCompleted) {
            transport.releaseSignup.complete();
          }
          if (!transport.releaseLogin.isCompleted) {
            transport.releaseLogin.complete();
          }
          if (!transport.releasePreparation.isCompleted) {
            transport.releasePreparation.complete();
          }
          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  }
}

void _installImageFixture(TestDefaultBinaryMessenger messenger) {
  final files = TestImageFiles.create();
  addTearDown(files.dispose);
  final path = files.createPng().path;
  const codec = StandardMessageCodec();
  final platform = Platform.isAndroid ? 'android' : 'ios';
  final prefix = 'dev.flutter.pigeon.image_picker_$platform.ImagePickerApi.';
  messenger.setMockMessageHandler('${prefix}pickMedia', (_) async {
    return codec.encodeMessage([
      [path],
    ]);
  });
  addTearDown(
    () => messenger.setMockMessageHandler('${prefix}pickMedia', null),
  );
  if (Platform.isAndroid) {
    final channel = '${prefix}retrieveLostResults';
    messenger.setMockMessageHandler(
      channel,
      (_) async => codec.encodeMessage([null]),
    );
    addTearDown(() => messenger.setMockMessageHandler(channel, null));
  }
}
