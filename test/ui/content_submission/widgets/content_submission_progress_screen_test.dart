import 'dart:async' show TimeoutException, unawaited;
import 'dart:typed_data' show Uint8List;

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/utils/logging/log_event.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../../../support/command_test_support.dart';
import '../../../support/content_submission_command_harness.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/mock_logger.dart';
import '../../../support/predictive_back.dart';

void main() {
  final ownerDisposals = <void Function()>[];
  setUp(ownerDisposals.clear);
  ContentSubmissionViewModel buildViewModel({
    required ContentSubmissionRepository submissionRepository,
    ContentSubmissionFormData? restoredFields,
    ImagePicker? imagePicker,
  }) {
    // _submit null-checks these fields; populate them so the Command can run.
    final owner =
        ContentSubmissionViewModel(
            logger: MockLogger(),
            contentSubmissionRepository: submissionRepository,
            guestIdentityRepository: FakeGuestIdentityRepository(),
            restoredFields: restoredFields,
            imagePicker: imagePicker ?? FakeImagePicker(),
          )
          ..setCity('Campobasso')
          ..setName('Test event')
          ..setUserEmail('test@example.com')
          ..setUserName('Test User');
    ownerDisposals.add(owner.dispose);
    return owner;
  }

  /// Harness mounting the progress screen as the initial route. Use for tests
  /// that never need to pop to a previous page.
  Widget buildProgressFirstApp(ContentSubmissionViewModel viewModel) {
    final router = GoRouter(
      initialLocation: '/progress',
      routes: <RouteBase>[
        GoRoute(
          path: '/home',
          name: RouteNames.home,
          builder: (_, _) => const _HomeMarker(),
        ),
        GoRoute(
          path: '/progress',
          builder: (context, _) => ContentSubmissionProgressScreen(
            viewModel: context.read<ContentSubmissionViewModel>(),
          ),
        ),
      ],
    );
    return ChangeNotifierProvider<ContentSubmissionViewModel>.value(
      value: viewModel,
      child: MaterialApp.router(routerConfig: router),
    );
  }

  /// Harness mounting the home route as the initial route and mirroring the
  /// production route tree (`/contentSubmission` form → `uploadProgress`
  /// child). The caller pushes the form and progress pages on top via
  /// [pushProgress] so pop returns to the form, then home. Use for tests that
  /// exercise pop/back, including the pop-twice-then-push completed exits.
  (GoRouter, Widget) buildHomeFirstApp(ContentSubmissionViewModel viewModel) {
    final router = GoRouter(
      initialLocation: '/home',
      routes: <RouteBase>[
        GoRoute(
          path: '/home',
          name: RouteNames.home,
          builder: (_, _) => const _HomeMarker(),
        ),
        GoRoute(
          path: '/contentSubmission',
          name: RouteNames.contentSubmission,
          builder: (_, _) => const _FormMarker(),
          routes: <RouteBase>[
            GoRoute(
              path: 'uploadProgress',
              name: RouteNames.contentSubmissionUploadProgress,
              builder: (context, _) => ContentSubmissionProgressScreen(
                viewModel: context.read<ContentSubmissionViewModel>(),
              ),
            ),
          ],
        ),
      ],
    );
    return (
      router,
      ChangeNotifierProvider<ContentSubmissionViewModel>.value(
        value: viewModel,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
  }

  /// Pushes the form route (`/contentSubmission`) and then the progress
  /// route on top of it, mirroring the production stack
  /// `[explore → contentSubmission → contentSubmission/uploadProgress]`,
  /// waiting for the form route to mount before pushing its child.
  ///
  /// Returns synchronously without awaiting `pushNamed`: its returned
  /// `Future<String?>` only completes when the pushed route is *popped*
  /// (carrying a result), so awaiting it would hang the test forever.
  ///
  /// This harness deliberately leaves `submit` idle so tests can exercise the
  /// process-restoration recovery state. Callers that need an in-flight upload
  /// start `submit` after this helper returns.
  Future<void> pushProgress(WidgetTester tester, GoRouter router) async {
    unawaited(router.pushNamed(RouteNames.contentSubmission));
    await tester.pumpAndSettle();
    unawaited(router.pushNamed(RouteNames.contentSubmissionUploadProgress));
    await tester.pumpAndSettle();
  }

  testOwnerUI('P1 admission renders running before deferred action starts', (
    tester,
  ) async {
    final repository = ControllableSubmissionRepository();
    final vm = buildViewModel(submissionRepository: repository);
    expect(vm.requestSubmit(), isTrue);
    expect(repository.submitCallCount, 0);
    await tester.pumpWidget(buildProgressFirstApp(vm));
    expect(find.text('Invio in corso...'), findsOneWidget);
    expect(find.textContaining("L'invio è stato interrotto"), findsNothing);
    expect(find.byType(BackButton), findsNothing);
    expect(find.text('Torna alla home'), findsNothing);
    await pumpCommandTurns(tester);
    expect(repository.submitCallCount, 1);
    repository.completeSubmission(Result.error(Exception('remote rejected')));
    await tester.pumpAndSettle();
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('P3 runtime pre-ack failure differs from domain failure', (
    tester,
  ) async {
    final logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
    final original = StateError('unexpected final request');
    final repository = FakeContentSubmissionRepository(
      submitThrownError: original,
    );
    final vm = buildViewModel(submissionRepository: repository);
    await tester.pumpWidget(buildProgressFirstApp(vm));
    expect(vm.requestSubmit(), isTrue);
    await tester.pumpAndSettle();
    expect(vm.submitSnapshot.unexpectedError, same(original));
    expect(vm.submitSnapshot.domainError, isNull);
    expect(
      find.text("Si è verificato un problema imprevisto durante l'invio"),
      findsOneWidget,
    );
    expect(find.text('Riprova'), findsNothing);
    expect(find.text('Torna al modulo'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    expect(logger.eventsOfType<CommandExecutionFailed>(), hasLength(1));
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI(
    'B1 progress rebind ignores retained exit of equal-ID old owner',
    (tester) async {
      final a = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );

      final repository = ControllableSubmissionRepository();
      final b = buildViewModel(
        submissionRepository: repository,
        restoredFields: ContentSubmissionFormData(
          clientSubmissionId: a.state.clientSubmissionId,
          city: 'B city',
          name: 'B name',
          userEmail: 'b@example.test',
          userName: 'B',
        ),
      );

      final current = ValueNotifier(a);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<ContentSubmissionViewModel>(
            valueListenable: current,
            builder: (_, owner, _) =>
                ContentSubmissionProgressScreen(viewModel: owner),
          ),
        ),
      );
      final stale = tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Torna al modulo'),
          )
          .onPressed!;
      current.value = b;
      await tester.pump(Duration.zero);
      expect(b.requestSubmit(), isTrue);
      await pumpCommandTurns(tester);
      expect(find.text('Invio in corso...'), findsOneWidget);
      stale();
      await tester.pump(Duration.zero);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(b.isSubmitting, isTrue);
      expect(repository.submitCallCount, 1);
      repository.completeSubmission(
        Result.error(Exception('B remote rejected')),
      );
      await tester.pumpAndSettle();
      expect(b.submitSnapshot.domainError, isNotNull);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
  );

  group('ContentSubmissionProgressScreen state rendering', () {
    testOwnerUI('idle: shows recovery UI and no retry action', (tester) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      await tester.pumpWidget(buildProgressFirstApp(vm));

      expect(find.byIcon(Symbols.upload), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.textContaining('potrebbe essere arrivato'), findsOneWidget);
      expect(find.textContaining('un duplicato'), findsOneWidget);
      expect(repo.submitCallCount, 0);
      expect(find.byType(BackButton), findsOneWidget);
      expect(find.text('Torna al modulo'), findsOneWidget);
      expect(find.text('Torna alla home'), findsNothing);
      expect(find.text('Nuovo suggerimento'), findsNothing);
      expect(find.text('Riprova'), findsNothing);
      expect(vm.submitSnapshot.idle, isTrue);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('running: shows spinner and no action buttons', (tester) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      await tester.pumpWidget(buildProgressFirstApp(vm));

      expect(vm.requestSubmit(), isTrue);
      expect(vm.requestSubmit(), isFalse);
      await tester.pump(Duration.zero);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Invio in corso...'), findsOneWidget);
      expect(find.text('Torna alla home'), findsNothing);
      expect(find.text('Nuovo suggerimento'), findsNothing);
      expect(find.text('Riprova'), findsNothing);
      expect(find.byType(BackButton), findsNothing);
      expect(vm.isSubmitting, isTrue);
      expect(repo.submitCallCount, 1);

      addTearDown(() => repo.completeSubmission(const Result.success(null)));
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('completed: shows success text and Nuovo suggerimento', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      await tester.pumpWidget(buildProgressFirstApp(vm));

      vm.requestSubmit();
      await tester.pump(Duration.zero);

      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      expect(find.byIcon(Symbols.check_circle), findsOneWidget);
      expect(find.textContaining('inviato con successo'), findsOneWidget);
      expect(find.text('Nuovo suggerimento'), findsOneWidget);
      expect(find.text('Riprova'), findsNothing);
      expect(find.text('Torna alla home'), findsOneWidget);
      expect(vm.submitSnapshot.completed, isTrue);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    for (final failure in <({String name, Exception error})>[
      (name: 'validation', error: TestException('VALIDATION_ERROR')),
      (name: 'authentication', error: TestException('UNAUTHORIZED')),
      (name: 'method', error: TestException('METHOD_NOT_ALLOWED')),
      (name: 'rate limit', error: TestException('RATE_LIMIT_EXCEEDED')),
      (name: 'internal 500', error: TestException('INTERNAL_ERROR')),
      (
        name: 'final-submit transport',
        error: TimeoutException('submit-content timed out'),
      ),
      (
        name: 'malformed acknowledgement',
        error: const FormatException('invalid acknowledgement'),
      ),
      (name: 'unknown final-submit', error: TestException('UNKNOWN_CODE')),
      (
        name: 'preparation 502',
        error: TestException('CLOUDINARY_PREPARATION_ERROR'),
      ),
      (
        name: 'direct-upload terminal',
        error: TestException('direct upload exhausted'),
      ),
      (name: 'unknown', error: TestException('unknown failure')),
    ]) {
      testOwnerUI('${failure.name} error has safe recovery and no retry', (
        tester,
      ) async {
        final repository = FakeContentSubmissionRepository(
          submitResult: Result.error(failure.error),
        );
        final viewModel = buildViewModel(submissionRepository: repository);

        await tester.pumpWidget(buildProgressFirstApp(viewModel));
        await requestAndPump(
          tester,
          viewModel.requestSubmit,
          () => viewModel.isSubmitting,
        );
        await tester.pumpAndSettle();

        expect(
          find.byIcon(Symbols.error_circle_rounded_rounded),
          findsOneWidget,
        );
        expect(find.textContaining('problema durante'), findsOneWidget);
        expect(find.text('Riprova'), findsNothing);
        expect(find.text('Nuovo suggerimento'), findsNothing);
        expect(find.text('Torna alla home'), findsOneWidget);
        expect(find.text('Torna al modulo'), findsOneWidget);
        expect(find.byType(BackButton), findsOneWidget);
        expect(viewModel.submitSnapshot.hasFailure, isTrue);
        expect(repository.submitCallCount, 1);
      }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
    }
  });

  group('ContentSubmissionProgressScreen navigation-only actions', () {
    testOwnerUI(
      'BackButton when completed reveals the already-reset fresh form',
      (tester) async {
        final repo = ControllableSubmissionRepository(
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(
              SubmissionAsset(
                secureUrl: 'https://assets.example/a.jpg',
                width: 1,
                height: 1,
              ),
            ),
          ),
        );
        final vm = buildViewModel(
          submissionRepository: repo,
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => <XFile>[
              XFile.fromData(Uint8List.fromList(<int>[1, 2, 3]), name: 'a.jpg'),
            ],
          ),
        );
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );
        final completedIdentity = vm.state.clientSubmissionId;
        expect(vm.assets, hasLength(1));

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);
        expect(
          // This is the explicit invariant that verifies Provider installed
          // its ChangeNotifier listener for the regression harness.
          // ignore: invalid_use_of_protected_member
          vm.hasListeners,
          isTrue,
          reason: 'Provider must subscribe to the view model.',
        );
        vm.requestSubmit();
        await tester.pump(Duration.zero);
        repo.completeSubmission(const Result.success(null));
        await tester.pumpAndSettle();

        final finalizedIdentity = vm.state.clientSubmissionId;

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(vm.state.clientSubmissionId, finalizedIdentity);
        expect(vm.state.clientSubmissionId, isNot(completedIdentity));
        expect(vm.state.city, isNull);
        expect(vm.assets, isEmpty);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'BackButton after remote failure preserves the same form and photos',
      (tester) async {
        final repo = ControllableSubmissionRepository(
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(
              SubmissionAsset(
                secureUrl: 'https://assets.example/a.jpg',
                width: 1,
                height: 1,
              ),
            ),
          ),
        );
        final vm = buildViewModel(
          submissionRepository: repo,
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => <XFile>[
              XFile.fromData(Uint8List.fromList(<int>[1, 2, 3]), name: 'a.jpg'),
            ],
          ),
        );
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );
        // The attempt persists the guest identity binding.
        final failedState = vm.state.copyWith(boundIdentity: 'test-guest');
        final failedIdentity = vm.state.clientSubmissionId;

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);
        vm.requestSubmit();
        await tester.pump(Duration.zero);
        repo.completeSubmission(Result.error(Exception('boom')));
        await tester.pumpAndSettle();

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        // P2 intent: the error-path back returns to the previous screen
        // (the form) WITHOUT clearing state, so the user can edit and
        // retry. With the production-shaped harness the previous screen is
        // `_FormMarker`, not home.
        expect(vm.state, failedState);
        expect(vm.state.clientSubmissionId, failedIdentity);
        expect(vm.assets, hasLength(1));
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('Nuovo suggerimento reveals the already-reset fresh form', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      final completedIdentity = vm.state.clientSubmissionId;

      final (router, app) = buildHomeFirstApp(vm);
      await tester.pumpWidget(app);
      await pushProgress(tester, router);
      vm.requestSubmit();
      await tester.pump(Duration.zero);
      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      final finalizedIdentity = vm.state.clientSubmissionId;

      await tester.tap(find.text('Nuovo suggerimento'));
      await tester.pumpAndSettle();

      expect(vm.state.clientSubmissionId, finalizedIdentity);
      expect(vm.state.clientSubmissionId, isNot(completedIdentity));
      expect(vm.state.city, isNull);
      expect(find.byType(_FormMarker), findsOneWidget);
      expect(find.byType(_HomeMarker), findsNothing);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('OS back when completed reveals the already-reset fresh form', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      final (router, app) = buildHomeFirstApp(vm);
      await tester.pumpWidget(app);
      await pushProgress(tester, router);
      vm.requestSubmit();
      await tester.pump(Duration.zero);
      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      final finalizedIdentity = vm.state.clientSubmissionId;

      // Simulate the OS back gesture by dispatching it at the binding level,
      // which routes through `PopScope.onPopInvokedWithResult` rather than
      // the explicit AppBar chevron tap path.
      final handled = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(handled, isTrue);
      expect(vm.state.clientSubmissionId, finalizedIdentity);
      expect(find.byType(_FormMarker), findsOneWidget);
      expect(find.byType(_HomeMarker), findsNothing);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('OS back when error does not clear and pops to the form', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      final (router, app) = buildHomeFirstApp(vm);
      await tester.pumpWidget(app);
      await pushProgress(tester, router);
      vm.requestSubmit();
      await tester.pump(Duration.zero);
      repo.completeSubmission(Result.error(Exception('boom')));
      await tester.pumpAndSettle();

      final handled = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(handled, isTrue);
      expect(find.byType(_FormMarker), findsOneWidget);
      expect(find.byType(_HomeMarker), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'BackButton while idle pops to form without clearing or retrying',
      (tester) async {
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(repo.submitCallCount, 0);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'Torna al modulo while idle pops to form without clearing or retrying',
      (tester) async {
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);

        await tester.tap(find.text('Torna al modulo'));
        await tester.pumpAndSettle();

        expect(repo.submitCallCount, 0);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'OS back while idle pops to form without clearing or retrying',
      (tester) async {
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);

        final handled = await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(handled, isTrue);
        expect(repo.submitCallCount, 0);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('OS back while running is blocked and does not pop', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

      final (router, app) = buildHomeFirstApp(vm);
      await tester.pumpWidget(app);
      await pushProgress(tester, router);
      vm.requestSubmit();
      await tester.pump(Duration.zero);

      final handled = await tester.binding.handlePopRoute();
      // The spinner keeps animating, so a single pump is enough here.
      await tester.pump(Duration.zero);

      expect(handled, isTrue);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(find.byType(_FormMarker), findsNothing);
      expect(vm.isSubmitting, isTrue);

      addTearDown(() => repo.completeSubmission(const Result.success(null)));
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'predictive back while idle pops to form without clearing or retrying',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final repo = ControllableSubmissionRepository();
          final vm = buildViewModel(submissionRepository: repo);

          final (router, app) = buildHomeFirstApp(vm);
          await tester.pumpWidget(app);
          await pushProgress(tester, router);

          await startPredictiveBack(tester);
          expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

          await commitPredictiveBack(tester);

          expect(repo.submitCallCount, 0);
          expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
          expect(find.byType(_FormMarker), findsOneWidget);
          expect(find.byType(_HomeMarker), findsNothing);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'predictive back while running does not pop the progress route',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          final repo = ControllableSubmissionRepository();
          final vm = buildViewModel(submissionRepository: repo);

          final (router, app) = buildHomeFirstApp(vm);
          await tester.pumpWidget(app);
          await pushProgress(tester, router);
          vm.requestSubmit();
          await tester.pump(Duration.zero);

          await startPredictiveBack(tester);
          expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

          // Commit the gesture without settling: the running spinner is an
          // infinite animation, so `pumpAndSettle` would never settle.
          await commitPredictiveBack(tester, settle: false);

          expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
          expect(find.byType(_FormMarker), findsNothing);
          expect(vm.isSubmitting, isTrue);

          addTearDown(
            () => repo.completeSubmission(const Result.success(null)),
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'Torna al modulo after error pops once and performs no lifecycle work',
      (tester) async {
        final repo = FakeContentSubmissionRepository(
          submitResult: Result.error(TestException('ordinary failure')),
          uploadImageTaskResult: FakeImageUploadTask.completed(
            const Result.success(
              SubmissionAsset(
                secureUrl: 'https://assets.example/a.jpg',
                width: 1,
                height: 1,
              ),
            ),
          ),
        );
        final vm = buildViewModel(
          submissionRepository: repo,
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => <XFile>[
              XFile.fromData(Uint8List.fromList(<int>[1, 2, 3]), name: 'a.jpg'),
            ],
          ),
        );
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);
        await requestAndPump(tester, vm.requestSubmit, () => vm.isSubmitting);
        await tester.pumpAndSettle();

        expect(repo.submitCallCount, 1);
        expect(repo.uploadedImages, hasLength(1));
        final failedIdentity = vm.state.clientSubmissionId;
        final failedState = vm.state;
        expect(vm.assets, hasLength(1));
        expect(find.text('Riprova'), findsNothing);
        expect(find.text('Torna al modulo'), findsOneWidget);

        await tester.tap(find.text('Torna al modulo'));
        await tester.pumpAndSettle();

        expect(repo.submitCallCount, 1);
        expect(repo.uploadedImages, hasLength(1));
        expect(vm.state, failedState);
        expect(vm.state.clientSubmissionId, failedIdentity);
        expect(vm.assets, hasLength(1));
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(find.byType(_HomeMarker), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('Torna alla home navigates without another reset', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      final completedIdentity = vm.state.clientSubmissionId;

      await tester.pumpWidget(buildProgressFirstApp(vm));
      vm.requestSubmit();
      await tester.pump(Duration.zero);
      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      final finalizedIdentity = vm.state.clientSubmissionId;

      await tester.tap(find.text('Torna alla home'));
      await tester.pumpAndSettle();

      expect(vm.state.clientSubmissionId, finalizedIdentity);
      expect(vm.state.clientSubmissionId, isNot(completedIdentity));
      expect(find.byType(_HomeMarker), findsOneWidget);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'repeated completed Home actions cannot retire the fresh session',
      (tester) async {
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);
        await tester.pumpWidget(buildProgressFirstApp(vm));
        vm.requestSubmit();
        await tester.pump(Duration.zero);
        repo.completeSubmission(const Result.success(null));
        await tester.pumpAndSettle();

        final finalizedIdentity = vm.state.clientSubmissionId;
        final home = tester.widget<TextButton>(
          find.widgetWithText(TextButton, 'Torna alla home'),
        );
        home.onPressed!();
        home.onPressed!();
        await tester.pumpAndSettle();

        expect(find.byType(_HomeMarker), findsOneWidget);
        expect(vm.state.clientSubmissionId, finalizedIdentity);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'completed navigation does not rotate the fresh session twice',
      (tester) async {
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);

        final (router, app) = buildHomeFirstApp(vm);
        await tester.pumpWidget(app);
        await pushProgress(tester, router);
        vm.requestSubmit();
        await tester.pump(Duration.zero);
        repo.completeSubmission(const Result.success(null));
        await tester.pumpAndSettle();

        final firstFinalizedIdentity = vm.state.clientSubmissionId;

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(vm.state.clientSubmissionId, firstFinalizedIdentity);
        expect(find.byType(_FormMarker), findsOneWidget);

        vm
          ..setCity('Campobasso')
          ..setName('Second test event')
          ..setUserEmail('second@example.com')
          ..setUserName('Second Test User');

        await pushProgress(tester, router);
        vm.requestSubmit();
        await tester.pump(Duration.zero);

        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        expect(repo.submitCallCount, 2);

        repo.completeSubmission(const Result.success(null));
        await tester.pumpAndSettle();

        final secondFinalizedIdentity = vm.state.clientSubmissionId;

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(vm.state.clientSubmissionId, secondFinalizedIdentity);
        expect(find.byType(_FormMarker), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });
}

class _HomeMarker extends StatelessWidget {
  const _HomeMarker();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('HOME_MARKER')));
}

class _FormMarker extends StatelessWidget {
  const _FormMarker();

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('FORM_MARKER')));
}
