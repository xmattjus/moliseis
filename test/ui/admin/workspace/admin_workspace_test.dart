import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/core/ui/route_error_screen.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/geo_map/widgets/geo_map_location_picker.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../support/admin_editor_interactions.dart';
import '../../../support/admin_save_route_harness.dart';
import '../../../support/command_test_support.dart';
import '../../../support/fake_repositories.dart';

/// Integrated Workspace slice on the production router and composition
/// (tasks 2.1–2.4 and 3.2). Widget ancestry is not native Replay evidence.
void main() {
  late AdminSaveRouteHarness harness;

  Future<void> openFromSettings(WidgetTester tester) async {
    harness.router.go(RoutePaths.settings);
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    await tester.tap(find.text('Area redazione'));
    await tester.pumpAndSettle();
  }

  Future<void> openItem(WidgetTester tester) async {
    await tester.tap(find.text('Target 1'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
  }

  void seedList() => harness.repository.listResult = Result.success([
    sampleAdminSubmission(name: 'Target 1'),
  ]);

  testOwnerUI(
    'Settings -> Workspace -> Dashboard -> Editor -> Progress -> Editor '
    '-> Dashboard -> Settings',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openFromSettings(tester);
      expect(harness.router.state.uri.path, RoutePaths.admin);
      expect(harness.auth.getUserCalls, 1, reason: 'fresh online lookup');
      expect(find.byType(AdminDashboardScreen), findsOneWidget);

      await openItem(tester);
      final editor = harness.owner.activation;
      harness.owner.setName('Slice Save', activation: editor);
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
      expect(harness.repository.updateInputs, hasLength(1));
      // The global location never names a private destination.
      expect(harness.router.state.uri.path, RoutePaths.admin);

      await tester.tap(find.text('Torna all’editor'));
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
      expect(harness.owner.isActivationCurrent(editor), isTrue);
      expect(harness.repository.updateInputs, hasLength(1));

      final lists = harness.repository.listCallCount;
      harness.back(tester);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(harness.repository.listCallCount, lists + 1);

      await tester.tap(find.byType(CustomBackButton).first);
      await tester.pumpAndSettle();
      expect(harness.router.state.uri.path, RoutePaths.settings);
      expect(find.byType(SettingsScreen), findsOneWidget);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'standalone Workspace landing Back requests Home at Explore root',
    (tester) async {
      harness = AdminSaveRouteHarness();
      harness.router.go(RoutePaths.admin);
      await tester.pumpWidget(harness.app());
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
      await tester.tap(find.byType(CustomBackButton).first);
      await tester.pumpAndSettle();
      expect(harness.router.state.uri.path, RoutePaths.home);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'untouched Editor return refreshes once; Progress dismissal does not',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      final lists = harness.repository.listCallCount;
      await openItem(tester);
      expect(harness.repository.listCallCount, lists);
      harness.back(tester);
      await tester.pumpAndSettle();
      expect(harness.repository.listCallCount, lists + 1);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('dirty system Back asks in the private Navigator; Cancel stays', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    seedList();
    await openFromSettings(tester);
    await openItem(tester);
    harness.owner.setName('Dirty', activation: harness.owner.activation);
    await tester.pumpAndSettle();

    expect(harness.owner.hasUncheckpointedChanges, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(UnsavedChangesDialog), findsOneWidget);
    final dialogNavigator = Navigator.of(
      tester.element(find.byType(UnsavedChangesDialog)),
    );
    expect(dialogNavigator, same(harness.workspaceNavigator(tester)));

    // Back while the decision is open dismisses only the dialog (Cancel).
    harness.back(tester);
    await tester.pumpAndSettle();
    expect(find.byType(UnsavedChangesDialog), findsNothing);
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
    expect(harness.owner.exitDecisionPending, isFalse);

    harness.back(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
    expect(harness.owner.name, 'Dirty');

    harness.back(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Esci senza salvare'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(harness.router.state.uri.path, RoutePaths.admin);
  }, disposeOwners: () => harness.dispose());

  for (final (name, revoke) in <(String, void Function(AdminSaveRouteHarness))>[
    (
      'signed out',
      (h) => h.auth
        ..setUser(null)
        ..emit(AuthChangeEvent.signedOut),
    ),
    (
      'same-account session replacement',
      (h) => h.auth
        ..setUser(h.auth.client.currentUser)
        ..emit(AuthChangeEvent.signedIn),
    ),
    (
      'current ADMIN_REQUIRED denial without an Auth event',
      (h) {
        final authority = h.auth.viewModel.authority!;
        h.auth.viewModel.reportAdminDenied(
          authority,
          h.auth.viewModel.admitDispatch(authority)!,
        );
      },
    ),
  ]) {
    testOwnerUI(
      'retirement ($name) removes Editor, picker and private feedback',
      (tester) async {
        harness = AdminSaveRouteHarness(persistedTargets: [1]);
        seedList();
        await openFromSettings(tester);
        await openItem(tester);
        harness.owner.setName('Kept', activation: harness.owner.activation);
        await tester.pumpAndSettle();
        showSnackBar(
          context: tester.element(find.byType(AdminSubmissionEditorRoute)),
          textContent: 'PRIVATE_FEEDBACK',
        );
        final picker = find.text('Seleziona sulla mappa');
        await revealAdminEditorWidget(tester, picker);
        await tester.tap(picker);
        await tester.pumpAndSettle();
        expect(find.byType(GeoMapLocationPicker), findsOneWidget);
        final pickerNavigator = Navigator.of(
          tester.element(find.byType(GeoMapLocationPicker)),
        );
        expect(pickerNavigator, same(harness.workspaceNavigator(tester)));
        expect(
          find.ancestor(
            of: find.byType(GeoMapLocationPicker),
            matching: find.byType(SentryMask),
          ),
          findsOneWidget,
        );

        revoke(harness);
        await tester.pump(); // delivers the Auth event, if any
        await tester.pump(); // first frame after revocation
        expect(find.byType(GeoMapLocationPicker), findsNothing);
        expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
        expect(find.byType(AdminDashboardScreen), findsNothing);
        expect(find.text('PRIVATE_FEEDBACK'), findsNothing);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(harness.router.state.uri.path, RoutePaths.admin);
        // No later presentation inherits the retired Editor or its feedback.
        expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
        expect(find.text('PRIVATE_FEEDBACK'), findsNothing);
        expect(harness.repository.updateInputs, isEmpty);
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  testOwnerUI(
    'same-session refresh and retryable error keep Workspace and fields',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      await openItem(tester);
      final activation = harness.owner.activation;
      harness.owner.setName('Uncheckpointed', activation: activation);
      await tester.pumpAndSettle();
      final authority = harness.auth.viewModel.authority;
      harness.auth.events.addError(
        AuthRetryableFetchException(message: 'offline'),
      );
      harness.auth
        ..refreshToken()
        ..emit(AuthChangeEvent.tokenRefreshed);
      await tester.pumpAndSettle();
      expect(harness.auth.viewModel.authority, same(authority));
      expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
      expect(harness.owner.isActivationCurrent(activation), isTrue);
      expect(harness.owner.name, 'Uncheckpointed');
      expect(harness.owner.hasUncheckpointedChanges, isTrue);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'session replacement shows a fresh Dashboard only after verification',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      final first = tester.state(find.byType(AdminDashboardScreen));
      harness.auth
        ..setUser(harness.auth.client.currentUser)
        ..emit(AuthChangeEvent.signedIn);
      await tester.pump();
      await tester.pump();
      expect(find.byType(AdminDashboardScreen), findsNothing);
      await tester.pumpAndSettle();
      expect(harness.auth.getUserCalls, 2);
      final second = tester.state(find.byType(AdminDashboardScreen));
      expect(second, isNot(same(first)));
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'inline recovery card resumes and dismisses only its exact request',
    (tester) async {
      harness = AdminSaveRouteHarness()
        ..seedNavigationRecovery(
          requestNonce: '22222222-2222-4222-8222-222222222222',
        );
      await openFromSettings(tester);
      final card = find.byKey(const ValueKey('admin_recovery_card'));
      expect(card, findsOneWidget);
      await tester.tap(
        find.descendant(of: card, matching: find.text('Ignora')),
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);

      // A new nonce for the same session stays independently eligible.
      harness.seedNavigationRecovery(
        requestNonce: '33333333-3333-4333-8333-333333333333',
      );
      await tester.tap(find.byTooltip('Aggiorna i contenuti'));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await tester.tap(
        find.descendant(of: card, matching: find.text('Riprendi')),
      );
      await tester.pumpAndSettle();
      final route = tester.widget<AdminSubmissionEditorRoute>(
        find.byType(AdminSubmissionEditorRoute),
      );
      expect(route.sessionId, harness.local.owner.sessionId);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'Dashboard reopens the active checkpoint session; others are refused',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
      seedList();
      final original = harness.local.drafts.drafts.values.firstWhere(
        (draft) => draft.owner.submissionId == 1,
      );
      harness.local.drafts.drafts[original.owner.lookupKey] =
          AdminSubmissionDraft(
            owner: original.owner,
            snapshot: original.snapshot.copyWith(name: 'Local fields'),
            remoteBaseline: original.remoteBaseline,
          );
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Remote fields',
          description: null,
          modifiedAtToken: '2026-08-21T00:00:00.654321Z',
        ),
      );
      await openFromSettings(tester);
      await openItem(tester);
      final accept = find.byKey(const ValueKey('admin_accept_remote'));
      await revealAdminEditorWidget(tester, accept);
      await tester.tap(accept);
      await tester.pumpAndSettle();
      expect(harness.owner.pendingRecoveryCheckpoint, isTrue);
      final session = harness.owner.sessionId;

      harness.back(tester);
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('admin_active_checkpoint_card'));
      expect(card, findsOneWidget);
      // A different selection is refused without a second Editor or write.
      harness.pushEditor(tester, target: 2);
      await tester.pumpAndSettle();
      expect(harness.owner.sessionId, session);
      harness.back(tester);
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      await tester.tap(
        find.descendant(
          of: card,
          matching: find.byKey(const ValueKey('admin_return_active_editor')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
      expect(harness.owner.sessionId, session);
      expect(harness.owner.name, 'Remote fields');
      expect(harness.owner.pendingRecoveryCheckpoint, isTrue);
      expect(harness.repository.updateIds, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );

  for (final path in [
    '/admin/login',
    '/admin/submissions/new',
    '/admin/submissions/1?session=11111111-1111-4111-8111-111111111111',
    '/admin/submissions/save-progress?session=x&attempt=1',
  ]) {
    testOwnerUI('obsolete Admin destination $path is an unknown route', (
      tester,
    ) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      harness.router.go(path);
      await tester.pumpWidget(harness.app());
      await tester.pumpAndSettle();
      expect(find.byType(RouteErrorScreen), findsOneWidget);
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(harness.owner.activation, isNull);
      expect(harness.repository.getByIdIds, isEmpty);
    }, disposeOwners: () => harness.dispose());
  }

  testOwnerUI('competing Dashboard selections open exactly one Editor', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    seedList();
    await openFromSettings(tester);
    await tester.tap(find.text('Target 1'));
    await tester.tap(find.text('Nuovo contributo'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
    expect(
      tester
          .widget<AdminSubmissionEditorRoute>(
            find.byType(AdminSubmissionEditorRoute),
          )
          .submissionId,
      1,
    );
    // Normal return releases the reservation for the next selection.
    harness.back(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nuovo contributo'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'Sync gate replaces Workspace; validated return is a fresh entry',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1], gatedSync: true);
      seedList();
      await openFromSettings(tester);
      final dashboard = tester.state(find.byType(AdminDashboardScreen));
      await openItem(tester);
      final activation = harness.owner.activation;
      harness.owner.setName('Kept', activation: activation);
      await tester.pumpAndSettle();

      harness.sync.viewModel.sync.run(true);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(harness.router.state.uri.path, RoutePaths.sync);
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      harness.sync.release();
      await tester.pumpAndSettle();
      // Validated return reaches the retained base; Workspace was removed.
      expect(harness.router.state.uri.path, RoutePaths.settings);
      expect(find.byType(AdminDashboardScreen), findsNothing);
      await tester.tap(find.text('Area redazione'));
      await tester.pumpAndSettle();
      // Private presentation is fresh; app-scoped work is untouched.
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      final fresh = tester.state(find.byType(AdminDashboardScreen));
      expect(fresh, isNot(same(dashboard)));
      expect(harness.owner.isActivationCurrent(activation), isTrue);
      expect(harness.owner.name, 'Kept');
      expect(harness.repository.updateInputs, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );
}
