import 'dart:async' show Completer, unawaited;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderSliver;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/services/url_launch_service.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_submission_draft.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/content_submission_draft_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/checkbox_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_description_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthResponse;

import '../../../support/command_test_support.dart';
import '../../../support/content_submission_command_harness.dart';
import '../../../support/content_submission_form_support.dart';
import '../../../support/fake_external_url_service.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/fixtures.dart';
import '../../../support/mock_gotrue_client.dart';
import '../../../support/mock_logger.dart';

void main() {
  final ownerDisposals = <void Function()>[];
  setUp(ownerDisposals.clear);
  ContentSubmissionViewModel buildViewModel({
    required ControllableSubmissionRepository submissionRepository,
    ContentSubmissionDraftRepository? draftRepository,
    FakeImagePicker? imagePicker,
    GuestIdentityRepository? guestIdentityRepository,
  }) {
    final owner = ContentSubmissionViewModel(
      logger: MockLogger(),
      contentSubmissionRepository: submissionRepository,
      draftRepository:
          draftRepository ?? FakeContentSubmissionDraftRepository(),
      guestIdentityRepository:
          guestIdentityRepository ?? FakeGuestIdentityRepository(),
      stagedAssetRepository: FakeContentSubmissionStagedAssetRepository(),
      imagePicker: imagePicker ?? FakeImagePicker(),
    );
    ownerDisposals.add(owner.dispose);
    return owner;
  }

  // The screen hosts several nested Scrollables (the main CustomScrollView
  // plus the horizontal asset ListView). Picking the first one in widget
  // order is brittle: it depends on traversal order staying stable across
  // Flutter versions and on no other Scrollable being inserted ahead of the
  // main scroll view. Anchor the finder to the explicitly-keyed
  // CustomScrollView, then resolve the Scrollable it builds internally via
  // `find.descendant`. The key keeps the lookup stable even if the widget
  // subtree is restructured.
  final mainScrollable = find
      .descendant(
        of: find.byKey(const ValueKey('content_submission_scroll')),
        matching: find.byType(Scrollable),
      )
      .first;

  /// Scrolls the main scrollable until the [TextFormField] labelled with
  /// [labelText] is visible, then enters [value] into it.
  Future<void> enterLabeledField(
    WidgetTester tester,
    String labelText,
    String value,
  ) async {
    final field = find.widgetWithText(TextFormField, labelText);
    await tester.scrollUntilVisible(field, 200, scrollable: mainScrollable);
    await tester.enterText(field, value);
    await tester.pump(Duration.zero);
  }

  Future<void> scrollToAndTap(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 200, scrollable: mainScrollable);
    await tester.ensureVisible(finder);
    await tester.pump(Duration.zero);
    await tester.tap(finder);
    await tester.pump(Duration.zero);
  }

  Future<void> tapLegalLink(WidgetTester tester, String label) =>
      scrollToAndTap(tester, find.text(label));

  Finder formBoundaryAbsorber() => find
      .ancestor(
        of: find.byKey(const ValueKey('content_submission_scroll')),
        matching: find.byType(AbsorbPointer),
      )
      .first;

  Widget buildApp(
    ContentSubmissionViewModel viewModel, {
    UrlLaunchService? urlLaunchService,
    Object? Function()? acquireTransition,
    void Function(Object token)? releaseTransition,
    String initialLocation = '/submission',
    void Function(GoRouter router)? onRouterCreated,
    ValueNotifier<ContentSubmissionViewModel>? providedOwner,
    bool bindPresentation = false,
  }) {
    Object? transitionOwner;
    Object? defaultAcquireTransition() {
      if (transitionOwner != null) return null;
      return transitionOwner = Object();
    }

    void defaultReleaseTransition(Object token) {
      if (identical(transitionOwner, token)) transitionOwner = null;
    }

    final resolvedAcquireTransition =
        acquireTransition ?? defaultAcquireTransition;
    final resolvedReleaseTransition =
        releaseTransition ?? defaultReleaseTransition;

    final router = GoRouter(
      initialLocation: initialLocation,
      routes: <RouteBase>[
        GoRoute(
          path: '/home',
          name: RouteNames.home,
          builder: (_, _) => const Scaffold(body: Text('HOME_MARKER')),
        ),
        GoRoute(
          path: '/submission',
          name: RouteNames.contentSubmission,
          builder: (context, _) => ContentSubmissionScreen(
            viewModel: bindPresentation
                ? context.watch<ContentSubmissionViewModel>()
                : viewModel,
            acquireTransition: resolvedAcquireTransition,
            releaseTransition: resolvedReleaseTransition,
          ),
          routes: <RouteBase>[
            GoRoute(
              path: 'uploadProgress',
              name: RouteNames.contentSubmissionUploadProgress,
              builder: (context, _) => ContentSubmissionProgressScreen(
                viewModel: bindPresentation
                    ? context.watch<ContentSubmissionViewModel>()
                    : viewModel,
              ),
            ),
          ],
        ),
      ],
    );
    onRouterCreated?.call(router);
    final app = Provider<UrlLaunchService>.value(
      value: urlLaunchService ?? UrlLaunchService(logger: MockLogger()),
      child: MaterialApp.router(
        scaffoldMessengerKey: $scaffoldMessengerKey,
        routerConfig: router,
        localizationsDelegates: const [
          FlutterQuillLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: const [Locale('en'), Locale('it')],
      ),
    );
    if (providedOwner == null) return app;
    return ValueListenableBuilder<ContentSubmissionViewModel>(
      valueListenable: providedOwner,
      builder: (_, owner, child) =>
          ChangeNotifierProvider<ContentSubmissionViewModel>.value(
            value: owner,
            child: child,
          ),
      child: app,
    );
  }

  /// Enters text into all required form fields and accepts the terms checkbox
  /// so both forms validate.
  Future<void> fillValidForm(WidgetTester tester) async {
    await enterLabeledField(tester, 'Città', 'Campobasso');
    await enterLabeledField(tester, 'Luogo o evento', 'Test Event');
    await enterLabeledField(tester, 'E-mail', 'test@example.com');
    await enterLabeledField(tester, 'Autore', 'Test User');

    final termsCheckbox = find.descendant(
      of: find.byType(CheckboxFormField),
      matching: find.byType(Checkbox),
    );
    await scrollToAndTap(tester, termsCheckbox);
  }

  for (final unmount in [false, true]) {
    testOwnerUI(
      'B3 obsolete recovery post-frame ${unmount ? 'unmount' : 'replacement'}',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          var retrievalA = 0;
          var retrievalB = 0;
          final a = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
            imagePicker: FakeImagePicker(
              onRetrieveLostData: () async {
                retrievalA++;
                return LostDataResponse.empty();
              },
            ),
          );
          final b = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
            imagePicker: FakeImagePicker(
              onRetrieveLostData: () async {
                retrievalB++;
                return LostDataResponse.empty();
              },
            ),
          );
          await a.initialize();
          await b.initialize();
          final current = ValueNotifier<ContentSubmissionViewModel?>(null);
          addTearDown(current.dispose);
          final binding = tester.binding;
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: const [
                FlutterQuillLocalizations.delegate,
                ...GlobalMaterialLocalizations.delegates,
              ],
              supportedLocales: const [Locale('en'), Locale('it')],
              home: ValueListenableBuilder<ContentSubmissionViewModel?>(
                valueListenable: current,
                builder: (_, owner, _) => owner == null
                    ? const SizedBox.shrink()
                    : ContentSubmissionScreen(
                        viewModel: owner,
                        acquireTransition: Object.new,
                        releaseTransition: (_) {},
                      ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final presentation = tester.element(
            find.byWidgetPredicate(
              (widget) =>
                  widget is ValueListenableBuilder<ContentSubmissionViewModel?>,
            ),
          );
          current.value = a;
          binding.buildOwner!.buildScope(
            presentation,
            () => presentation.rebuild(force: true),
          );
          expect(
            find
                .byType(ContentSubmissionScreen, skipOffstage: false)
                .evaluate()
                .length,
            1,
          );
          expect(retrievalA, 0);
          current.value = unmount ? null : b;
          binding.buildOwner!.buildScope(
            presentation,
            () => presentation.rebuild(force: true),
          );
          if (unmount) {
            binding.buildOwner!.finalizeTree();
          } else {
            expect(
              tester
                  .widget<ContentSubmissionScreen>(
                    find.byType(ContentSubmissionScreen, skipOffstage: false),
                  )
                  .viewModel,
              same(b),
            );
          }
          await tester.pump(Duration.zero);
          await pumpCommandTurns(tester);
          expect(retrievalA, 0);
          expect(retrievalB, unmount ? 0 : 1);
          expect(a.retrieveLostAssetsSnapshot.idle, isTrue);
          expect(tester.takeException(), isNull);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  }

  for (final sameIdentity in [false, true]) {
    testOwnerUI('B1 form owner replacement resets keys same ID $sameIdentity', (
      tester,
    ) async {
      final a = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );
      await a.initialize();
      a
        ..setCity('A city')
        ..setName('A name');
      final b = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            ContentSubmissionDraft(
              clientSubmissionId: sameIdentity
                  ? a.state.clientSubmissionId
                  : null,
              city: 'B city',
              name: 'B name',
            ),
          ),
        ),
      );
      await b.initialize();
      final current = ValueNotifier(a);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        buildApp(a, providedOwner: current, bindPresentation: true),
      );
      await tester.pumpAndSettle();
      final keys = tester
          .widgetList<Form>(find.byType(Form))
          .map((form) => form.key)
          .toList();
      final stale = tester
          .widget<TextFormField>(find.widgetWithText(TextFormField, 'Città'))
          .onChanged!;
      current.value = b;
      await tester.pumpAndSettle();
      final rebound = tester
          .widgetList<Form>(find.byType(Form))
          .map((form) => form.key)
          .toList();
      expect(rebound, hasLength(keys.length));
      for (var index = 0; index < keys.length; index++) {
        expect(rebound[index], isNot(same(keys[index])));
      }
      expect(find.text('B city'), findsOneWidget);
      final stateB = b.state;
      stale('obsolete A edit');
      a.setCity('A changed later');
      await tester.pump(Duration.zero);
      expect(b.state, same(stateB));
      expect(find.text('B city'), findsOneWidget);
      expect(find.text('A changed later'), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  }

  testOwnerUI(
    'B4 Provider replacement revokes old boundary before State rebind',
    (tester) async {
      final pending = Completer<Result<void>>();
      final drafts = FakeContentSubmissionDraftRepository()
        ..pendingSaveDraft = pending;
      final repository = ControllableSubmissionRepository();
      final a = buildViewModel(
        submissionRepository: repository,
        draftRepository: drafts,
      );
      final b = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );
      await a.initialize();
      await b.initialize();
      a.setCity('A dirty');
      final current = ValueNotifier(a);
      addTearDown(current.dispose);
      final links = FakeExternalUrlService(logger: MockLogger());
      final released = <Object>[];
      await tester.pumpWidget(
        buildApp(
          a,
          providedOwner: current,
          urlLaunchService: UrlLaunchService(
            logger: MockLogger(),
            externalUrlService: links,
          ),
          acquireTransition: Object.new,
          releaseTransition: released.add,
        ),
      );
      await tapLegalLink(tester, 'Termini e condizioni');
      expect(drafts.saveDraftCallCount, 1);
      current.value = b;
      await tester.pump(Duration.zero);
      expect(
        tester
            .widget<ContentSubmissionScreen>(
              find.byType(ContentSubmissionScreen),
            )
            .viewModel,
        same(a),
      );
      final stateB = b.state;
      pending.complete(const Result.success(null));
      await tester.pumpAndSettle();
      expect(links.launchedUrls, isEmpty);
      expect(repository.submitCallCount, 0);
      expect(b.state, same(stateB));
      expect(released, hasLength(1));
      expect(find.byType(SnackBar), findsNothing);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
  );

  testOwnerUI('B5 old finally cannot release the new owner boundary', (
    tester,
  ) async {
    final pendingA = Completer<Result<void>>();
    final pendingB = Completer<Result<void>>();
    final draftsA = FakeContentSubmissionDraftRepository()
      ..pendingSaveDraft = pendingA;
    final draftsB = FakeContentSubmissionDraftRepository()
      ..pendingSaveDraft = pendingB;
    final a = buildViewModel(
      submissionRepository: ControllableSubmissionRepository(),
      draftRepository: draftsA,
    );
    final b = buildViewModel(
      submissionRepository: ControllableSubmissionRepository(),
      draftRepository: draftsB,
    );
    await a.initialize();
    await b.initialize();
    a.setCity('A dirty');
    b.setCity('B dirty');
    final current = ValueNotifier(a);
    addTearDown(current.dispose);
    final links = FakeExternalUrlService(logger: MockLogger());
    final released = <Object>[];
    await tester.pumpWidget(
      buildApp(
        a,
        providedOwner: current,
        bindPresentation: true,
        urlLaunchService: UrlLaunchService(
          logger: MockLogger(),
          externalUrlService: links,
        ),
        acquireTransition: Object.new,
        releaseTransition: released.add,
      ),
    );
    await tapLegalLink(tester, 'Termini e condizioni');
    expect(draftsA.saveDraftCallCount, 1);
    current.value = b;
    await tester.pumpAndSettle();
    await tapLegalLink(tester, 'Informativa sulla privacy');
    expect(draftsB.saveDraftCallCount, 1);
    pendingA.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
      isTrue,
    );
    expect(released, hasLength(1));
    expect(links.launchedUrls, isEmpty);
    pendingB.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
      isFalse,
    );
    expect(released, hasLength(2));
    expect(links.launchedUrls, hasLength(1));
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  for (final action in [
    'submit',
    'Termini e condizioni',
    'Informativa sulla privacy',
  ]) {
    testOwnerUI('P8 raw checkpoint in $action reports once and stops', (
      tester,
    ) async {
      final pending = Completer<Result<void>>();
      final drafts = FakeContentSubmissionDraftRepository()
        ..pendingSaveDraft = pending;
      final repository = ControllableSubmissionRepository();
      final vm = buildViewModel(
        submissionRepository: repository,
        draftRepository: drafts,
      );
      await vm.initialize();
      final links = FakeExternalUrlService(logger: MockLogger());
      final released = <Object>[];
      await tester.pumpWidget(
        buildApp(
          vm,
          urlLaunchService: UrlLaunchService(
            logger: MockLogger(),
            externalUrlService: links,
          ),
          acquireTransition: Object.new,
          releaseTransition: released.add,
        ),
      );
      if (action == 'submit') {
        await fillValidForm(tester);
        await scrollToAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Invia'),
        );
      } else {
        vm.setCity('dirty checkpoint');
        await tapLegalLink(tester, action);
      }
      expect(drafts.saveDraftCallCount, 1);
      final reports = <FlutterErrorDetails>[];
      final previous = FlutterError.onError;
      FlutterError.onError = reports.add;
      final original = Exception('unexpected checkpoint');
      final stack = StackTrace.fromString(
        '#0 directCheckpoint (file:///direct_checkpoint.dart:12:3)',
      );
      try {
        pending.completeError(original, stack);
        await tester.pumpAndSettle();
      } finally {
        FlutterError.onError = previous;
      }
      expect(reports, hasLength(1));
      expect(reports.single.exception, same(original));
      expect(
        reports.single.stack.toString(),
        contains('direct_checkpoint.dart'),
      );
      expect(repository.submitCallCount, 0);
      expect(vm.submitSnapshot.idle, isTrue);
      expect(links.launchedUrls, isEmpty);
      expect(released, hasLength(1));
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  }

  group('ContentSubmissionScreen unavailable identity', () {
    const notice = 'Questo suggerimento non può più essere inviato';
    const discard = 'Scarta e inizia un nuovo suggerimento';
    testOwnerUI('is hidden while the bound identity is available', (
      tester,
    ) async {
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            makeSubmittableDraft(acceptedTerms: true, boundIdentity: 'guest-a'),
          ),
        ),
        guestIdentityRepository: FakeGuestIdentityRepository(
          currentIdentity: 'guest-a',
        ),
      );
      await vm.initialize();
      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);

      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNotNull,
      );
      expect(find.text(notice), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('warns, disables Invia and discards into a new draft', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final guest = FakeGuestIdentityRepository();
      final drafts = FakeContentSubmissionDraftRepository(
        loadDraftResult: Result.success(
          makeSubmittableDraft(acceptedTerms: true, boundIdentity: 'guest-a'),
        ),
      );
      final vm = buildViewModel(
        submissionRepository: repo,
        draftRepository: drafts,
        guestIdentityRepository: guest,
      );
      await vm.initialize();
      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);

      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNull,
      );
      expect(find.text(notice), findsOneWidget);
      expect(find.textContaining('potrebbe essere già'), findsOneWidget);

      final oldId = vm.state.clientSubmissionId;
      await scrollToAndTap(tester, find.text(discard));
      await tester.pumpAndSettle();

      expect(drafts.clearDraftCallCount, 1);
      expect(vm.state.clientSubmissionId, isNot(oldId));
      expect(vm.state.boundIdentity, isNull);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNotNull,
      );
      expect(find.text(notice), findsNothing);
      expect(repo.submitCallCount, 0);
      expect(guest.signInCalls, 0);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('follows identity changes while the form is open', (
      tester,
    ) async {
      final guest = FakeGuestIdentityRepository(currentIdentity: 'guest-a');
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            makeSubmittableDraft(acceptedTerms: true, boundIdentity: 'guest-a'),
          ),
        ),
        guestIdentityRepository: guest,
      );
      await vm.initialize();
      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNotNull,
      );
      expect(find.text(notice), findsNothing);

      guest.currentIdentity = null;
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNull,
      );
      expect(find.text(notice), findsOneWidget);

      guest.currentIdentity = 'guest-b';
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNull,
      );

      guest.currentIdentity = 'guest-a';
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNotNull,
      );
      expect(find.text(notice), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('a restored draft that is unavailable at start recovers', (
      tester,
    ) async {
      final guest = FakeGuestIdentityRepository(currentIdentity: 'guest-b');
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            makeSubmittableDraft(acceptedTerms: true, boundIdentity: 'guest-a'),
          ),
        ),
        guestIdentityRepository: guest,
      );
      await vm.initialize();
      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNull,
      );
      expect(find.text(notice), findsOneWidget);

      guest.currentIdentity = 'guest-a';
      await tester.pump(Duration.zero);
      expect(
        (await scrollToSubmitButton(
          tester,
          scrollable: mainScrollable,
        )).onPressed,
        isNotNull,
      );
      expect(find.text(notice), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('keeps the draft and says so when discard fails', (
      tester,
    ) async {
      final drafts = FakeContentSubmissionDraftRepository(
        loadDraftResult: Result.success(
          makeSubmittableDraft(acceptedTerms: true, boundIdentity: 'guest-a'),
        ),
        clearDraftResult: Result.error(Exception('disk')),
      );
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: drafts,
      );
      await vm.initialize();
      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);
      final oldId = vm.state.clientSubmissionId;

      await scrollToAndTap(tester, find.text(discard));
      await tester.pumpAndSettle();

      expect(vm.state.clientSubmissionId, oldId);
      expect(find.text(notice), findsOneWidget);
      expect(vm.clearSnapshot.hasFailure, isTrue);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  group('ContentSubmissionScreen Invia button', () {
    for (final startingGuest in [false, true]) {
      testOwnerUI(
        'an Admin login completing during the form checkpoint is never '
        'adopted (starting guest: $startingGuest)',
        (tester) async {
          final auth = startControllableAdminAuth(
            initialUser: startingGuest ? makeAuthUser(isAnonymous: true) : null,
          );
          if (!startingGuest) auth.setUser(null);
          final admitted = auth.client.currentUser?.id;
          final password = Completer<AuthResponse>();
          auth.onPassword = () => password.future;
          expect(
            auth.viewModel.requestLogin((
              email: 'editor@example.com',
              password: 'secret',
            )),
            isTrue,
          );
          await tester.pump(Duration.zero);

          final repo = ControllableSubmissionRepository();
          final drafts = FakeContentSubmissionDraftRepository();
          final vm = buildViewModel(
            submissionRepository: repo,
            draftRepository: drafts,
            guestIdentityRepository: auth.guestIdentityRepository,
          );
          await vm.initialize();
          await tester.pumpWidget(buildApp(vm));
          await fillValidForm(tester);
          final checkpoint = Completer<Result<void>>();
          drafts.pendingSaveDraft = checkpoint;
          final saves = drafts.saveDraftCallCount;

          await scrollToAndTap(
            tester,
            find.widgetWithText(FilledButton, 'Invia'),
          );
          expect(drafts.saveDraftCallCount, saves + 1);
          expect(vm.isSubmitting, isFalse);

          final admin = makeAuthUser(isAdmin: true);
          auth.setUser(admin);
          password.complete(
            AuthResponse(user: admin, session: auth.client.currentSession),
          );
          await tester.pump(Duration.zero);
          expect(auth.client.currentUser?.id, isNot(admitted));

          checkpoint.complete(const Result.success(null));
          await tester.pumpAndSettle();

          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(repo.submitCallCount, 0);
          expect(auth.anonymousCalls, 0);
          expect(drafts.lastSavedState?.boundIdentity, isNull);
          expect(vm.state.boundIdentity, isNull);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    testOwnerUI('with invalid form does not navigate and does not submit', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(repo.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      expect(vm.isSubmitting, isFalse);
      expect(vm.submitSnapshot.data, isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('with valid form fires submit and navigates to progress', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      expect(
        vm.isSubmitting,
        isTrue,
        reason: 'submit admission must precede navigation',
      );
      expect(repo.submitCallCount, 1);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(find.text('Invio in corso...'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      addTearDown(() => repo.completeSubmission(const Result.success(null)));
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'with an incomplete event shows the date issue and does not navigate',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final repo = ControllableSubmissionRepository();
        final vm = buildViewModel(submissionRepository: repo);

        await vm.initialize();

        await tester.pumpWidget(buildApp(vm));
        await fillValidForm(tester);
        vm.setEventEnabled(enabled: true);
        await tester.pump(Duration.zero);

        final submitButton = find.widgetWithText(FilledButton, 'Invia');
        await tester.scrollUntilVisible(
          submitButton,
          200,
          scrollable: mainScrollable,
        );
        await tester.ensureVisible(submitButton);
        await tester.tap(submitButton);
        await tester.pump(Duration.zero);
        await tester.scrollUntilVisible(
          find.text('Seleziona una data di inizio.'),
          -200,
          scrollable: mainScrollable,
        );

        expect(find.text('Seleziona una data di inizio.'), findsOneWidget);
        expect(vm.eventTimeIssue, EventTimeIssue.missingStartDate);
        expect(repo.submitCallCount, 0);
        expect(vm.submitSnapshot.data, isNull);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('completes the upload pipeline on success', (tester) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      expect(repo.submitCallCount, 1);
      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      expect(vm.submitSnapshot.completed, isTrue);
      expect(find.text('Nuovo suggerimento'), findsOneWidget);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('renders the error path on upload failure', (tester) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      repo.completeSubmission(Result.error(Exception('boom')));
      await tester.pumpAndSettle();

      expect(vm.submitSnapshot.hasFailure, isTrue);
      expect(find.text('Riprova'), findsNothing);
      expect(find.text('Torna al modulo'), findsOneWidget);
      expect(find.text('Nuovo suggerimento'), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'unmounting during a submit checkpoint releases without continuing',
      (tester) async {
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final repository = ControllableSubmissionRepository();
        final viewModel = buildViewModel(
          submissionRepository: repository,
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        final token = Object();
        final released = <Object>[];

        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => token,
            releaseTransition: released.add,
          ),
        );
        await fillValidForm(tester);
        await scrollToAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Invia'),
        );
        expect(draftRepository.saveDraftCallCount, 1);

        await tester.pumpWidget(const SizedBox());
        checkpoint.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(released, [token]);
        expect(repository.submitCallCount, 0);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('invalid first form acquires no submit transition work', (
      tester,
    ) async {
      final draftRepository = FakeContentSubmissionDraftRepository();
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(
        submissionRepository: repository,
        draftRepository: draftRepository,
      );
      await viewModel.initialize();
      var acquisitions = 0;

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () {
            acquisitions++;
            return Object();
          },
        ),
      );
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(acquisitions, 0);
      expect(draftRepository.saveDraftCallCount, 0);
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('invalid second form acquires no submit transition work', (
      tester,
    ) async {
      final draftRepository = FakeContentSubmissionDraftRepository();
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(
        submissionRepository: repository,
        draftRepository: draftRepository,
      );
      await viewModel.initialize();
      var acquisitions = 0;

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () {
            acquisitions++;
            return Object();
          },
        ),
      );
      await fillValidForm(tester);
      final termsCheckbox = find.descendant(
        of: find.byType(CheckboxFormField),
        matching: find.byType(Checkbox),
      );
      await scrollToAndTap(tester, termsCheckbox);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(acquisitions, 0);
      expect(draftRepository.saveDraftCallCount, 0);
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('invalid event time acquires no submit transition work', (
      tester,
    ) async {
      final draftRepository = FakeContentSubmissionDraftRepository();
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(
        submissionRepository: repository,
        draftRepository: draftRepository,
      );
      await viewModel.initialize();
      var acquisitions = 0;

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () {
            acquisitions++;
            return Object();
          },
        ),
      );
      await fillValidForm(tester);
      viewModel.setEventEnabled(enabled: true);
      await tester.pump(Duration.zero);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(acquisitions, 0);
      expect(draftRepository.saveDraftCallCount, 0);
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('denied submit ownership starts no lifecycle work', (
      tester,
    ) async {
      final draftRepository = FakeContentSubmissionDraftRepository();
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(
        submissionRepository: repository,
        draftRepository: draftRepository,
      );
      await viewModel.initialize();

      await tester.pumpWidget(
        buildApp(viewModel, acquireTransition: () => null),
      );
      await fillValidForm(tester);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(draftRepository.saveDraftCallCount, 0);
      expect(repository.submitCallCount, 0);
      expect(viewModel.submitSnapshot.data, isNull);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'submit checkpoint is single-flight through the synchronous push handoff',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 3000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final repository = ControllableSubmissionRepository();
        addTearDown(
          () => repository.completeSubmission(Result.error(Exception())),
        );
        final viewModel = buildViewModel(
          submissionRepository: repository,
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        var acquisitions = 0;
        final token = Object();
        final released = <Object>[];
        bool? absorbedWhenReleased;

        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => ++acquisitions == 1 ? token : null,
            releaseTransition: (releasedToken) {
              absorbedWhenReleased = tester
                  .widget<AbsorbPointer>(formBoundaryAbsorber())
                  .absorbing;
              released.add(releasedToken);
            },
          ),
        );
        await fillValidForm(tester);
        final submit = find.widgetWithText(FilledButton, 'Invia');
        await tester.tap(submit);
        await tester.pump(Duration.zero);

        expect(acquisitions, 1);
        expect(draftRepository.saveDraftCallCount, 1);
        expect(repository.submitCallCount, 0);
        expect(
          tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
          isTrue,
        );

        final city = find.widgetWithText(TextFormField, 'Campobasso');
        await tester.tap(city, warnIfMissed: false);
        tester.testTextInput.enterText('Isernia');
        await tester.tap(submit, warnIfMissed: false);
        await tester.pump(Duration.zero);

        expect(viewModel.state.city, 'Campobasso');
        expect(acquisitions, 1);
        expect(draftRepository.saveDraftCallCount, 1);

        checkpoint.complete(const Result.success(null));
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);

        expect(repository.submitCallCount, 1);
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        expect(released, [token]);
        expect(absorbedWhenReleased, isTrue);
        expect(
          tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
          isFalse,
        );
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('submit checkpoint failure preserves editable work', (
      tester,
    ) async {
      final draftRepository = FakeContentSubmissionDraftRepository(
        saveDraftResult: Result.error(Exception('checkpoint failed')),
      );
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(
        submissionRepository: repository,
        draftRepository: draftRepository,
      );
      await viewModel.initialize();
      final token = Object();
      final released = <Object>[];

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () => token,
          releaseTransition: released.add,
        ),
      );
      await fillValidForm(tester);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      expect(draftRepository.saveDraftCallCount, 1);
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(released, [token]);
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );

      await enterLabeledField(tester, 'Città', 'Isernia');
      expect(viewModel.state.city, 'Isernia');
      expect(
        tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
        isFalse,
      );
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  group('ContentSubmissionScreen dirty iOS gesture guard', () {
    testOwnerUI('derives the status and pop disposition from dirty state', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      final cleanExtent = tester
          .renderObject<RenderSliver>(
            find.byType(SliverAppBar, skipOffstage: false),
          )
          .geometry!
          .scrollExtent;
      expect(find.text('Modifiche non salvate'), findsNothing);
      expect(
        tester
            .widget<PopScope<dynamic>>(
              find.byWidgetPredicate(
                (widget) => widget is PopScope,
                skipOffstage: false,
              ),
            )
            .canPop,
        isTrue,
      );

      vm.setCity('Campobasso');
      await tester.pump(Duration.zero);

      expect(find.text('Modifiche non salvate'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.label == 'Modifiche non salvate',
        ),
        findsOneWidget,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '●',
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<PopScope<dynamic>>(
              find.byWidgetPredicate(
                (widget) => widget is PopScope,
                skipOffstage: false,
              ),
            )
            .canPop,
        isFalse,
      );
      expect(
        tester
            .renderObject<RenderSliver>(
              find.byType(SliverAppBar, skipOffstage: false),
            )
            .geometry!
            .scrollExtent,
        cleanExtent,
      );

      await vm.checkpointDraft();
      await tester.pump(Duration.zero);

      expect(find.text('Modifiche non salvate'), findsNothing);
      expect(
        tester
            .widget<PopScope<dynamic>>(
              find.byWidgetPredicate(
                (widget) => widget is PopScope,
                skipOffstage: false,
              ),
            )
            .canPop,
        isTrue,
      );
      expect(
        tester
            .renderObject<RenderSliver>(
              find.byType(SliverAppBar, skipOffstage: false),
            )
            .geometry!
            .scrollExtent,
        cleanExtent,
      );
      debugDefaultTargetPlatformOverride = null;
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'blocks native pop while a checkpointed external boundary is pending',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final draftRepository = FakeContentSubmissionDraftRepository();
        final launchGate = Completer<Result<void>>();
        final externalUrlService = FakeExternalUrlService(logger: MockLogger())
          ..pendingLaunch = launchGate;
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');

        await tester.pumpWidget(
          buildApp(
            viewModel,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );
        await tester.scrollUntilVisible(
          find.text('Termini e condizioni'),
          200,
          scrollable: mainScrollable,
        );
        final terms = find.text('Termini e condizioni');
        await tester.ensureVisible(terms);
        await tester.tap(terms);
        await tester.pump(Duration.zero);

        expect(viewModel.hasUnsavedChanges, isFalse);
        expect(externalUrlService.launchedUrls, hasLength(1));
        expect(
          tester
              .widget<PopScope<dynamic>>(
                find.byWidgetPredicate(
                  (widget) => widget is PopScope,
                  skipOffstage: false,
                ),
              )
              .canPop,
          isFalse,
        );

        launchGate.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(
          tester
              .widget<PopScope<dynamic>>(
                find.byWidgetPredicate(
                  (widget) => widget is PopScope,
                  skipOffstage: false,
                ),
              )
              .canPop,
          isTrue,
        );
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('ContentSubmissionScreen external boundaries', () {
    const legalLinks = <String>[
      'Termini e condizioni',
      'Informativa sulla privacy',
    ];

    for (final label in legalLinks) {
      testOwnerUI(
        '$label checkpoints dirty work before launching and releases ownership',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final checkpoint = Completer<Result<void>>();
          final draftRepository = FakeContentSubmissionDraftRepository()
            ..pendingSaveDraft = checkpoint;
          final externalUrlService = FakeExternalUrlService(
            logger: MockLogger(),
          );
          final viewModel = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
            draftRepository: draftRepository,
          );
          await viewModel.initialize();
          viewModel.setCity('Campobasso');
          Object? owner;
          final released = <Object>[];

          await tester.pumpWidget(
            buildApp(
              viewModel,
              acquireTransition: () {
                if (owner != null) return null;
                return owner = Object();
              },
              releaseTransition: (token) {
                released.add(token);
                if (identical(owner, token)) owner = null;
              },
              urlLaunchService: UrlLaunchService(
                logger: MockLogger(),
                externalUrlService: externalUrlService,
              ),
            ),
          );

          await tapLegalLink(tester, label);

          expect(find.byType(CheckboxFormField), findsOneWidget);
          expect(find.text('Accetto i '), findsOneWidget);
          expect(find.text(" e dichiaro di aver letto l'"), findsOneWidget);
          expect(draftRepository.saveDraftCallCount, 1);
          expect(externalUrlService.launchedUrls, isEmpty);
          expect(owner, isNotNull);

          checkpoint.complete(const Result.success(null));
          await tester.pumpAndSettle();

          expect(externalUrlService.launchedUrls, hasLength(1));
          expect(viewModel.hasUnsavedChanges, isFalse);
          expect(released, hasLength(1));
          expect(owner, isNull);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );

      testOwnerUI(
        '$label checkpoint failure preserves work and blocks launch',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final draftRepository = FakeContentSubmissionDraftRepository(
            saveDraftResult: Result.error(Exception('checkpoint failed')),
          );
          final externalUrlService = FakeExternalUrlService(
            logger: MockLogger(),
          );
          final viewModel = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
            draftRepository: draftRepository,
          );
          await viewModel.initialize();
          viewModel.setCity('Campobasso');
          Object? owner;
          final released = <Object>[];

          await tester.pumpWidget(
            buildApp(
              viewModel,
              acquireTransition: () {
                if (owner != null) return null;
                return owner = Object();
              },
              releaseTransition: (token) {
                released.add(token);
                if (identical(owner, token)) owner = null;
              },
              urlLaunchService: UrlLaunchService(
                logger: MockLogger(),
                externalUrlService: externalUrlService,
              ),
            ),
          );

          await tapLegalLink(tester, label);
          await tester.pump(Duration.zero);

          expect(draftRepository.saveDraftCallCount, 1);
          expect(externalUrlService.launchedUrls, isEmpty);
          expect(viewModel.hasUnsavedChanges, isTrue);
          expect(released, hasLength(1));
          expect(owner, isNull);
          expect(
            find.text('Si è verificato un errore, riprova più tardi'),
            findsOneWidget,
          );
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );

      testOwnerUI(
        '$label launcher failure releases ownership and shows feedback',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final draftRepository = FakeContentSubmissionDraftRepository();
          final externalUrlService = FakeExternalUrlService(
            logger: MockLogger(),
          )..result = Result.error(Exception('launcher failed'));
          final viewModel = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
            draftRepository: draftRepository,
          );
          await viewModel.initialize();
          viewModel.setCity('Campobasso');
          Object? owner;
          final released = <Object>[];

          await tester.pumpWidget(
            buildApp(
              viewModel,
              acquireTransition: () {
                if (owner != null) return null;
                return owner = Object();
              },
              releaseTransition: (token) {
                released.add(token);
                if (identical(owner, token)) owner = null;
              },
              urlLaunchService: UrlLaunchService(
                logger: MockLogger(),
                externalUrlService: externalUrlService,
              ),
            ),
          );

          await tapLegalLink(tester, label);
          await tester.pump(Duration.zero);

          expect(draftRepository.saveDraftCallCount, 1);
          expect(externalUrlService.launchedUrls, hasLength(1));
          expect(released, hasLength(1));
          expect(owner, isNull);
          expect(
            find.text('Si è verificato un errore, riprova più tardi'),
            findsOneWidget,
          );
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    for (final label in legalLinks) {
      testOwnerUI('$label clean launch avoids an empty draft checkpoint', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final draftRepository = FakeContentSubmissionDraftRepository();
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        await tester.pumpWidget(
          buildApp(
            viewModel,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );

        await tapLegalLink(tester, label);
        await tester.pumpAndSettle();

        expect(draftRepository.saveDraftCallCount, 0);
        expect(externalUrlService.launchedUrls, hasLength(1));
      }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

      testOwnerUI('$label denied ownership starts no checkpoint or launch', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final draftRepository = FakeContentSubmissionDraftRepository();
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');
        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => null,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );

        await tapLegalLink(tester, label);

        expect(draftRepository.saveDraftCallCount, 0);
        expect(externalUrlService.launchedUrls, isEmpty);
        expect(viewModel.hasUnsavedChanges, isTrue);
      }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
    }

    testOwnerUI(
      'rapid repeated legal-link taps are single-flight while gated',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');
        var acquireCount = 0;
        final token = Object();

        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => ++acquireCount == 1 ? token : null,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );

        await tapLegalLink(tester, 'Termini e condizioni');
        await tester.tap(
          find.text('Termini e condizioni'),
          warnIfMissed: false,
        );
        await tester.pump(Duration.zero);

        expect(acquireCount, 1);
        expect(draftRepository.saveDraftCallCount, 1);
        expect(externalUrlService.launchedUrls, isEmpty);

        checkpoint.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(externalUrlService.launchedUrls, hasLength(1));
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'gated boundary absorbs form, asset, and AppBar pointer input',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final imagePicker = FakeImagePicker();
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
          imagePicker: imagePicker,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');

        GoRouter? router;
        await tester.pumpWidget(
          buildApp(
            viewModel,
            initialLocation: '/home',
            onRouterCreated: (value) => router = value,
          ),
        );
        unawaited(router!.pushNamed<void>(RouteNames.contentSubmission));
        await tester.pumpAndSettle();
        await tapLegalLink(tester, 'Termini e condizioni');

        final cityField = find.widgetWithText(TextFormField, 'Campobasso');
        await tester.scrollUntilVisible(
          cityField,
          200,
          scrollable: mainScrollable,
        );
        await tester.tap(cityField, warnIfMissed: false);
        tester.testTextInput.enterText('Isernia');
        await tester.pump(Duration.zero);
        expect(viewModel.state.city, 'Campobasso');

        final addAsset = find.byKey(
          const ValueKey('content-submission-asset-list-add-button'),
        );
        await tester.scrollUntilVisible(
          addAsset,
          200,
          scrollable: mainScrollable,
        );
        await tester.tap(addAsset, warnIfMissed: false);
        await tester.pump(Duration.zero);
        expect(imagePicker.pickMultipleMediaLimits, isEmpty);

        expect(find.byType(BackButton), findsOneWidget);
        await tester.tap(find.byType(BackButton), warnIfMissed: false);
        await tester.pump(Duration.zero);
        expect(draftRepository.saveDraftCallCount, 1);
        expect(find.byType(ContentSubmissionScreen), findsOneWidget);

        checkpoint.complete(const Result.success(null));
        await tester.pumpAndSettle();
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('rapid repeated Privacy taps are single-flight while gated', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final checkpoint = Completer<Result<void>>();
      final draftRepository = FakeContentSubmissionDraftRepository()
        ..pendingSaveDraft = checkpoint;
      final externalUrlService = FakeExternalUrlService(logger: MockLogger());
      final viewModel = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: draftRepository,
      );
      await viewModel.initialize();
      viewModel.setCity('Campobasso');
      var acquireCount = 0;
      final token = Object();

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () => ++acquireCount == 1 ? token : null,
          urlLaunchService: UrlLaunchService(
            logger: MockLogger(),
            externalUrlService: externalUrlService,
          ),
        ),
      );

      await tapLegalLink(tester, 'Informativa sulla privacy');
      await tester.tap(
        find.text('Informativa sulla privacy'),
        warnIfMissed: false,
      );
      await tester.pump(Duration.zero);

      expect(acquireCount, 1);
      expect(draftRepository.saveDraftCallCount, 1);
      expect(externalUrlService.launchedUrls, isEmpty);

      checkpoint.complete(const Result.success(null));
      await tester.pumpAndSettle();

      expect(externalUrlService.launchedUrls, hasLength(1));
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'unmounting during a checkpoint releases without a late launch',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');
        final token = Object();
        final released = <Object>[];

        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => token,
            releaseTransition: released.add,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );
        await tapLegalLink(tester, 'Termini e condizioni');

        await tester.pumpWidget(const SizedBox());
        checkpoint.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(released, [token]);
        expect(externalUrlService.launchedUrls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'unmounting during a Privacy checkpoint releases without a late launch',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final draftRepository = FakeContentSubmissionDraftRepository()
          ..pendingSaveDraft = checkpoint;
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          draftRepository: draftRepository,
        );
        await viewModel.initialize();
        viewModel.setCity('Campobasso');
        final token = Object();
        final released = <Object>[];

        await tester.pumpWidget(
          buildApp(
            viewModel,
            acquireTransition: () => token,
            releaseTransition: released.add,
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
          ),
        );
        await tapLegalLink(tester, 'Informativa sulla privacy');

        await tester.pumpWidget(const SizedBox());
        checkpoint.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(released, [token]);
        expect(externalUrlService.launchedUrls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('ContentSubmissionScreen asset picker boundary', () {
    testOwnerUI('actual add-asset action uses only the ViewModel checkpoint', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final checkpoint = Completer<Result<void>>();
      final draftRepository = FakeContentSubmissionDraftRepository()
        ..pendingSaveDraft = checkpoint;
      final imagePicker = FakeImagePicker();
      final viewModel = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        draftRepository: draftRepository,
        imagePicker: imagePicker,
      );
      await viewModel.initialize();
      viewModel.setCity('Campobasso');
      var routeTokenAcquisitions = 0;

      await tester.pumpWidget(
        buildApp(
          viewModel,
          acquireTransition: () {
            routeTokenAcquisitions++;
            return Object();
          },
        ),
      );

      final addAsset = find.byKey(
        const ValueKey('content-submission-asset-list-add-button'),
      );
      await tester.scrollUntilVisible(
        addAsset,
        200,
        scrollable: mainScrollable,
      );
      await tester.tap(addAsset);
      await tester.pump(Duration.zero);

      expect(
        draftRepository.saveDraftCallCount,
        1,
        reason: 'the existing ViewModel flow owns the pre-picker checkpoint',
      );
      expect(imagePicker.pickMultipleMediaLimits, isEmpty);
      expect(routeTokenAcquisitions, 0);

      checkpoint.complete(const Result.success(null));
      await tester.pumpAndSettle();

      expect(imagePicker.pickMultipleMediaLimits, hasLength(1));
      expect(viewModel.assets, isEmpty);
      expect(routeTokenAcquisitions, 0);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  testOwnerUI('restored incomplete event draft controls the checkbox', (
    tester,
  ) async {
    final repo = ControllableSubmissionRepository();
    final vm = buildViewModel(
      submissionRepository: repo,
      draftRepository: FakeContentSubmissionDraftRepository(
        loadDraftResult: Result.success(
          ContentSubmissionDraft(
            eventDates: EventDateDraft.unresolvedStart(
              EventCalendarDate(2026, 8, 20),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildApp(vm));
    await vm.initialize();
    await tester.pump(Duration.zero);

    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    expect(find.textContaining('Inizia il'), findsOneWidget);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  group('ContentSubmissionScreen back navigation', () {
    testOwnerUI('completed back pops once and leaves a clean form', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);

      await tester.scrollUntilVisible(
        find.widgetWithText(FilledButton, 'Invia'),
        200,
        scrollable: mainScrollable,
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);
      await tester.tap(find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

      final handled = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(handled, isTrue);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);

      // Finalization already retired the session; completed pop only navigates.
      expect(vm.state.city, isNull);
      expect(vm.state.name, isNull);
      expect(vm.hasUnsavedChanges, isFalse);
      expect(
        vm.state,
        ContentSubmissionDraft(clientSubmissionId: vm.state.clientSubmissionId),
      );
      expect(find.widgetWithText(TextFormField, 'Campobasso'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'Test Event'), findsNothing);

      // The controlled event state remains disabled after the clear.
      final eventCheckbox = find.descendant(
        of: find
            .ancestor(of: find.text('È un evento?'), matching: find.byType(Row))
            .first,
        matching: find.byType(Checkbox),
      );
      await tester.scrollUntilVisible(
        find.text('È un evento?'),
        -200,
        scrollable: mainScrollable,
      );
      expect(tester.widget<Checkbox>(eventCheckbox).value, isFalse);

      await tester.scrollUntilVisible(
        find.widgetWithText(TextFormField, 'E-mail'),
        200,
        scrollable: mainScrollable,
      );
      expect(
        find.widgetWithText(TextFormField, 'test@example.com'),
        findsNothing,
      );

      await tester.scrollUntilVisible(
        find.byType(CheckboxFormField),
        200,
        scrollable: mainScrollable,
      );
      final termsCheckbox = tester.widget<Checkbox>(
        find.descendant(
          of: find.byType(CheckboxFormField),
          matching: find.byType(Checkbox),
        ),
      );
      expect(termsCheckbox.value, isFalse);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'completed submission blocks progress exit while local clear is pending',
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
        final clearGate = Completer<Result<void>>();
        final asset = XFile.fromData(
          Uint8List.fromList([1, 2, 3]),
          name: 'a.jpg',
        );
        final draftRepo = FakeContentSubmissionDraftRepository()
          ..pendingClearDraft = clearGate;
        final vm = buildViewModel(
          submissionRepository: repo,
          draftRepository: draftRepo,
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => [asset],
          ),
        );
        await vm.initialize();
        await requestAndPump(
          tester,
          vm.requestAddAsset,
          () => vm.isAddingAsset,
        );

        await tester.pumpWidget(buildApp(vm));
        await fillValidForm(tester);
        await scrollToAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Invia'),
        );
        await tester.pump(Duration.zero);

        repo.completeSubmission(const Result.success(null));
        while (draftRepo.clearDraftCallCount == 0) {
          await tester.pump(Duration.zero);
        }
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        final previousState = vm.state;
        final previousIdentity = vm.state.clientSubmissionId;
        final previousAsset = vm.assets.single;
        expect(vm.hasUnsavedChanges, isFalse);

        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pump(Duration.zero);

        expect(vm.isSubmitting, isTrue);
        expect(vm.clearSnapshot.idle, isTrue);
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        expect(vm.state, previousState);
        expect(vm.state.clientSubmissionId, previousIdentity);
        expect(vm.assets, [previousAsset]);
        expect(vm.hasUnsavedChanges, isFalse);

        clearGate.complete(const Result.success(null));
        await tester.pumpAndSettle();

        expect(vm.submitSnapshot.completed, isTrue);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(find.byType(ContentSubmissionScreen), findsOneWidget);
        expect(vm.state.city, isNull);
        expect(vm.hasUnsavedChanges, isFalse);
        expect(vm.assets, isEmpty);
        expect(find.text('Campobasso'), findsNothing);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('error back pops once and preserves the form data', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      repo.completeSubmission(Result.error(Exception('boom')));
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

      final handled = await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(handled, isTrue);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);

      // No clear ran, so the editable draft retains the submitted values.
      expect(vm.state.city, 'Campobasso');
      expect(vm.state.name, 'Test Event');
      expect(vm.state.userEmail, 'test@example.com');
      expect(vm.state.userName, 'Test User');

      // The preserved form still shows the entered text on screen.
      await tester.scrollUntilVisible(
        find.widgetWithText(TextFormField, 'Città'),
        -200,
        scrollable: mainScrollable,
      );
      expect(find.widgetWithText(TextFormField, 'Campobasso'), findsOneWidget);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  group('ContentSubmissionScreen persisted draft binding', () {
    testOwnerUI(
      'binds the loaded draft values to the form fields on first build',
      (tester) async {
        final draftRepo = FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            ContentSubmissionDraft(
              city: 'Isernia',
              name: 'Test',
              description: 'Descrizione di test',
              userName: 'Mario',
              userEmail: 'm@e.com',
              acceptedTerms: true,
            ),
          ),
        );
        final repo = ControllableSubmissionRepository();
        final vm = ContentSubmissionViewModel(
          logger: MockLogger(),
          contentSubmissionRepository: repo,
          draftRepository: draftRepo,
          guestIdentityRepository: FakeGuestIdentityRepository(),
          stagedAssetRepository: FakeContentSubmissionStagedAssetRepository(),
          imagePicker: FakeImagePicker(),
        );
        ownerDisposals.add(vm.dispose);
        // The screen gates its body on
        // `loadState == ContentSubmissionDraftLoadState.ready`, so the draft
        // must be loaded before pumping or the form fields are never built.
        await vm.initialize();

        await tester.pumpWidget(buildApp(vm));

        // The standard form fields retain their initial values while the
        // description field reconstructs its owned Quill document from the
        // loaded legacy draft text.
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Città'),
              )
              .initialValue,
          'Isernia',
        );
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Luogo o evento'),
              )
              .initialValue,
          'Test',
        );
        final descriptionEditor = find.descendant(
          of: find.byType(ContentSubmissionDescriptionFormField),
          matching: find.byType(QuillEditor),
        );
        expect(
          tester
              .widget<QuillEditor>(descriptionEditor)
              .controller
              .document
              .toPlainText(),
          'Descrizione di test\n',
        );
        // E-mail, Autore, and the terms checkbox live in the second
        // SliverList — scroll them into view so sliver children are built.
        await tester.scrollUntilVisible(
          find.widgetWithText(TextFormField, 'E-mail'),
          200,
          scrollable: mainScrollable,
        );
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'E-mail'),
              )
              .initialValue,
          'm@e.com',
        );
        expect(
          tester
              .widget<TextFormField>(
                find.widgetWithText(TextFormField, 'Autore'),
              )
              .initialValue,
          'Mario',
        );

        for (final label in ['E-mail', 'Autore']) {
          expect(find.widgetWithText(TextFormField, label), findsOneWidget);
        }
        expect(
          find.byType(ContentSubmissionDescriptionFormField),
          findsOneWidget,
        );

        // The terms checkbox is checked from the persisted draft.
        await tester.scrollUntilVisible(
          find.byType(CheckboxFormField),
          200,
          scrollable: mainScrollable,
        );
        final termsCheckbox = tester.widget<Checkbox>(
          find.descendant(
            of: find.byType(CheckboxFormField),
            matching: find.byType(Checkbox),
          ),
        );
        expect(termsCheckbox.value, isTrue);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'tapping the terms checkbox propagates the new value to the draft',
      (tester) async {
        final draftRepo = FakeContentSubmissionDraftRepository(
          loadDraftResult: Result.success(
            ContentSubmissionDraft(acceptedTerms: true),
          ),
        );
        final repo = ControllableSubmissionRepository();
        final vm = ContentSubmissionViewModel(
          logger: MockLogger(),
          contentSubmissionRepository: repo,
          draftRepository: draftRepo,
          guestIdentityRepository: FakeGuestIdentityRepository(),
          stagedAssetRepository: FakeContentSubmissionStagedAssetRepository(),
          imagePicker: FakeImagePicker(),
        );
        ownerDisposals.add(vm.dispose);
        await vm.initialize();

        await tester.pumpWidget(buildApp(vm));
        // Drain the loading frame before scrolling/tapping.
        await tester.pumpAndSettle();

        final termsCheckbox = find.descendant(
          of: find.byType(CheckboxFormField),
          matching: find.byType(Checkbox),
        );
        // scrollUntilVisible stops as soon as the checkbox enters the sliver's
        // cache extent (built but still outside the viewport), so we need an
        // explicit ensureVisible for tap() to actually hit the widget.
        await tester.scrollUntilVisible(
          termsCheckbox,
          200,
          scrollable: mainScrollable,
        );
        await tester.ensureVisible(termsCheckbox);
        await tester.pump(Duration.zero);
        await tester.tap(termsCheckbox);
        await tester.pump(Duration.zero);

        expect(vm.state.acceptedTerms, isFalse);
        expect(draftRepo.lastSavedState, isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('ContentSubmissionScreen event dates', () {
    testOwnerUI('unchecking the event flag clears the draft dates', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      await vm.initialize();
      vm
        ..setStartCalendarDate(EventCalendarDate(2026, 8, 20))
        ..setStartClockTime(EventClockTime(10, 0))
        ..setEndCalendarDate(EventCalendarDate(2026, 8, 20));

      await tester.pumpWidget(buildApp(vm));

      final eventCheckbox = find.descendant(
        of: find
            .ancestor(of: find.text('È un evento?'), matching: find.byType(Row))
            .first,
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(eventCheckbox).value, isTrue);

      await tester.ensureVisible(eventCheckbox);
      await tester.pump(Duration.zero);
      await tester.tap(eventCheckbox);
      await tester.pump(Duration.zero);

      expect(vm.state.eventDates.startInstantUtc, isNull);
      expect(vm.state.eventDates.endInstantUtc, isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });
}
