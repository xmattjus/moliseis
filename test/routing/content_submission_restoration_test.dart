import 'dart:async' show unawaited;

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_submission_draft.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../support/command_test_support.dart';
import '../support/fake_image_picker.dart';
import '../support/fake_repositories.dart';
import '../support/mock_logger.dart';

void main() {
  group('content submission restoration', () {
    testOwnerUI(
      'restored idle progress returns to the recoverable form without '
      'retrying or clearing',
      (tester) async {
        final holder = _FixtureHolder();

        await tester.pumpWidget(_RestorableHarness(holder: holder));
        await tester.pumpAndSettle();
        final before = holder.fixture!;

        unawaited(before.router.pushNamed(RouteNames.contentSubmission));
        await tester.pumpAndSettle();

        // Mirror production: submit begins before the progress route is pushed.
        before.viewModel.requestSubmit();
        unawaited(
          before.router.pushNamed(RouteNames.contentSubmissionUploadProgress),
        );
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);

        expect(before.viewModel.isSubmitting, isTrue);
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

        // Keep the old request pending through process death. The new fixture
        // receives a fresh view model, exactly as production does.

        await tester.restartAndRestore();
        await tester.pumpAndSettle();

        before.submissionRepository.completeSubmission(
          const Result.success(null),
        );
        await pumpCommandTurns(tester);
        await tester.pump(const Duration(milliseconds: 50));
        await pumpCommandTurns(tester);

        final after = holder.fixture!;
        expect(after, isNot(same(before)));
        expect(after.viewModel, isNot(same(before.viewModel)));
        expect(after.viewModel.submitSnapshot.idle, isTrue);
        expect(after.viewModel.state.city, 'Campobasso');
        expect(after.viewModel.state.name, 'Test event');
        expect(
          after.viewModel.state.clientSubmissionId,
          _FixtureHolder.persistedClientSubmissionId,
        );
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        expect(find.byIcon(Symbols.upload), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(find.byType(BackButton), findsOneWidget);
        expect(find.text('Torna al modulo'), findsOneWidget);
        expect(after.submissionRepository.submitCallCount, 0);

        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();

        expect(holder.draftRepository.clearDraftCalled, isFalse);
        expect(after.submissionRepository.submitCallCount, 0);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);

        unawaited(
          after.router.pushNamed(RouteNames.contentSubmissionUploadProgress),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Torna al modulo'));
        await tester.pumpAndSettle();

        expect(holder.draftRepository.clearDraftCalled, isFalse);
        expect(after.submissionRepository.submitCallCount, 0);
        expect(
          after.viewModel.state.clientSubmissionId,
          _FixtureHolder.persistedClientSubmissionId,
        );
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(_FormMarker), findsOneWidget);

        // The recovery exit performs one pop only; no duplicate form is left.
        after.router.pop();
        await tester.pumpAndSettle();
        expect(find.byType(_FormMarker), findsNothing);
        expect(find.byType(_HomeMarker), findsOneWidget);
      },
    );
  });
}

final class _FixtureHolder {
  _FixtureHolder()
    : draftRepository = FakeContentSubmissionDraftRepository(
        loadDraftResult: Result.success(
          ContentSubmissionDraft(
            clientSubmissionId: persistedClientSubmissionId,
            city: 'Campobasso',
            name: 'Test event',
            userEmail: 'test@example.com',
            userName: 'Test User',
          ),
        ),
      );

  static const persistedClientSubmissionId =
      '00000000-0000-4000-8000-000000000001';

  final FakeContentSubmissionDraftRepository draftRepository;
  _RestorationFixture? fixture;
}

final class _RestorationFixture {
  _RestorationFixture({required this.draftRepository}) {
    submissionRepository = ControllableSubmissionRepository();
    viewModel = ContentSubmissionViewModel(
      logger: MockLogger(),
      contentSubmissionRepository: submissionRepository,
      draftRepository: draftRepository,
      guestIdentityRepository: FakeGuestIdentityRepository(),
      stagedAssetRepository: FakeContentSubmissionStagedAssetRepository(),
      imagePicker: FakeImagePicker(),
    );
    unawaited(viewModel.initialize());
    router = GoRouter(
      initialLocation: RoutePaths.home,
      restorationScopeId: 'router',
      routes: <RouteBase>[
        GoRoute(
          path: RoutePaths.home,
          name: RouteNames.home,
          builder: (_, _) => const _HomeMarker(),
        ),
        GoRoute(
          path: RoutePaths.contentSubmission,
          name: RouteNames.contentSubmission,
          builder: (_, _) => const _FormMarker(),
          routes: <RouteBase>[
            GoRoute(
              path: RoutePaths.contentSubmissionUploadProgress,
              name: RouteNames.contentSubmissionUploadProgress,
              builder: (_, _) =>
                  ContentSubmissionProgressScreen(viewModel: viewModel),
            ),
          ],
        ),
      ],
    );
  }

  final FakeContentSubmissionDraftRepository draftRepository;
  late final ControllableSubmissionRepository submissionRepository;
  late final ContentSubmissionViewModel viewModel;
  late final GoRouter router;

  Widget get app =>
      MaterialApp.router(restorationScopeId: 'app', routerConfig: router);

  void dispose() {
    router.dispose();
    viewModel.dispose();
  }
}

class _RestorableHarness extends StatefulWidget {
  const _RestorableHarness({required this.holder});

  final _FixtureHolder holder;

  @override
  State<_RestorableHarness> createState() => _RestorableHarnessState();
}

class _RestorableHarnessState extends State<_RestorableHarness> {
  late final _RestorationFixture fixture = _RestorationFixture(
    draftRepository: widget.holder.draftRepository,
  );

  @override
  void initState() {
    super.initState();
    widget.holder.fixture = fixture;
  }

  @override
  void dispose() {
    fixture.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => fixture.app;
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
