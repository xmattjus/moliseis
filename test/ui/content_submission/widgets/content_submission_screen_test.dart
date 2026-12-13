import 'dart:async' show Completer, unawaited;
import 'dart:core' as core;
import 'dart:core';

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
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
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

import '../../../support/command_test_support.dart';
import '../../../support/content_submission_command_harness.dart';
import '../../../support/content_submission_form_support.dart';
import '../../../support/fake_external_url_service.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/fixtures.dart';
import '../../../support/mock_logger.dart';

void main() {
  final ownerDisposals = <void Function()>[];
  setUp(ownerDisposals.clear);
  ContentSubmissionViewModel buildViewModel({
    required ControllableSubmissionRepository submissionRepository,
    ContentSubmissionFormData? restoredFields,
    FakeImagePicker? imagePicker,
    GuestIdentityRepository? guestIdentityRepository,
  }) {
    final owner = ContentSubmissionViewModel(
      logger: MockLogger(),
      contentSubmissionRepository: submissionRepository,
      restoredFields: restoredFields,
      guestIdentityRepository:
          guestIdentityRepository ?? FakeGuestIdentityRepository(),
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

  for (final sameIdentity in [false, true]) {
    testOwnerUI('B1 form owner replacement resets keys same ID $sameIdentity', (
      tester,
    ) async {
      final a =
          buildViewModel(
              submissionRepository: ControllableSubmissionRepository(),
            )
            ..setCity('A city')
            ..setName('A name');
      final b = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        restoredFields: ContentSubmissionFormData(
          clientSubmissionId: sameIdentity ? a.state.clientSubmissionId : null,
          city: 'B city',
          name: 'B name',
        ),
      );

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
      final repository = ControllableSubmissionRepository();
      final a = buildViewModel(submissionRepository: repository);
      final b = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );

      a.setCity('A dirty');
      final current = ValueNotifier(a);
      addTearDown(current.dispose);
      final links = FakeExternalUrlService(logger: MockLogger())
        ..pendingLaunch = pending;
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
      pending.complete(Result.error(Exception('old launch failed')));
      await tester.pumpAndSettle();
      expect(links.launchedUrls, hasLength(1));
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
    final a = buildViewModel(
      submissionRepository: ControllableSubmissionRepository(),
    );
    final b = buildViewModel(
      submissionRepository: ControllableSubmissionRepository(),
    );

    a.setCity('A dirty');
    b.setCity('B dirty');
    final current = ValueNotifier(a);
    addTearDown(current.dispose);
    final links = FakeExternalUrlService(logger: MockLogger())
      ..pendingLaunch = pendingA;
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
    current.value = b;
    await tester.pumpAndSettle();
    links.pendingLaunch = pendingB;
    await tapLegalLink(tester, 'Informativa sulla privacy');
    pendingA.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
      isTrue,
    );
    expect(released, hasLength(1));
    expect(links.launchedUrls, hasLength(2));
    pendingB.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AbsorbPointer>(formBoundaryAbsorber()).absorbing,
      isFalse,
    );
    expect(released, hasLength(2));
    expect(links.launchedUrls, hasLength(2));
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('raw submit reservation failure releases without a send', (
    tester,
  ) async {
    final repo = ControllableSubmissionRepository();
    final vm = buildViewModel(submissionRepository: repo);
    final error = StateError('transition reservation failed');
    final stack = StackTrace.fromString(
      '#0 submitTransition (file:///submit_transition.dart:2:1)',
    );
    var count = 0;
    final released = <Object>[];
    await tester.pumpWidget(
      buildApp(
        vm,
        acquireTransition: () {
          count++;
          if (count == 1) core.Error.throwWithStackTrace(error, stack);
          return Object();
        },
        releaseTransition: released.add,
      ),
    );
    await fillValidForm(tester);
    final submit = await scrollToSubmitButton(
      tester,
      scrollable: mainScrollable,
    );
    final errors = <FlutterErrorDetails>[];
    final previous = FlutterError.onError;
    FlutterError.onError = errors.add;
    try {
      submit.onPressed!();
      await tester.pumpAndSettle();
    } finally {
      FlutterError.onError = previous;
    }
    expect(errors.single.exception, same(error));
    expect(errors.single.stack.toString(), contains('submit_transition.dart'));
    expect(repo.submitCallCount, 0);
    expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    expect(vm.submitSnapshot.idle, isTrue);
    submit.onPressed!();
    await pumpCommandTurns(tester);
    expect(repo.submitCallCount, 1);
    expect(released, hasLength(1));
    repo.completeSubmission(Result.error(Exception('rejected')));
    await tester.pumpAndSettle();
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  group('ContentSubmissionScreen unavailable identity', () {
    const notice = 'La sessione originale non è disponibile';
    const discard = 'Scarta e inizia un nuovo suggerimento';
    testOwnerUI('is hidden while the bound identity is available', (
      tester,
    ) async {
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        restoredFields: makeSubmittableFormData(
          acceptedTerms: true,
          boundIdentity: 'guest-a',
        ),
        guestIdentityRepository: FakeGuestIdentityRepository(
          currentIdentity: 'guest-a',
        ),
      );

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
      final drafts = makeSubmittableFormData(
        acceptedTerms: true,
        boundIdentity: 'guest-a',
      );
      final vm = buildViewModel(
        submissionRepository: repo,
        restoredFields: drafts,
        guestIdentityRepository: guest,
      );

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
        restoredFields: makeSubmittableFormData(
          acceptedTerms: true,
          boundIdentity: 'guest-a',
        ),
        guestIdentityRepository: guest,
      );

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
        restoredFields: makeSubmittableFormData(
          acceptedTerms: true,
          boundIdentity: 'guest-a',
        ),
        guestIdentityRepository: guest,
      );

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
  });

  group('ContentSubmissionScreen Invia button', () {
    for (final startingGuest in [false, true]) {
      testOwnerUI(
        'a changed account before handoff is never adopted ($startingGuest)',
        (tester) async {
          final guest = FakeGuestIdentityRepository(
            currentIdentity: startingGuest ? 'original' : null,
          );
          final repo = ControllableSubmissionRepository();
          final vm = buildViewModel(
            submissionRepository: repo,
            guestIdentityRepository: guest,
          );
          await tester.pumpWidget(buildApp(vm));
          await fillValidForm(tester);
          final submit = await scrollToSubmitButton(
            tester,
            scrollable: mainScrollable,
          );
          submit.onPressed!();
          guest.currentIdentity = 'successor';
          await tester.pumpAndSettle();
          expect(vm.state.boundIdentity, isNull);
          expect(guest.signInCalls, 0);
          expect(repo.submitCallCount, 0);
          expect(vm.submitSnapshot.hasFailure, isTrue);
          expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    testOwnerUI('with invalid form does not navigate and does not submit', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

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

    testOwnerUI('a replacement consumer before handoff starts no work', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final a = buildViewModel(submissionRepository: repo);
      final b = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );
      final current = ValueNotifier(a);
      addTearDown(current.dispose);
      final released = <Object>[];
      await tester.pumpWidget(
        buildApp(
          a,
          providedOwner: current,
          bindPresentation: true,
          acquireTransition: Object.new,
          releaseTransition: released.add,
        ),
      );
      await fillValidForm(tester);
      final submit = await scrollToSubmitButton(
        tester,
        scrollable: mainScrollable,
      );
      final stateB = b.state;
      submit.onPressed!();
      current.value = b;
      await tester.pumpAndSettle();
      expect(repo.submitCallCount, 0);
      expect(a.isSubmitting, isFalse);
      expect(b.submitSnapshot.idle, isTrue);
      expect(b.state, same(stateB));
      expect(released, hasLength(1));
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('invalid first form acquires no submit transition work', (
      tester,
    ) async {
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(submissionRepository: repository);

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
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('invalid second form acquires no submit transition work', (
      tester,
    ) async {
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(submissionRepository: repository);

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
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('invalid event time acquires no submit transition work', (
      tester,
    ) async {
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(submissionRepository: repository);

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
      expect(repository.submitCallCount, 0);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('denied submit ownership starts no lifecycle work', (
      tester,
    ) async {
      final repository = ControllableSubmissionRepository();
      final viewModel = buildViewModel(submissionRepository: repository);

      await tester.pumpWidget(
        buildApp(viewModel, acquireTransition: () => null),
      );
      await fillValidForm(tester);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));

      expect(repository.submitCallCount, 0);
      expect(viewModel.submitSnapshot.data, isNull);
      expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('submit is single-flight through its handoff', (tester) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);
      final released = <Object>[];
      final acquired = <Object>[];
      await tester.pumpWidget(
        buildApp(
          vm,
          acquireTransition: () {
            final token = Object();
            acquired.add(token);
            return token;
          },
          releaseTransition: released.add,
        ),
      );
      await fillValidForm(tester);
      final button = await scrollToSubmitButton(
        tester,
        scrollable: mainScrollable,
      );
      button.onPressed!();
      button.onPressed!();
      expect(vm.isSubmitting, isTrue);
      expect(repo.submitCallCount, 0);
      await pumpCommandTurns(tester);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(repo.submitCallCount, 1);
      expect(acquired, hasLength(1));
      expect(released, acquired);
      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();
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

      vm.setCity(null);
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

    testOwnerUI('blocks native pop while an external boundary is pending', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final launchGate = Completer<Result<void>>();
      final externalUrlService = FakeExternalUrlService(logger: MockLogger())
        ..pendingLaunch = launchGate;
      final viewModel = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      );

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
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  group('ContentSubmissionScreen external boundaries', () {
    const legalLinks = <String>[
      'Termini e condizioni',
      'Informativa sulla privacy',
    ];

    for (final label in legalLinks) {
      testOwnerUI(
        '$label preserves dirty work while launching and releases ownership',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final checkpoint = Completer<Result<void>>();
          final externalUrlService = FakeExternalUrlService(
            logger: MockLogger(),
          )..pendingLaunch = checkpoint;
          final viewModel = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
          )..setCity('Campobasso');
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
          expect(externalUrlService.launchedUrls, hasLength(1));
          expect(owner, isNotNull);

          checkpoint.complete(const Result.success(null));
          await tester.pumpAndSettle();

          expect(externalUrlService.launchedUrls, hasLength(1));
          expect(viewModel.hasUnsavedChanges, isTrue);
          expect(released, hasLength(1));
          expect(owner, isNull);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );

      testOwnerUI(
        '$label launcher failure releases ownership and shows feedback',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          final externalUrlService = FakeExternalUrlService(
            logger: MockLogger(),
          )..result = Result.error(Exception('launcher failed'));
          final viewModel = buildViewModel(
            submissionRepository: ControllableSubmissionRepository(),
          )..setCity('Campobasso');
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
      testOwnerUI('$label clean launch leaves an empty form clean', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
        );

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

        expect(externalUrlService.launchedUrls, hasLength(1));
      }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

      testOwnerUI('$label denied ownership starts no launch', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final externalUrlService = FakeExternalUrlService(logger: MockLogger());
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
        )..setCity('Campobasso');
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
        final externalUrlService = FakeExternalUrlService(logger: MockLogger())
          ..pendingLaunch = checkpoint;
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
        )..setCity('Campobasso');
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
        expect(externalUrlService.launchedUrls, hasLength(1));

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
        final externalUrlService = FakeExternalUrlService(logger: MockLogger())
          ..pendingLaunch = checkpoint;
        final imagePicker = FakeImagePicker();
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
          imagePicker: imagePicker,
        )..setCity('Campobasso');

        GoRouter? router;
        await tester.pumpWidget(
          buildApp(
            viewModel,
            initialLocation: '/home',
            urlLaunchService: UrlLaunchService(
              logger: MockLogger(),
              externalUrlService: externalUrlService,
            ),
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
      final externalUrlService = FakeExternalUrlService(logger: MockLogger())
        ..pendingLaunch = checkpoint;
      final viewModel = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      )..setCity('Campobasso');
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
      expect(externalUrlService.launchedUrls, hasLength(1));

      checkpoint.complete(const Result.success(null));
      await tester.pumpAndSettle();

      expect(externalUrlService.launchedUrls, hasLength(1));
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('unmounting during a launch releases without a late launch', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final checkpoint = Completer<Result<void>>();
      final externalUrlService = FakeExternalUrlService(logger: MockLogger())
        ..pendingLaunch = checkpoint;
      final viewModel = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
      )..setCity('Campobasso');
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
      expect(externalUrlService.launchedUrls, hasLength(1));
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'unmounting during a Privacy launch releases without a late launch',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final checkpoint = Completer<Result<void>>();
        final externalUrlService = FakeExternalUrlService(logger: MockLogger())
          ..pendingLaunch = checkpoint;
        final viewModel = buildViewModel(
          submissionRepository: ControllableSubmissionRepository(),
        )..setCity('Campobasso');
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
        expect(externalUrlService.launchedUrls, hasLength(1));
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('ContentSubmissionScreen asset picker boundary', () {
    testOwnerUI('the add-photo button opens the live picker for its form', (
      tester,
    ) async {
      final file = XFile.fromData(
        Uint8List.fromList([1, 2, 3]),
        name: 'live.jpg',
      );
      final picker = FakeImagePicker(onPickMultipleMedia: () async => [file]);
      final vm = buildViewModel(
        submissionRepository: ControllableSubmissionRepository(),
        imagePicker: picker,
      );
      await tester.pumpWidget(buildApp(vm));
      await scrollToAndTap(
        tester,
        find.byKey(const ValueKey('content-submission-asset-list-add-button')),
      );
      await pumpCommandTurns(tester);
      expect(picker.pickMultipleMediaLimits, [5]);
      expect(vm.assets.single.file, same(file));
      expect(vm.hasUnsavedChanges, isTrue);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  testOwnerUI('restored incomplete event draft controls the checkbox', (
    tester,
  ) async {
    final repo = ControllableSubmissionRepository();
    final vm = buildViewModel(
      submissionRepository: repo,
      restoredFields: ContentSubmissionFormData(
        eventDates: EventDateDraft.unresolvedStart(
          EventCalendarDate(2026, 8, 20),
        ),
      ),
    );

    await tester.pumpWidget(buildApp(vm));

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

      await pumpCommandTurns(tester);
      expect(repo.submitCallCount, 1);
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
        ContentSubmissionFormData(
          clientSubmissionId: vm.state.clientSubmissionId,
        ),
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

    testOwnerUI('Progress blocks exit until acknowledgement', (tester) async {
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
      final asset = XFile.fromData(
        Uint8List.fromList([1, 2, 3]),
        name: 'a.jpg',
      );
      final vm = buildViewModel(
        submissionRepository: repo,
        imagePicker: FakeImagePicker(onPickMultipleMedia: () async => [asset]),
      );

      await requestAndPump(tester, vm.requestAddAsset, () => vm.isAddingAsset);

      await tester.pumpWidget(buildApp(vm));
      await fillValidForm(tester);
      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(Duration.zero);

      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      final previousState = vm.state;
      final previousIdentity = vm.state.clientSubmissionId;
      final previousAsset = vm.assets.single;
      expect(vm.hasUnsavedChanges, isTrue);

      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pump(Duration.zero);

      expect(vm.isSubmitting, isTrue);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(vm.state, previousState);
      expect(vm.state.clientSubmissionId, previousIdentity);
      expect(vm.assets, [previousAsset]);
      expect(vm.hasUnsavedChanges, isTrue);

      repo.completeSubmission(const Result.success(null));
      await tester.pumpAndSettle();

      expect(vm.submitSnapshot.completed, isTrue);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      expect(vm.state.city, isNull);
      expect(vm.hasUnsavedChanges, isFalse);
      expect(vm.assets, isEmpty);
      expect(find.text('Campobasso'), findsNothing);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('error back pops once and preserves the form data', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo);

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

  group('ContentSubmissionScreen qualified form presentation', () {
    testOwnerUI('binds qualified values to the form fields on first build', (
      tester,
    ) async {
      final draftRepo = ContentSubmissionFormData(
        city: 'Isernia',
        name: 'Test',
        description: 'Descrizione di test',
        userName: 'Mario',
        userEmail: 'm@e.com',
        acceptedTerms: true,
      );
      final repo = ControllableSubmissionRepository();
      final vm = ContentSubmissionViewModel(
        logger: MockLogger(),
        contentSubmissionRepository: repo,
        restoredFields: draftRepo,
        guestIdentityRepository: FakeGuestIdentityRepository(),
        imagePicker: FakeImagePicker(),
      );
      ownerDisposals.add(vm.dispose);

      await tester.pumpWidget(buildApp(vm));

      // The standard form fields retain their initial values while the
      // description field reconstructs its owned Quill document from the
      // incoming description text.
      expect(
        tester
            .widget<TextFormField>(find.widgetWithText(TextFormField, 'Città'))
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
            .widget<TextFormField>(find.widgetWithText(TextFormField, 'E-mail'))
            .initialValue,
        'm@e.com',
      );
      expect(
        tester
            .widget<TextFormField>(find.widgetWithText(TextFormField, 'Autore'))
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

      // The terms checkbox is checked from the supplied form state.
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
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'tapping the terms checkbox propagates the new value to the draft',
      (tester) async {
        final draftRepo = ContentSubmissionFormData(acceptedTerms: true);
        final repo = ControllableSubmissionRepository();
        final vm = ContentSubmissionViewModel(
          logger: MockLogger(),
          contentSubmissionRepository: repo,
          restoredFields: draftRepo,
          guestIdentityRepository: FakeGuestIdentityRepository(),
          imagePicker: FakeImagePicker(),
        );
        ownerDisposals.add(vm.dispose);

        await tester.pumpWidget(buildApp(vm));
        // Settle the form before scrolling and tapping.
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
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('ContentSubmissionScreen event dates', () {
    testOwnerUI('unchecking the event flag clears the draft dates', (
      tester,
    ) async {
      final repo = ControllableSubmissionRepository();
      final vm = buildViewModel(submissionRepository: repo)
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
