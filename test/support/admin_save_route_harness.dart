import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/models/admin_submission_draft.dart';
import 'package:moliseis/domain/models/admin_submission_staged_asset.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/admin_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/routing/router.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/utils/result.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_draft_repositories.dart';
import 'fake_repositories.dart';
import 'mock_gotrue_client.dart';
import 'sync_harness.dart';

/// Production Admin routes composed with the existing sync and local fakes.
final class AdminSaveRouteHarness {
  AdminSaveRouteHarness({
    Iterable<int> persistedTargets = const [],
    bool gatedSync = false,
    ImagePicker? imagePicker,
  }) : sync = SyncHarness(gated: gatedSync) {
    for (final id in persistedTargets) {
      final draftOwner = AdminDraftOwner(
        accountId: AdminDraftSessionHarness.accountA,
        submissionId: id,
      );
      final detail = sampleAdminSubmission(
        id: id,
        name: 'Target $id',
        description: null,
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
      );
      final fields = AdminDraftSnapshot(
        category: ContentCategory.history,
        city: 'Campobasso',
        name: 'Target $id',
      );
      local.drafts.drafts[draftOwner.lookupKey] = AdminSubmissionDraft(
        owner: draftOwner,
        snapshot: fields,
        remoteBaseline: AdminRemoteBaseline(
          snapshot: fields,
          status: detail.status,
          modifiedAt: detail.modifiedAt,
          modifiedAtToken: detail.modifiedAtToken,
        ),
      );
      repository.getByIdResults[id] = Result.success(detail);
    }
    final user = User.fromJson({
      ...makeAuthUser(isAdmin: true).toJson(),
      'id': AdminDraftSessionHarness.accountA,
    })!;
    auth = ControllableAdminAuth(initialUser: user);
    owner = AdminSubmissionEditorViewModel(
      repository: repository,
      contentSubmissionRepository: content,
      draftSession: local.session,
      imagePicker: imagePicker,
    )..bindAuth(auth.viewModel);
    router = buildAppRouter(syncViewModel: sync.viewModel);
  }

  final SyncHarness sync;
  final local = AdminDraftSessionHarness();
  final repository = FakeAdminContentSubmissionRepository(
    createResult: Result.success(
      sampleAdminSubmission(
        description: null,
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
      ),
    ),
    getByIdResults: {
      1: Result.success(
        sampleAdminSubmission(
          description: null,
          modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        ),
      ),
    },
  );
  final content = FakeContentSubmissionRepository();
  late final ControllableAdminAuth auth;
  late final AdminSubmissionEditorViewModel owner;
  late final GoRouter router;
  VoidCallback? _cancelQueuedPush;

  /// Seeds an interrupted checkpoint and a private staged asset for its owner.
  void seedNavigationRecovery({required String requestNonce}) {
    final draftOwner = local.owner;
    local.drafts.drafts[draftOwner.lookupKey] = AdminSubmissionDraft(
      owner: draftOwner,
      snapshot: AdminDraftSnapshot(
        name: 'Private checkpoint',
        latitudeText: '41,',
      ),
      navigationIntent: AdminNavigationIntent(requestNonce: requestNonce),
    );
    local.staged.onResolve = (_) async =>
        Result.error(Exception('Fixture preview unavailable.'));
    final digest = 'a' * 40;
    local.staged.assets[draftOwner] = [
      AdminSubmissionStagedAsset(
        owner: draftOwner,
        digest: digest,
        relativePath: '${draftOwner.accountId}/${draftOwner.sessionId}/$digest',
      ),
    ];
  }

  /// Retains one application owner across editor/progress page reconstruction.
  Widget app({ThemeData? theme, AdminSubmissionEditorViewModel? editorOwner}) =>
      MultiProvider(
        providers: [
          ...buildSyncProviders(sync, auth: auth),
          Provider<AdminContentSubmissionRepository>.value(value: repository),
          Provider<AdminSubmissionDraftRepository>.value(value: local.drafts),
          Provider<ContentSubmissionRepository>.value(value: content),
          ChangeNotifierProvider<AdminSubmissionEditorViewModel>.value(
            value: editorOwner ?? owner,
          ),
        ],
        child: MaterialApp.router(
          scaffoldMessengerKey: $scaffoldMessengerKey,
          restorationScopeId: 'admin-save-test',
          routerConfig: router,
          theme: theme,
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: const [Locale('en'), Locale('it')],
        ),
      );

