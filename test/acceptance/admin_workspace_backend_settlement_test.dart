import 'dart:async' show unawaited;
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/io_client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/data-sources/admin_submission_draft_entity.dart';
import 'package:moliseis/data/data-sources/settings_local_data_source.dart';
import 'package:moliseis/data/mappers/admin_submission_draft_mapper.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/data/repositories/settings_repository_impl.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/set_crash_reporting_use_case.dart';
import 'package:moliseis/main.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_list_item.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/sentry_logging_flag.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/admin_backend_acceptance.dart';
import '../support/command_test_support.dart';
import '../support/fake_cache_manager.dart';
import '../support/mock_gotrue_client.dart' show HeldAuthStorage;
import '../support/mock_logger.dart';
import '../support/objectbox_test_store.dart';

enum _Outcome { success, lostResponse, obsoleteDenial, currentDenial }

void main() {
  final environment = Platform.environment;
  final url = environment['SUPABASE_URL'];
  final enabled = environment['ADMIN_BACKEND_ACCEPTANCE'] == '1';
  for (final outcome in _Outcome.values) {
    final currentDenial = outcome == _Outcome.currentDenial;
    final dropResponse = outcome == _Outcome.lostResponse;
    final denied = currentDenial || outcome == _Outcome.obsoleteDenial;
    testOwnerUI(
      currentDenial
          ? 'Current real server denial retires its originating Workspace'
          : 'Real entered Update keeps its original owner (${outcome.name})',
      (tester) async {
        final backend = Uri.parse(url!);
        expect(backend.scheme, 'http');
        expect(backend.host, anyOf('127.0.0.1', 'localhost'));
        expect(backend.port, 55421);
        final previousHttpOverrides = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = previousHttpOverrides);
        final transport = AdminBackendTransport(
          IOClient(HttpClient()..idleTimeout = Duration.zero),
        );
        final fixture = AdminBackendFixture(
          url: url,
          publishableKey: environment['SUPABASE_PUBLISHABLE_KEY']!,
          serviceRoleKey: environment['SUPABASE_SERVICE_ROLE_KEY']!,
        );
        addTearDown(fixture.close);
        final original = (await tester.runAsync(
          () => fixture.createAdmin('settling'),
        ))!;
        final successor = (await tester.runAsync(
          () => fixture.createAdmin('replacement'),
        ))!;
        final local = (await tester.runAsync(TestObjectBoxEnvironment.create))!;
        addTearDown(local.dispose);
        final logger = MockLogger();
        addTearDown(installCommandTestReporting(logger));
        final settings = SettingsRepositoryImpl(
          SettingsLocalDataSource(local.store, logger: logger),
        );
        expect((await tester.runAsync(settings.initialize))!.isSuccess, isTrue);
        final supabase = (await tester.runAsync(
          () => Supabase.initialize(
            url: url,
            publishableKey: fixture.publishableKey,
            authOptions: FlutterAuthClientOptions(
              autoRefreshToken: false,
              persistSession: false,
              detectSessionInUri: false,
              pkceAsyncStorage: HeldAuthStorage(),
            ),
            httpClient: transport,
            debug: false,
          ),
        ))!;
        final auth = supabase.client.auth;
        Future<void> login(AdminBackendAccount account) async {
          final response = await tester.runAsync(
            () => auth.signInWithPassword(
              email: account.email,
              password: account.password,
            ),
          );
          expect(response?.user?.id, account.id);
        }

        try {
          await login(original);
          final consent = SetCrashReportingUseCase(
            settingsRepository: settings,
            sentryLoggingFlag: SentryLoggingFlag(initialValue: false),
            initiallyEnabled: false,
            closeSentry: () async {},
          );
          await tester.pumpWidget(
            MultiProvider(
              providers: providers(
                logger,
                supabase,
                TestObjectBox(local.store),
                transport,
                settings,
                FakeCacheManager(),
                consent,
              ),
              child: const MoliseIsApp(),
            ),
          );
          Future<void> until(bool Function() condition, String reason) async {
            final clock = Stopwatch()..start();
            while (!condition() &&
                clock.elapsed < const Duration(seconds: 15)) {
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 25)),
              );
              await tester.pump(const Duration(milliseconds: 20));
            }
            if (!condition()) {
              fail('$reason. Backend operations: ${transport.requests}');
            }
          }

          Future<void> tap(Finder finder) async {
            await until(() => finder.evaluate().isNotEmpty, 'Mounted $finder');
            await tester.ensureVisible(finder);
            await until(
              () => finder.hitTestable().evaluate().isNotEmpty,
              'Visible $finder',
            );
            await tester.tap(finder);
            await tester.pump();
          }

          final explore = find.byType(ExploreScreen);
          await until(
            () => explore.hitTestable().evaluate().isNotEmpty,
            'Real local Sync finished',
          );
          final app = tester.element(explore);
          final authOwner = app.read<AdminAuthViewModel>();
          final repository = app.read<AdminContentSubmissionRepository>();
          final router = GoRouter.of(app);
          final dashboard = find.byType(AdminDashboardScreen);
          final editor = find.byType(AdminSubmissionEditorRoute);
          final progress = find.byType(AdminSubmissionSaveProgressScreen);
          final name = find.widgetWithText(TextField, 'Luogo o evento');
          unawaited(router.push(RoutePaths.admin));
          await until(
            () =>
                dashboard.evaluate().isNotEmpty &&
                authOwner.authority?.accountId == original.id,
            'Original Admin verified against real Auth',
          );
          final originalInterval = authOwner.authority!;
          final startingName = 'Settlement source ${original.id}';
          final seed = await tester.runAsync(
            () => repository.create(
              AdminSubmissionInput(
                category: ContentCategory.history,
                city: 'Campobasso',
                name: startingName,
                description: 'Disposable acceptance',
              ),
              clientSubmissionId: original.id,
            ),
          );
          expect(seed, isA<Success<AdminSubmissionCreateResult>>());
          final originalRow =
              (seed! as Success<AdminSubmissionCreateResult>).value.submission;
          final id = originalRow.id;
          final dashboardOwner = tester
              .widget<AdminDashboardScreen>(dashboard)
              .viewModel;
          await until(
            () => dashboardOwner.canRefreshSelectedLane,
            'Initial Dashboard read settled',
          );
          unawaited(dashboardOwner.refreshSubmissions());
          await tap(find.widgetWithText(AdminSubmissionListItem, startingName));
          final owner = tester
              .widget<AdminSubmissionEditorRoute>(editor)
              .viewModel;
          await until(
            () => owner.hasLoadedDetail && owner.canRequestExit,
            'Source Editor loaded exact row',
          );
          final activation = owner.activation!;
          final draftBox = local.store.box<AdminSubmissionDraftEntity>();
          final updated = 'Confirmed remote outcome ${original.id}';
          await tester.enterText(name, updated);
          await until(
            () => owner.name == updated && owner.canRequestSave,
            'Editor accepted changed fields',
          );
          FocusManager.instance.primaryFocus?.unfocus();
          final choices = find.byKey(const ValueKey('admin_open_decisions'));
          if (choices.hitTestable().evaluate().isNotEmpty) await tap(choices);
          if (denied) {
            await tester.runAsync(
              () => fixture.setAdmin(original, enabled: false),
            );
            expect(authOwner.authority, same(originalInterval));
          }
          transport.holdNextFunctionResponse(dropAfterRelease: dropResponse);
          final entered = transport.functionResponseEntered!;
          await tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
          await until(
            () => entered.isCompleted && progress.evaluate().isNotEmpty,
            'Save Progress open and real response held',
          );
          expect(transport.responses.last, (
            path: '/functions/v1/admin-content-submissions',
            operation: 'update',
            principal: original.id,
            statusCode: denied ? 403 : 200,
          ));
          final before = draftBox.getAll().single.toModel();
          expect(before.owner, activation.owner);
          expect(before.fieldWriteIntent?.kind, AdminFieldWriteKind.update);
          expect(before.fieldWriteIntent?.snapshot.name, updated);

          bool hasDeniedUpdate() => logger.calls.any(
            (call) => switch ((call.event, call.error)) {
              (
                AdminBackendRequestFailed(operation: 'update', statusCode: 403),
                AdminContentSubmissionApiException(code: 'ADMIN_REQUIRED'),
              ) =>
                true,
              _ => false,
            },
          );
          if (currentDenial) {
            expect(authOwner.authority, same(originalInterval));
            final beforeDenial = transport.privilegedInvocations;
            transport.releaseFunctionResponse!.complete();
            await until(
              () => authOwner.authority == null && authOwner.verificationFailed,
              'The current interval observed and applied the denial',
            );
            await until(
              () =>
                  editor.evaluate().isEmpty &&
                  progress.evaluate().isEmpty &&
                  dashboard.evaluate().isEmpty,
              'Current server denial removed private presentation',
            );
            expect(hasDeniedUpdate(), isTrue);
            expect(owner.requestSave(activation: activation), isFalse);
            expect(
              await repository.list(),
              isA<Error<List<AdminSubmission>>>(),
            );
            expect(transport.privilegedInvocations, beforeDenial);
            await login(successor);
            await until(
              () => authOwner.authority?.accountId == successor.id,
              'Successor verified after the original denial',
            );
            final independent = await tester.runAsync(
              () => repository.getById(id),
            );
            final readBack = (independent! as Success<AdminSubmission>).value;
            expect(readBack.name, startingName);
            expect(readBack.modifiedAtToken, originalRow.modifiedAtToken);
            expect(transport.responses.last.principal, successor.id);
            return;
          }

          // GoTrue publishes the new session during sign-in, so its listeners
          // can retire the original interval before login returns.
          final requestsBeforeReplacement = transport.requests.length;
          await login(successor);
          expect(authOwner.ownsLiveAuthority(originalInterval), isFalse);
          await until(
            () => editor.evaluate().isEmpty && progress.evaluate().isEmpty,
            'Original presentation retired',
          );
          await until(
            () => authOwner.authority?.accountId == successor.id,
            'Successor verified against real Auth',
          );
          final successorInterval = authOwner.authority!;
          expect(successorInterval, isNot(same(originalInterval)));
          final independent = await tester.runAsync(
            () => repository.getById(id),
          );
          final expectedRemoteName = denied ? startingName : updated;
          final readBack = (independent! as Success<AdminSubmission>).value;
          expect(readBack.name, expectedRemoteName);
          if (denied) {
            expect(readBack.modifiedAtToken, originalRow.modifiedAtToken);
          }
          expect(transport.responses.last.principal, successor.id);
          final successorRow = find.widgetWithText(
            AdminSubmissionListItem,
            expectedRemoteName,
          );
          await until(
            () => successorRow.hitTestable().evaluate().isNotEmpty,
            'Successor Dashboard loaded the independently confirmed result',
          );
          expect(owner.isSaveRunning, isTrue);
          final successorDashboard = tester.element(dashboard);
          final invocations = transport.privilegedInvocations;
          transport.releaseFunctionResponse!.complete();
          await until(
            () => transport.releaseFunctionResponse == null,
            'Held response released',
          );
          if (denied) {
            await until(hasDeniedUpdate, 'Obsolete 403 reached the repository');
          }
          if (dropResponse) {
            await until(
              () => logger.calls.any(
                (call) => switch (call.event) {
                  AdminBackendRequestFailed(operation: 'update') => true,
                  _ => false,
                },
              ),
              'Lost but committed backend response settled through repository',
            );
          }
          await until(
            () => !owner.isSaveRunning,
            'Originating Save command settled',
          );
          await tester.pump(const Duration(milliseconds: 500));
          expect(draftBox.getAll().single.toModel().owner, before.owner);
          expect(
            draftBox.getAll().single.toModel().fieldWriteIntent,
            before.fieldWriteIntent,
          );
          expect(authOwner.authority, same(successorInterval));
          expect(tester.element(dashboard), same(successorDashboard));
          expect(successorRow, findsOneWidget);
          expect(router.state.uri.path, RoutePaths.admin);
          expect(progress, findsNothing);
          expect(find.byType(SnackBar), findsNothing);
          expect(transport.privilegedInvocations, invocations);
          await tap(successorRow);
          await until(
            () =>
                owner.hasLoadedDetail &&
                owner.activation?.owner.accountId == successor.id,
            'Successor opens the row under its own draft owner',
          );
          expect(
            tester.widget<TextField>(name).controller?.text,
            expectedRemoteName,
          );
          expect(find.byType(SnackBar), findsNothing);
          expect(
            transport.requests
                .skip(requestsBeforeReplacement)
                .where(
                  (request) =>
                      request.path ==
                          '/functions/v1/admin-content-submissions' &&
                      request.principal == original.id,
                ),
            isEmpty,
            reason:
                'Original principal initiated work during or after retirement',
          );
        } finally {
          final held = transport.releaseFunctionResponse;
          if (held != null && !held.isCompleted) held.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(supabase.dispose);
          transport.close();
        }
      },
      skip: !enabled,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
}
