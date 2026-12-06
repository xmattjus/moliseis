import 'dart:async';
import 'dart:ui' show SemanticsAction;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDatePicker;
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/auth/widgets/admin_login_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_add_asset_button.dart';
import 'package:moliseis/ui/core/themes/base_theme_data.dart';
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
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/predictive_back.dart';

/// Integrated Workspace slice on the production router and composition
/// (tasks 2.1–2.4 and 3.2). Widget ancestry is not native Replay evidence.
void main() {
  late AdminSaveRouteHarness harness;

  Future<void> openFromSettings(WidgetTester tester, {ThemeData? theme}) async {
    harness.router.go(RoutePaths.settings);
    await tester.pumpWidget(harness.app(theme: theme));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Area redazione'));
    await tester.pumpAndSettle();
  }

  Future<void> openItem(WidgetTester tester) async {
    await tester.tap(find.text('Target 1'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
  }

  void expectAccessibleTap(WidgetTester tester, Finder finder) {
    expect(
      tester
          .getSemantics(finder)
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isTrue,
      reason: 'Accessible tap for $finder',
    );
  }

  void seedList() => harness.repository.listResult = Result.success([
    sampleAdminSubmission(name: 'Target 1'),
  ]);

  testOwnerUI('queued test push stops when fresh authorization fails', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.auth.onGetUser = (_) async => UserResponse.fromJson(
      harness.auth.client.currentUser!.toJson()
        ..['app_metadata'] = {'admin': false},
    );
    harness.pushEditor(tester);
    await tester.pumpWidget(harness.app());
    for (
      var frame = 0;
      frame < 4 && !harness.auth.viewModel.verificationFailed;
      frame++
    ) {
      await tester.pump();
    }
    await tester.pump();
    expect(harness.auth.viewModel.verificationFailed, isTrue);
    final failure = tester.takeException();
    expect(
      failure,
      isA<StateError>().having(
        (error) => error.message,
        'diagnostic',
        contains('verification failed'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('queued test push exhausts its frame limit while Auth waits', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    final lookup = Completer<UserResponse>();
    harness.auth.onGetUser = (_) => lookup.future;
    harness.pushEditor(tester);
    await tester.pumpWidget(harness.app());
    for (var frame = 0; frame < 12; frame++) {
      await tester.pump();
    }
    expect(harness.auth.viewModel.isVerifying, isTrue);
    expect(harness.auth.viewModel.verificationFailed, isFalse);
    final failure = tester.takeException();
    expect(
      failure,
      isA<StateError>().having(
        (error) => error.message,
        'diagnostic',
        contains('frame limit reached'),
      ),
    );
    lookup.complete(
      UserResponse.fromJson(harness.auth.client.currentUser!.toJson()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('queued test push retires with its Workspace entry', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    final lookup = Completer<UserResponse>();
    harness.auth.onGetUser = (_) => lookup.future;
    harness.pushEditor(tester, target: 1);
    await tester.pumpWidget(harness.app());
    await tester.pump();
    expect(harness.auth.viewModel.isVerifying, isTrue);
    expect(find.byType(AdminWorkspaceScreen), findsOneWidget);
    expect(find.byType(AdminDashboardScreen), findsNothing);

    harness.router.go(RoutePaths.settings);
    await tester.pump();
    expect(harness.router.state.uri.path, RoutePaths.settings);
    harness.router.go(RoutePaths.admin);
    lookup.complete(
      UserResponse.fromJson(harness.auth.client.currentUser!.toJson()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
    expect(harness.repository.getByIdIds, isEmpty);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('harness cannot reopen over an unresolved exit decision', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
    await harness.openEditor(tester, target: 1);
    harness.owner.setName(
      'Unsaved at Back',
      activation: harness.owner.activation,
    );
    await tester.pumpAndSettle();
    Future<void> expectReopenRefused() async {
      TestFailure? refused;
      try {
        await harness.reopen(tester, target: 2);
      } on TestFailure catch (error) {
        refused = error;
      }
      expect(
        refused?.message,
        contains('Resolve the current Editor departure'),
      );
      expect(find.byType(UnsavedChangesDialog), findsOneWidget);
      expect(harness.owner.submissionId, 1);
    }

    await expectReopenRefused();
    await expectReopenRefused();
    await tester.tap(find.text('Esci senza salvare'));
    await tester.pumpAndSettle();
    await harness.reopen(tester, target: 2);
    expect(harness.owner.activation?.owner.submissionId, 2);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'Settings -> Workspace -> Dashboard -> Editor -> Progress -> Editor '
    '-> Dashboard -> Settings',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openFromSettings(tester);
      expect(harness.router.state.uri.path, RoutePaths.admin);
      expect(harness.auth.getUserCalls, 1, reason: 'fresh online lookup');
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
      for (final control in [
        find.bySemanticsLabel('Back'),
        find.bySemanticsLabel('Nuovo contributo'),
      ]) {
        expectAccessibleTap(tester, control);
      }

      await openItem(tester);
      final name = find.widgetWithText(TextField, 'Luogo o evento');
      expect(
        tester
            .getSemantics(name)
            .getSemanticsData()
            .flagsCollection
            .isTextField,
        isTrue,
      );
      final editor = harness.owner.activation;
      harness.owner.setName('Slice Save', activation: editor);
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      expectAccessibleTap(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
      expect(find.bySemanticsLabel('Salvataggio contributo'), findsOneWidget);
      expectAccessibleTap(tester, find.text('Torna all’editor'));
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
    for (final label in ['Annulla', 'Salva ed esci', 'Esci senza salvare']) {
      expectAccessibleTap(tester, find.bySemanticsLabel(label));
    }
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

  for (final barrier in [
    'clean',
    'exit decision',
    'preview',
    'candidates',
    'checkpoint',
    'hydration',
    'detail read',
    'mutation',
  ]) {
    final dispatchEligible = const [
      'preview',
      'candidates',
      'mutation',
    ].contains(barrier);
    for (final retire in dispatchEligible ? [true, false] : [true]) {
      testOwnerUI(
        'Deferred $barrier observes Auth retirement (retire=$retire)',
        (tester) async {
          harness = AdminSaveRouteHarness(persistedTargets: [1]);
          seedList();
          if (dispatchEligible) {
            harness.repository.getByIdResults[1] = Result.success(
              sampleAdminSubmission(
                name: 'Target 1',
                description: null,
                startDate: DateTime.utc(2026, 9, 20, 10),
                modifiedAtToken: '2026-08-20T00:00:00.123456Z',
              ),
            );
          }
          await openFromSettings(tester);
          await openItem(tester);
          final activation = harness.owner.activation;
          final detailReads = List.of(harness.repository.getByIdIds);
          if (dispatchEligible) {
            expect(harness.owner.hasLoadedDetail, isTrue);
            expect(harness.owner.isDirty, isFalse);
            expect(harness.owner.startDate, isNotNull);
            if (barrier == 'preview') {
              harness.owner.selectTargetEvent(42, activation: activation);
              expect(harness.owner.targetEventId, 42);
            }
          } else if (barrier != 'clean') {
            harness.owner.setName(
              'Unsaved at retirement',
              activation: activation,
            );
          }
          Future<Result<void>>? checkpoint;
          switch (barrier) {
            case 'clean':
              expect(harness.owner.hasUncheckpointedChanges, isFalse);
            case 'hydration':
              expect(harness.local.session.admitHydration(), isNotNull);
            case 'detail read':
              expect(harness.owner.requestLoad(activation: activation), isTrue);
            case 'mutation':
              expect(
                harness.owner.requestReject(activation: activation),
                isTrue,
              );
            case 'exit decision':
              expect(harness.owner.beginExitDecision(activation), isNotNull);
            case 'preview':
              expect(
                harness.owner.requestPreview(activation: activation),
                isTrue,
              );
            case 'candidates':
              expect(
                harness.owner.requestFindCandidates(activation: activation),
                isTrue,
              );
            case 'checkpoint':
              checkpoint = harness.owner.checkpointLocal();
          }

          if (!retire) {
            await tester.pumpAndSettle();
            switch (barrier) {
              case 'preview':
                expect(harness.repository.previewCalls, [(1, 42)]);
              case 'candidates':
                expect(harness.repository.candidateCalls, [(1, null, null)]);
              case 'mutation':
                expect(harness.repository.rejectIds, [1]);
            }
            return;
          }
          expect(harness.auth.viewModel.requestLogout(), isTrue);
          expect(harness.owner.activation, isNull);
          await tester.pumpAndSettle();
          expect(
            harness.local.drafts.saves,
            hasLength(barrier == 'exit decision' ? 1 : 0),
          );
          if (barrier == 'exit decision') {
            expect(
              harness.local.drafts.saves.single.snapshot.name,
              'Unsaved at retirement',
            );
          }
          if (checkpoint != null) expect(await checkpoint, isA<Error<void>>());
          expect(harness.repository.getByIdIds, detailReads);
          expect(harness.repository.previewCalls, isEmpty);
          expect(harness.repository.candidateCalls, isEmpty);
          expect(harness.repository.rejectIds, isEmpty);
        },
        disposeOwners: () => harness.dispose(),
      );
    }
  }

  testOwnerUI('disposing a dirty application Editor admits no checkpoint', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    seedList();
    await openFromSettings(tester);
    await openItem(tester);
    harness.owner.setName(
      'Unsaved at owner disposal',
      activation: harness.owner.activation,
    );
    expect(harness.owner.hasUncheckpointedChanges, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    harness.owner.dispose();
    await tester.pumpAndSettle();
    expect(harness.local.drafts.saves, isEmpty);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'foreground reconciliation retains refresh and detects silent replacement',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      await openItem(tester);
      final interval = harness.auth.viewModel.authority!;
      final editor = harness.owner.activation;
      void background() {
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
          ..handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }

      void foreground() {
        tester.binding
          ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
          ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
          ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      }

      background();
      harness.auth.refreshToken();
      foreground();
      expect(harness.auth.viewModel.authority, same(interval));
      expect(harness.owner.isActivationCurrent(editor), isTrue);
      background();
      harness.auth.setUser(harness.auth.client.currentUser);
      expect(harness.auth.viewModel.authority, same(interval));
      foreground();
      expect(harness.auth.viewModel.authority, isNull);
      await tester.pumpAndSettle();
      expect(harness.auth.viewModel.authority, isNot(same(interval)));
      expect(harness.auth.getUserCalls, 2);
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'departing Workspace releases only the held native picker reservation',
    (tester) async {
      final native = Completer<XFile?>();
      final picker = FakeImagePicker(onPickImage: () => native.future);
      harness = AdminSaveRouteHarness(imagePicker: picker);
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await openFromSettings(tester);
      await tester.tap(find.text('Nuovo contributo'));
      await tester.pumpAndSettle();
      final add = find.byType(ContentSubmissionAddAssetButton);
      await revealAdminEditorWidget(tester, add);
      tester.widget<ContentSubmissionAddAssetButton>(add).onPressed!();
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(picker.pickImageSources, hasLength(1));
      expect(harness.owner.pickerWaiting, isTrue);
      final checkpoint = harness.local.drafts.drafts.values.single;
      expect(checkpoint.navigationIntent, isNotNull);
      final interval = harness.auth.viewModel.authority;

      harness.router.go(RoutePaths.settings);
      await tester.pumpAndSettle();
      expect(harness.auth.viewModel.authority, same(interval));
      expect(harness.owner.pickerWaiting, isFalse);
      expect(harness.owner.operationRunning, isFalse);
      expect(native.isCompleted, isFalse);
      native.complete(XFile('/late-native-image'));
      await tester.pumpAndSettle();
      expect(harness.local.drafts.drafts.values.single, checkpoint);
      expect(harness.owner.stagedAssets, isEmpty);
      expect(harness.content.uploadedImages, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );

  for (final retireDuringRetry in [false, true]) {
    testOwnerUI('staged asset readiness recovers only the original draft '
        '(retire=$retireDuringRetry)', (tester) async {
      final picker = FakeImagePicker(
        onPickImage: () async => XFile('/selected-once'),
      );
      harness = AdminSaveRouteHarness(imagePicker: picker);
      harness.local.staged.onResolve = (_) async =>
          Result.error(Exception('Fixture preview unavailable'));
      await openFromSettings(tester);
      await tester.tap(find.text('Nuovo contributo'));
      await tester.pumpAndSettle();
      final activation = harness.owner.activation!;
      harness.owner.setName('Preserve this draft', activation: activation);
      final draftsRead = harness.local.drafts.loadCalls;
      final failure = Exception('Staged descriptor read failed');
      final reconciledOwners = <AdminDraftOwner>[];
      final retry = Completer<Result<List<AdminSubmissionStagedAsset>>>();
      harness.local.staged.onReconcile = (owner) async {
        reconciledOwners.add(owner);
        if (reconciledOwners.length < 3) return Result.error(failure);
        return await retry.future;
      };
      final add = find.byType(ContentSubmissionAddAssetButton);
      await revealAdminEditorWidget(tester, add);
      tester.widget<ContentSubmissionAddAssetButton>(add).onPressed!();
      await tester.pumpAndSettle();
      final persisted = harness.local.drafts.drafts.values.single;
      expect(persisted.snapshot.name, 'Preserve this draft');
      expect(harness.local.staged.assets[activation.owner], hasLength(1));
      expect(harness.owner.activation, isNull);
      expect(find.text('Apertura editor...'), findsNothing);
      expect(find.text('Riprova'), findsOneWidget);

      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(reconciledOwners, List.filled(2, activation.owner));
      expect(find.text('Riprova'), findsOneWidget);
      await tester.tap(find.text('Riprova'));
      await tester.pump();
      expect(reconciledOwners, List.filled(3, activation.owner));
      if (retireDuringRetry) {
        expect(harness.auth.viewModel.requestLogout(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      }
      retry.complete(
        Result.success(harness.local.staged.assets[activation.owner]!),
      );
      await tester.pumpAndSettle();
      if (retireDuringRetry) {
        expect(harness.owner.activation, isNull);
        expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      } else {
        expect(harness.owner.activation, same(activation));
        expect(harness.owner.name, 'Preserve this draft');
        expect(harness.owner.stagedAssets, hasLength(1));
        expect(find.text('Riprova'), findsNothing);
      }
      expect(harness.local.drafts.drafts.values.single, persisted);
      expect(harness.local.drafts.loadCalls, draftsRead);
      expect(harness.local.staged.acquisitions, hasLength(1));
      expect(picker.pickImageSources, hasLength(1));
      expect(harness.content.uploadedImages, isEmpty);
      expect(harness.repository.createInputs, isEmpty);
      expect(harness.repository.updateInputs, isEmpty);
      expect(harness.repository.getByIdIds, isEmpty);
    }, disposeOwners: () => harness.dispose());
  }

  for (final fromProgress in [false, true]) {
    final source = fromProgress ? 'Progress' : 'Workspace landing';
    testOwnerUI(
      'retired $source predictive commit leaves the public dialog installed',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          harness = AdminSaveRouteHarness(persistedTargets: [1]);
          seedList();
          await openFromSettings(tester, theme: BaseThemeData.get());
          if (fromProgress) {
            await openItem(tester);
            harness.owner.setName(
              'Saved before retirement',
              activation: harness.owner.activation,
            );
            await tester.pumpAndSettle();
            final save = find.widgetWithText(FilledButton, 'Salva modifiche');
            await revealAdminEditorWidget(tester, save);
            await tester.tap(save);
            await tester.pumpAndSettle();
          }
          final origin = tester.element(
            fromProgress
                ? find.byType(AdminSubmissionSaveProgressScreen)
                : find.byType(AdminWorkspaceScreen),
          );
          final route = ModalRoute.of(origin)!;
          final navigator = route.navigator!;
          expect(route.popGestureEnabled, isTrue);
          await startPredictiveBack(tester);
          await updatePredictiveBack(tester, 0.4);
          expect(navigator.userGestureInProgress, isTrue);

          harness.router.pop();
          await tester.pumpAndSettle();
          expect(origin.mounted, isFalse);
          expect(navigator.mounted, !fromProgress);
          if (!fromProgress) expect(navigator.userGestureInProgress, isFalse);
          final settings = tester.element(find.byType(SettingsScreen));
          showDialog<void>(
            context: settings,
            builder: (_) => const AlertDialog(content: Text('Public dialog')),
          );
          await tester.pumpAndSettle();
          final dialog = tester.element(find.text('Public dialog'));

          await commitPredictiveBack(tester);
          expect(find.text('Public dialog'), findsOneWidget);
          expect(tester.element(find.text('Public dialog')), same(dialog));
          expect(harness.router.state.uri.path, RoutePaths.settings);

          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(find.text('Public dialog'), findsNothing);
          expect(tester.element(find.byType(SettingsScreen)), same(settings));
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  testOwnerUI(
    'landing commit after deferred authority retirement preserves Workspace',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        harness = AdminSaveRouteHarness(persistedTargets: [1]);
        seedList();
        await openFromSettings(tester, theme: BaseThemeData.get());
        final workspaceFinder = find.byType(AdminWorkspaceScreen);
        final workspace = tester.element(workspaceFinder);
        final route = ModalRoute.of(workspace)!;
        final owner = route.navigator!;
        final dashboard = find.byType(AdminDashboardScreen);
        final origin = tester.element(dashboard);
        final auth = harness.auth.viewModel;
        final authority = auth.authority!;
        final session = harness.auth.client.currentSession!;
        var notifications = 0;
        auth.addListener(() => notifications++);
        expect(route.popGestureEnabled, isTrue);
        await startPredictiveBack(tester);
        await updatePredictiveBack(tester, 0.3);
        expect(owner.userGestureInProgress, isTrue);

        harness.auth.setSession(null);
        expect(
          auth.ownsLiveAuthority(authority, deferNotification: true),
          isFalse,
        );
        expect(auth.authority, isNull);
        expect(notifications, 0);
        expect(origin.mounted, isTrue);

        // Deliver the native channel message without pumping a frame.
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('commitBackGesture'),
          ),
          (_) {},
        );
        expect(notifications, 0);
        expect(origin.mounted, isTrue);
        expect(route.isCurrent, isTrue);

        await tester.pumpAndSettle();
        expect(owner.userGestureInProgress, isFalse);
        expect(origin.mounted, isFalse);
        expect(find.byType(AdminLoginScreen), findsOneWidget);
        expect(tester.element(workspaceFinder), same(workspace));

        harness.auth
          ..setSession(session)
          ..emit(AuthChangeEvent.signedIn);
        await tester.pumpAndSettle();
        expect(auth.authority, isNot(same(authority)));
        final successor = tester.element(dashboard);

        await startPredictiveBack(tester);
        expect(owner.userGestureInProgress, isTrue);
        await cancelPredictiveBack(tester);
        expect(owner.userGestureInProgress, isFalse);
        expect(tester.element(dashboard), same(successor));

        await startPredictiveBack(tester);
        expect(owner.userGestureInProgress, isTrue);
        await commitPredictiveBack(tester);
        expect(owner.userGestureInProgress, isFalse);
        expect(workspaceFinder, findsNothing);
        expect(find.byType(SettingsScreen), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'retired Dashboard cannot commit a gesture against its Workspace entry',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        harness = AdminSaveRouteHarness(persistedTargets: [1]);
        seedList();
        await openFromSettings(tester, theme: BaseThemeData.get());
        final workspace = tester.element(find.byType(AdminWorkspaceScreen));
        final route = ModalRoute.of(workspace)!;
        final owner = route.navigator!;
        expect(route.popGestureEnabled, isTrue);
        await startPredictiveBack(tester);
        await updatePredictiveBack(tester, 0.3);
        expect(owner.userGestureInProgress, isTrue);
        final authority = harness.auth.viewModel.authority;
        final origin = tester.element(find.byType(AdminDashboardScreen));
        harness.auth
          ..setUser(harness.auth.client.currentUser)
          ..emit(AuthChangeEvent.signedIn);
        await tester.pumpAndSettle();
        expect(harness.auth.viewModel.authority, isNot(same(authority)));
        expect(origin.mounted, isFalse);
        final dashboard = tester.element(find.byType(AdminDashboardScreen));
        await commitPredictiveBack(tester);
        expect(owner.userGestureInProgress, isFalse);
        expect(find.byType(AdminWorkspaceScreen), findsOneWidget);
        expect(
          tester.element(find.byType(AdminDashboardScreen)),
          same(dashboard),
        );
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('iOS Editor gesture admits clean Back and blocks dirty fields', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      await openItem(tester);
      final route = ModalRoute.of(
        tester.element(find.byType(AdminSubmissionEditorRoute)),
      )!;
      expect(route.popGestureEnabled, isTrue);
      harness.owner.setName('Unsaved', activation: harness.owner.activation);
      await tester.pumpAndSettle();
      expect(route.popGestureEnabled, isFalse);
      harness.back(tester);
      await tester.pumpAndSettle();
      expect(find.byType(UnsavedChangesDialog), findsOneWidget);
      expect(route.isActive, isTrue);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }, disposeOwners: () => harness.dispose());

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testOwnerUI(
      'Auth retirement removes the private shared date picker ($platform)',
      (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          harness = AdminSaveRouteHarness(persistedTargets: [1]);
          seedList();
          tester.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(500, 1000);
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          await openFromSettings(tester);
          await openItem(tester);
          harness.owner.setEventEnabled(
            enabled: true,
            activation: harness.owner.activation,
          );
          await tester.pumpAndSettle();
          final date = find.text('Seleziona data di inizio');
          await revealAdminEditorWidget(tester, date);
          final chip = find.ancestor(
            of: date,
            matching: find.byType(InputChip),
          );
          final source = tester.element(chip);
          expect(MediaQuery.sizeOf(source).width, lessThan(600));
          tester.widget<InputChip>(chip).onPressed!();
          await tester.pumpAndSettle();
          final picker = platform == TargetPlatform.iOS
              ? find.byType(CupertinoDatePicker)
              : find.byType(DatePickerDialog);
          expect(picker, findsOneWidget);
          expect(
            Navigator.of(tester.element(picker)),
            same(harness.workspaceNavigator(tester)),
          );
          expect(
            find.ancestor(of: picker, matching: find.byType(SentryMask)),
            findsNothing,
          );

          harness.auth
            ..setUser(null)
            ..emit(AuthChangeEvent.signedOut);
          await tester.pumpAndSettle();
          expect(picker, findsNothing);
          expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  testOwnerUI('committed Editor pop denies held activation before disposal', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
    seedList();
    await openFromSettings(tester);
    await openItem(tester);
    expect(harness.owner.hasLoadedDetail, isTrue);
    harness.back(tester);
    await tester.pumpAndSettle();

    final draft = harness.local.drafts.drafts.values.singleWhere(
      (draft) => draft.owner.submissionId == 2,
    );
    final read = Completer<Result<AdminSubmissionDraft?>>();
    var entered = false;
    harness.local.drafts.onLoad = (_, target) {
      expect(target, 2);
      entered = true;
      return read.future;
    };
    harness.pushEditor(tester, target: 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(entered, isTrue);
    final editor = tester.element(find.byType(AdminSubmissionEditorRoute));
    final route = ModalRoute.of(editor)!;
    harness.workspaceNavigator(tester).pop();
    expect(route.isActive, isFalse);
    expect(editor.mounted, isTrue);
    read.complete(Result.success(draft));
    await tester.pump();
    expect(editor.mounted, isTrue);
    expect(harness.owner.activation?.owner.submissionId, isNot(2));
    expect(harness.repository.getByIdIds, [1]);
    await tester.pumpAndSettle();
  }, disposeOwners: () => harness.dispose());

  for (final useHarness in [false, true]) {
    testOwnerUI('Workspace departure fences a still-mounted private '
        'activation (harness=$useHarness)', (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
      harness.repository.listResult = Result.success([
        sampleAdminSubmission(name: 'Target 1'),
        sampleAdminSubmission(id: 2, name: 'Target 2'),
      ]);
      await openFromSettings(tester);
      final draft = harness.local.drafts.drafts.values.singleWhere(
        (draft) => draft.owner.submissionId == 2,
      );
      final read = Completer<Result<AdminSubmissionDraft?>>();
      var entered = false;
      harness.local.drafts.onLoad = (_, target) {
        expect(target, 2);
        entered = true;
        return read.future;
      };
      if (useHarness) {
        harness.pushEditor(tester, target: 2);
      } else {
        await tester.tap(find.text('Target 2'));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(entered, isTrue);
      final editor = tester.element(find.byType(AdminSubmissionEditorRoute));
      final local = ModalRoute.of(editor)!;
      final workspace = tester.element(find.byType(AdminWorkspaceScreen));
      final enclosing = ModalRoute.of(workspace)!;
      Navigator.of(workspace).pop();
      expect(enclosing.isActive, isFalse);
      expect(local.isActive, isTrue);
      expect(editor.mounted, isTrue);
      read.complete(Result.success(draft));
      await tester.pump();
      expect(harness.auth.viewModel.authority, isNotNull);
      expect(harness.owner.activation, isNull);
      expect(harness.repository.getByIdIds, isEmpty);
      await tester.pumpAndSettle();
    }, disposeOwners: () => harness.dispose());
  }

  testOwnerUI(
    'silent Auth replacement blocks private moderation dialog admission',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      seedList();
      await openFromSettings(tester);
      await openItem(tester);
      final publish = find.widgetWithText(FilledButton, 'Pubblica come luogo');
      await revealAdminEditorWidget(tester, publish);
      final confirm = tester.widget<FilledButton>(publish).onPressed!;
      final navigator = harness.workspaceNavigator(tester);
      final editorRoute = ModalRoute.of(
        tester.element(find.byType(AdminSubmissionEditorRoute)),
      )!;
      expect(navigator.canPop(), isTrue);
      expect(editorRoute.isCurrent, isTrue);
      harness.auth.setUser(harness.auth.client.currentUser);
      confirm();
      expect(editorRoute.isCurrent, isTrue);
      expect(harness.auth.viewModel.authority, isNull);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
      expect(harness.repository.promoteCalls, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'exact recovery retry validates once per attempt and suppresses on success',
    (tester) async {
      harness = AdminSaveRouteHarness()
        ..seedNavigationRecovery(
          requestNonce: '22222222-2222-4222-8222-222222222222',
        );
      await openFromSettings(tester);
      final draft = harness.local.drafts.drafts.values.single;
      var reads = 0;
      harness.local.drafts.onLoadBySession = (account, session) async {
        expect(account, draft.owner.accountId);
        expect(session, draft.owner.sessionId);
        reads++;
        return reads == 1
            ? Result.error(Exception('local read unavailable'))
            : Result.success(draft);
      };
      final resume = tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Riprendi'))
          .onPressed!;
      final discoveries = harness.local.drafts.navigationLoadCalls;
      resume();
      await tester.pumpAndSettle();
      expect(reads, 1);
      expect(harness.local.drafts.navigationLoadCalls, discoveries);
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();
      expect(harness.owner.activation?.owner, draft.owner);
      expect(reads, 2);

      final discovery = Completer<Result<AdminSubmissionDraft?>>();
      harness.local.drafts.onLoadNavigation = (_) => discovery.future;
      final beforeDeparture = harness.local.drafts.navigationLoadCalls;
      harness.back(tester);
      await tester.pumpAndSettle();
      expect(
        harness.local.drafts.navigationLoadCalls,
        greaterThan(beforeDeparture),
      );
      expect(find.byKey(const ValueKey('admin_recovery_card')), findsNothing);
      resume();
      discovery.complete(Result.success(draft));
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(find.byKey(const ValueKey('admin_recovery_card')), findsNothing);
      expect(reads, 2);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('interrupted replacement cannot use A detail to reject B', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
    seedList();
    await openFromSettings(tester);
    await openItem(tester);
    expect(harness.owner.hasLoadedDetail, isTrue);
    harness.back(tester);
    await tester.pumpAndSettle();

    final draft = harness.local.drafts.drafts.values.singleWhere(
      (draft) => draft.owner.submissionId == 2,
    );
    final read = Completer<Result<AdminSubmissionDraft?>>();
    var entered = false;
    harness.local.drafts.onLoad = (_, target) {
      expect(target, 2);
      entered = true;
      return read.future;
    };
    harness.pushEditor(tester, target: 2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(entered, isTrue);
    harness.workspaceNavigator(tester).pop();
    await tester.pumpAndSettle();
    read.complete(Result.success(draft));
    await tester.pump();

    // No B evidence can qualify a moderator action from the new presentation.
    harness.repository.getByIdResults[2] = Result.error(
      Exception('B detail unavailable'),
    );
    harness.pushEditor(tester, target: 2);
    await tester.pumpAndSettle();
    expect(harness.owner.submissionId, 2);
    expect(harness.owner.hasLoadedDetail, isFalse);
    harness.owner.requestReject(activation: harness.owner.activation);
    await tester.pumpAndSettle();
    expect(harness.repository.rejectIds, isEmpty);
    expect(harness.repository.getByIdIds, [1, 2]);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'Workspace departure leaves application verification for the next entry',
    (tester) async {
      harness = AdminSaveRouteHarness();
      final lookup = Completer<UserResponse>();
      harness.auth.onGetUser = (_) => lookup.future;
      harness.router.go(RoutePaths.admin);
      await tester.pumpWidget(harness.app());
      await tester.pump();
      await tester.pump();
      expect(harness.auth.getUserCalls, 1);
      expect(harness.auth.viewModel.isVerifying, isTrue);

      harness.router.go(RoutePaths.settings);
      await tester.pumpAndSettle();
      expect(harness.auth.viewModel.isVerifying, isTrue);
      await tester.tap(find.text('Area redazione'));
      await tester.pump();
      await tester.pump();
      expect(harness.auth.getUserCalls, 1);

      lookup.complete(
        UserResponse.fromJson(harness.auth.client.currentUser!.toJson()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
      expect(harness.auth.getUserCalls, 1);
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
      await openItem(tester);
      final name = find.widgetWithText(TextField, 'Luogo o evento');
      await revealAdminEditorWidget(tester, name);
      await tester.enterText(name, 'Retired focused draft');
      await tester.pumpAndSettle();
      final retiredEditable = tester.widget<EditableText>(
        find.descendant(of: name, matching: find.byType(EditableText)),
      );
      expect(retiredEditable.focusNode.hasPrimaryFocus, isTrue);
      expect(tester.testTextInput.hasAnyClients, isTrue);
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
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(find.bySemanticsLabel('Luogo o evento'), findsNothing);
      expect(find.bySemanticsLabel('Salva modifiche'), findsNothing);
      expect(
        FocusManager.instance.primaryFocus,
        isNot(same(retiredEditable.focusNode)),
      );
      expect(tester.testTextInput.hasAnyClients, isFalse);
      await openItem(tester);
      final successorEditable = tester.widget<EditableText>(
        find.descendant(of: name, matching: find.byType(EditableText)),
      );
      expect(
        successorEditable.focusNode,
        isNot(same(retiredEditable.focusNode)),
      );
      expect(successorEditable.focusNode.hasFocus, isFalse);
      await tester.enterText(name, 'Successor input');
      await tester.pumpAndSettle();
      expect(harness.owner.name, 'Successor input');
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
      await tester.pumpAndSettle();
      final card = find.byKey(const ValueKey('admin_recovery_card'));
      expect(card, findsOneWidget);
      expectAccessibleTap(tester, find.bySemanticsLabel('Riprendi'));
      expectAccessibleTap(tester, find.bySemanticsLabel('Ignora'));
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

  testOwnerUI('failed Workspace verifies replacement session without a tap', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.auth.onGetUser = (_) async =>
        throw AuthRetryableFetchException(message: 'offline');
    await openFromSettings(tester);
    expect(find.text('Riprova'), findsOneWidget);
    expect(harness.auth.getUserCalls, 1);
    harness.auth
      ..refreshToken()
      ..emit(AuthChangeEvent.tokenRefreshed);
    await tester.pumpAndSettle();
    expect(find.text('Riprova'), findsOneWidget);
    expect(harness.auth.getUserCalls, 1);
    harness.auth
      ..onGetUser = null
      ..setUser(harness.auth.client.currentUser)
      ..emit(AuthChangeEvent.signedIn);
    await tester.pumpAndSettle();
    expect(find.byType(AdminDashboardScreen), findsOneWidget);
    expect(harness.auth.getUserCalls, 2);
  }, disposeOwners: () => harness.dispose());

  const firstNonce = '22222222-2222-4222-8222-222222222222';
  const secondNonce = '33333333-3333-4333-8333-333333333333';
  final recoveryCard = find.byKey(const ValueKey('admin_recovery_card'));

  testOwnerUI('dismissing while discovery is held prevents stale recovery', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness()
      ..seedNavigationRecovery(requestNonce: firstNonce);
    await openFromSettings(tester);
    final candidate = harness.local.drafts.drafts.values.single;
    final pending = Completer<Result<AdminSubmissionDraft?>>();
    harness.local.drafts.onLoadNavigation = (_) => pending.future;
    final resume = tester
        .widget<TextButton>(find.widgetWithText(TextButton, 'Riprendi'))
        .onPressed!;
    final beforeRefresh = harness.local.drafts.navigationLoadCalls;
    await tester.tap(find.byTooltip('Aggiorna i contenuti'));
    await tester.pumpAndSettle();
    expect(
      harness.local.drafts.navigationLoadCalls,
      greaterThan(beforeRefresh),
    );
    await tester.tap(find.text('Ignora'));
    pending.complete(Result.success(candidate));
    await tester.pumpAndSettle();
    resume();
    await tester.pumpAndSettle();
    expect(recoveryCard, findsNothing);
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
  }, disposeOwners: () => harness.dispose());

  for (final suppressed in [true, false]) {
    testOwnerUI(
      'replacement recovery respects exact dismissed nonce ($suppressed)',
      (tester) async {
        harness = AdminSaveRouteHarness()
          ..seedNavigationRecovery(requestNonce: firstNonce);
        await openFromSettings(tester);
        final dismissed = harness.local.drafts.drafts.values.single;
        await tester.tap(find.text('Ignora'));
        harness.seedNavigationRecovery(requestNonce: secondNonce);
        await tester.tap(find.byTooltip('Aggiorna i contenuti'));
        await tester.pumpAndSettle();
        final visible = harness.local.drafts.drafts.values.single;
        final replacement = suppressed
            ? dismissed
            : AdminSubmissionDraft(
                owner: visible.owner,
                snapshot: visible.snapshot,
                navigationIntent: AdminNavigationIntent(
                  requestNonce: '44444444-4444-4444-8444-444444444444',
                ),
              );
        harness.local.drafts.drafts[visible.owner.lookupKey] = replacement;
        await tester.tap(find.text('Riprendi'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Impossibile aprire il contributo'),
          findsOneWidget,
        );
        harness.back(tester);
        await tester.pumpAndSettle();
        expect(recoveryCard, suppressed ? findsNothing : findsOneWidget);
        expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
        if (!suppressed) {
          await tester.tap(find.text('Riprendi'));
          await tester.pumpAndSettle();
          final route = tester.widget<AdminSubmissionEditorRoute>(
            find.byType(AdminSubmissionEditorRoute),
          );
          expect(
            route.navigationNonce,
            replacement.navigationIntent!.requestNonce,
          );
          expect(harness.owner.activation?.owner, replacement.owner);
        }
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  for (final fails in [false, true]) {
    testOwnerUI('covered Dashboard settles manual refresh ($fails)', (
      tester,
    ) async {
      harness = AdminSaveRouteHarness()
        ..seedNavigationRecovery(requestNonce: firstNonce);
      await openFromSettings(tester);
      final refresh = Completer<Result<List<AdminSubmission>>>();
      harness.repository.pendingList = refresh;
      await tester.tap(find.byTooltip('Aggiorna i contenuti'));
      await tester.pump();
      expect(find.text('Annulla'), findsOneWidget);
      harness.pushEditor(tester, session: harness.local.owner.sessionId);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionEditorRoute), findsOneWidget);
      harness.repository.pendingList = null;
      refresh.complete(
        fails
            ? Result.error(Exception('refresh failed'))
            : const Result.success([]),
      );
      await tester.pumpAndSettle();
      harness.back(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(AdminDashboardScreen), findsOneWidget);
      expect(find.text('Annulla'), findsNothing);
      expect(find.textContaining('errore durante l'), findsNothing);
      await tester.pumpAndSettle();
    }, disposeOwners: () => harness.dispose());
  }

  testOwnerUI(
    'Create adoption keeps the same Editor and Update opens its own Progress',
    (tester) async {
      harness = AdminSaveRouteHarness();
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final created = sampleAdminSubmission(
        id: 7,
        name: 'Created here',
        description: null,
        category: ContentCategory.unknown,
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
      );
      final updated = sampleAdminSubmission(
        id: 7,
        name: 'Updated here',
        description: null,
        category: ContentCategory.unknown,
        modifiedAtToken: '2026-08-21T00:00:00.123456Z',
      );
      harness.repository
        ..createResult = Result.success(created)
        ..getByIdResults[7] = Result.success(created)
        ..updateResult = Result.success(updated);
      await openFromSettings(tester);
      await tester.tap(find.text('Nuovo contributo'));
      await tester.pumpAndSettle();
      final editor = tester.state(find.byType(AdminSubmissionEditorRoute));
      final before = harness.owner.activation!;
      final session = before.owner.sessionId;
      final city = find.widgetWithText(TextFormField, 'Città');
      final name = find.widgetWithText(TextFormField, 'Luogo o evento');
      await revealAdminEditorWidget(tester, city);
      await tester.enterText(city, 'Campobasso');
      await revealAdminEditorWidget(tester, name);
      await tester.enterText(name, 'Created here');
      await tester.pumpAndSettle();
      final create = find.widgetWithText(FilledButton, 'Crea contributo');
      await revealAdminEditorWidget(tester, create);
      final obsoleteSave = tester.widget<FilledButton>(create).onPressed!;
      await tester.tap(create);
      await tester.pumpAndSettle();
      final createProgress = tester.widget<AdminSubmissionSaveProgressScreen>(
        find.byType(AdminSubmissionSaveProgressScreen),
      );
      expect(createProgress.sessionId, session);
      expect(createProgress.attemptId, harness.owner.saveExecutionId);
      expect(harness.repository.createInputs, hasLength(1));
      await tester.tap(find.text('Torna all’editor'));
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(AdminSubmissionEditorRoute)),
        same(editor),
      );

      final adopted = harness.owner.activation!;
      expect(adopted.owner.submissionId, 7);
      expect(adopted.owner.sessionId, session);
      obsoleteSave();
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      expect(harness.repository.createInputs, hasLength(1));
      expect(harness.repository.updateInputs, isEmpty);
      await revealAdminEditorWidget(tester, name);
      await tester.enterText(name, 'Updated here');
      await tester.pumpAndSettle();
      final update = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, update);
      expect(tester.widget<FilledButton>(update).onPressed, isNotNull);
      await tester.tap(update);
      await tester.pumpAndSettle();
      expect(harness.repository.updateIds, [
        7,
      ], reason: 'Update must be admitted independently of route installation');

      final updateProgress = tester.widget<AdminSubmissionSaveProgressScreen>(
        find.byType(AdminSubmissionSaveProgressScreen),
      );
      expect(updateProgress.sessionId, session);
      expect(updateProgress.attemptId, harness.owner.saveExecutionId);
      expect(updateProgress.attemptId, isNot(createProgress.attemptId));
      expect(harness.repository.createInputs, hasLength(1));
      expect(harness.repository.updateInputs.single.name, 'Updated here');
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('Workspace-era restoration cannot restore its private Editor', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    seedList();
    harness.router.go(RoutePaths.admin);
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    await openItem(tester);
    harness.owner.setName(
      'Saved before restoration',
      activation: harness.owner.activation,
    );
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
    final restoration = await tester.getRestorationData();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    harness.dispose();
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    final verification = Completer<UserResponse>();
    harness.auth.onGetUser = (_) => verification.future;
    await tester.pumpWidget(harness.app());
    await tester.restoreFrom(restoration);
    await tester.pump();
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
    expect(find.byType(AdminDashboardScreen), findsNothing);
    expect(harness.repository.getByIdIds, isEmpty);
    expect(harness.auth.viewModel.authority, isNull);
    expect(harness.auth.viewModel.isVerifying, isTrue);

    final path = harness.router.state.uri.path;
    expect(path, anyOf(RoutePaths.admin, RoutePaths.home));
    verification.complete(
      UserResponse.fromJson(harness.auth.client.currentUser!.toJson()),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
    expect(harness.repository.getByIdIds, isEmpty);
    expect(harness.auth.viewModel.authority, isNotNull);
    expect(harness.owner.saveExecutionId, isNull);
    expect(harness.repository.createInputs, isEmpty);
    expect(harness.repository.updateInputs, isEmpty);
    expect(harness.repository.addAssetCalls, isEmpty);
    expect(harness.local.drafts.saves, isEmpty);
  }, disposeOwners: () => harness.dispose());

  AdminSaveRouteHarness? legacyHarness;
  testOwnerUI(
    'serialized legacy Editor path restores through unknown-route handling',
    (tester) async {
      final current = legacyHarness = AdminSaveRouteHarness(
        persistedTargets: [1],
      );
      const location = '/admin/submissions/1?session=old-session';
      final legacyRouter = GoRouter(
        restorationScopeId: 'router',
        initialLocation: location,
        routes: [
          GoRoute(
            path: '/admin/submissions/:id',
            builder: (_, _) =>
                const Scaffold(body: Text('Legacy private Editor')),
          ),
        ],
      );
      addTearDown(legacyRouter.dispose);
      await tester.pumpWidget(
        MaterialApp.router(
          restorationScopeId: 'admin-save-test',
          routerConfig: legacyRouter,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Legacy private Editor'), findsOneWidget);
      final restoration = await tester.getRestorationData();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(current.app());
      await tester.restoreFrom(restoration);
      await tester.pumpAndSettle();
      expect(find.byType(RouteErrorScreen), findsOneWidget);
      expect(find.byType(AdminSubmissionEditorRoute), findsNothing);
      expect(current.repository.getByIdIds, isEmpty);
    },
    disposeOwners: () => legacyHarness?.dispose(),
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