  /// Opens the Workspace entry and one local Editor above its Dashboard.
  Future<void> openEditor(
    WidgetTester tester, {
    int? target,
    ThemeData? theme,
  }) async {
    router.go('/admin');
    await tester.pumpWidget(app(theme: theme));
    await tester.pumpAndSettle();
    pushEditor(tester, target: target);
    await tester.pumpAndSettle();
  }

  /// The authorized private Navigator owning Dashboard and Editor pages.
  NavigatorState workspaceNavigator(WidgetTester tester) => Navigator.of(
    tester.element(find.byType(AdminDashboardScreen, skipOffstage: false)),
  );

  /// Pushes a local Editor exactly as Dashboard does for [target]/[session].
  ///
  /// Before the Workspace is mounted and authorized, the push waits for the
  /// Dashboard frame by frame, so callers may request it before pumping.
  void pushEditor(WidgetTester tester, {int? target, String? session}) {
    _cancelQueuedPush?.call();
    final dashboard = find.byType(AdminDashboardScreen, skipOffstage: false);
    if (dashboard.evaluate().isNotEmpty) {
      _pushEditor(tester, target: target, session: session);
      return;
    }

    final locations = router.routeInformationProvider;
    if (locations.value.uri.path != '/admin') router.go('/admin');

    void observeLocation() {
      if (locations.value.uri.path != '/admin') _cancelQueuedPush?.call();
    }

    var cancelled = false;
    void cancel() {
      cancelled = true;
      locations.removeListener(observeLocation);
      _cancelQueuedPush = null;
    }

    _cancelQueuedPush = cancel;
    locations.addListener(observeLocation);
    void pushWhenAuthorized(int framesRemaining) {
      if (cancelled) return;
      if (dashboard.evaluate().isNotEmpty) {
        cancel();
        _pushEditor(tester, target: target, session: session);
        return;
      }
      if (auth.viewModel.verificationFailed) {
        cancel();
        throw StateError('Cannot push a test Editor: verification failed.');
      }
      if (framesRemaining == 0) {
        cancel();
        throw StateError('Cannot push a test Editor: frame limit reached.');
      }
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => pushWhenAuthorized(framesRemaining - 1))
        ..scheduleFrame();
    }

    pushWhenAuthorized(12);
  }

  void _pushEditor(WidgetTester tester, {int? target, String? session}) {
    final dashboard = tester.widget<AdminDashboardScreen>(
      find.byType(AdminDashboardScreen, skipOffstage: false),
    );
    workspaceNavigator(tester).push<Object?>(
      MaterialPageRoute(
        builder: (_) => AdminSubmissionEditorRoute(
          viewModel: owner,
          auth: auth.viewModel,
          authority: dashboard.authority,
          submissionId: target,
          sessionId: session,
          workspaceActive: dashboard.workspaceActive,
        ),
      ),
    );
  }

  /// Leaves a current Editor through ordinary Back, then opens the next one,
  /// as Dashboard admits one Editor at a time.
  Future<void> reopen(
    WidgetTester tester, {
    int? target,
    String? session,
  }) async {
    final editor = find.byType(AdminSubmissionEditorRoute);
    if (editor.evaluate().isNotEmpty &&
        ModalRoute.of(tester.element(editor))?.isCurrent == true) {
      back(tester);
      await tester.pumpAndSettle();
    }
    final dashboard = find.byType(AdminDashboardScreen);
    if (dashboard.evaluate().length != 1 ||
        ModalRoute.of(tester.element(dashboard))?.isCurrent != true ||
        find
            .byType(AdminSubmissionEditorRoute, skipOffstage: false)
            .evaluate()
            .isNotEmpty) {
      throw TestFailure(
        'Resolve the current Editor departure before reopening.',
      );
    }
    _pushEditor(tester, target: target, session: session);
    await tester.pumpAndSettle();
  }

  /// Ordinary local Back of the top private page (PopScope applies).
  void back(WidgetTester tester) => workspaceNavigator(tester).maybePop();

  /// Owners are released by testOwnerUI after unmounting the routes.
  void dispose() {
    _cancelQueuedPush?.call();
    router.dispose();
    owner.dispose();
    auth.dispose();
    sync.viewModel.dispose();
  }
}
