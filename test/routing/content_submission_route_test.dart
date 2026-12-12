import 'dart:async';

import 'package:flutter/foundation.dart';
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
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/event_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/domain/repositories/place_repository.dart';
import 'package:moliseis/domain/repositories/search_repository.dart';
import 'package:moliseis/domain/use-cases/sync_use_case.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/routing/router.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/checkbox_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../support/command_test_support.dart';
import '../support/content_submission_command_harness.dart';
import '../support/fake_external_url_service.dart';
import '../support/fake_image_picker.dart';
import '../support/fake_repositories.dart';
import '../support/mock_logger.dart';
import '../support/predictive_back.dart';

void main() {
  final ownerDisposals = <void Function()>[];
  setUp(ownerDisposals.clear);
  _ContentSubmissionRouteHarness createHarness({
    FakeImagePicker? imagePicker,
    ControllableSubmissionRepository? submissionRepository,
    FakeExternalUrlService? externalUrlService,
  }) {
    final harness = _ContentSubmissionRouteHarness(
      imagePicker: imagePicker ?? FakeImagePicker(),
      submissionRepository:
          submissionRepository ?? ControllableSubmissionRepository(),
      externalUrlService:
          externalUrlService ?? FakeExternalUrlService(logger: MockLogger()),
    );
    ownerDisposals.add(harness.dispose);
    return harness;
  }

  final mainScrollable = find
      .descendant(
        of: find.byKey(const ValueKey('content_submission_scroll')),
        matching: find.byType(Scrollable),
      )
      .first;

  bool contentSubmissionCanPop(WidgetTester tester) => tester
      .widget<PopScope<dynamic>>(
        find.ancestor(
          of: find.byKey(const ValueKey('content_submission_scroll')),
          matching: find.byWidgetPredicate(
            (widget) => widget is PopScope<dynamic>,
          ),
        ),
      )
      .canPop;

  Future<void> scrollToAndTap(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 200, scrollable: mainScrollable);
    await tester.ensureVisible(finder);
    await tester.pump(Duration.zero);
    await tester.tap(finder);
    await tester.pump(Duration.zero);
  }

  Future<void> enterLabeledField(
    WidgetTester tester,
    String label,
    String value,
  ) async {
    final field = find.widgetWithText(TextFormField, label);
    await tester.scrollUntilVisible(field, 200, scrollable: mainScrollable);
    await tester.ensureVisible(field);
    await tester.pump(Duration.zero);
    await tester.enterText(field, value);
    await tester.pump(Duration.zero);
  }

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

  testOwnerUI('discard retires the route owner and a new push starts empty', (
    tester,
  ) async {
    final harness = createHarness();
    await harness.pumpForm(tester, withGallerySentinel: true);
    ContentSubmissionViewModel visibleOwner() => tester
        .widget<ContentSubmissionScreen>(find.byType(ContentSubmissionScreen))
        .viewModel;
    final first = visibleOwner();
    final identity = first.state.clientSubmissionId;
    first.setCity('Campobasso');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Salva ed esci'), findsNothing);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(visibleOwner(), same(first));
    expect(visibleOwner().state.clientSubmissionId, identity);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Esci senza salvare'));
    await tester.pumpAndSettle();
    unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
    await tester.pumpAndSettle();
    expect(visibleOwner(), isNot(same(first)));
    expect(visibleOwner().state.clientSubmissionId, isNot(identity));
    expect(visibleOwner().state.city, isNull);
    expect(visibleOwner().hasUnsavedChanges, isFalse);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('Back resolves the exact owner when two form pages are stacked', (
    tester,
  ) async {
    final harness = createHarness();
    await harness.pumpForm(tester, withGallerySentinel: true);
    ContentSubmissionViewModel visibleOwner() => tester
        .widget<ContentSubmissionScreen>(find.byType(ContentSubmissionScreen))
        .viewModel;
    final lower = visibleOwner()..setCity('Campobasso');
    final lowerIdentity = lower.state.clientSubmissionId;
    unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
    await tester.pumpAndSettle();
    final upper = visibleOwner();
    expect(upper, isNot(same(lower)));
    expect(upper.state.clientSubmissionId, isNot(lowerIdentity));
    expect(upper.hasUnsavedChanges, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Esci senza salvare'), findsNothing);
    expect(visibleOwner(), same(lower));
    expect(lower.state.clientSubmissionId, lowerIdentity);
    expect(lower.state.city, 'Campobasso');
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('the first dirty exit owns the decision', (tester) async {
    final harness = createHarness();
    await harness.pumpForm(tester, withGallerySentinel: true);
    final form = harness.viewModel..setCity('Original');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    harness.router.go(RoutePaths.logging);
    await tester.pumpAndSettle();
    expect(find.text('Esci senza salvare'), findsOneWidget);
    await tester.tap(find.text('Annulla'));
    await tester.pumpAndSettle();
    expect(harness.viewModel, same(form));
    expect(form.state.city, 'Original');
    expect(find.byType(ContentSubmissionScreen), findsOneWidget);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('clean reopen gets a new owner and key', (tester) async {
    final harness = createHarness();
    await harness.pumpForm(tester, withGallerySentinel: true);
    final old = harness.viewModel;
    final id = old.state.clientSubmissionId;
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('Esci senza salvare'), findsNothing);
    expect(find.byType(ContentSubmissionScreen), findsNothing);
    unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
    await tester.pumpAndSettle();
    expect(harness.viewModel, isNot(same(old)));
    expect(harness.viewModel.state.clientSubmissionId, isNot(id));
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('discard revokes the outstanding picker before reopen', (
    tester,
  ) async {
    final pending = Completer<List<XFile>>();
    final picker = FakeImagePicker(onPickMultipleMedia: () => pending.future);
    final harness = createHarness(imagePicker: picker);
    await harness.pumpForm(tester, withGallerySentinel: true);
    final old = harness.viewModel..setCity('Termoli');
    expect(old.requestAddAsset(), isTrue);
    await pumpCommandTurns(tester);
    expect(picker.pickMultipleMediaLimits, [5]);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Esci senza salvare'));
    await tester.pumpAndSettle();
    unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
    await tester.pumpAndSettle();
    final fresh = harness.viewModel;
    expect(fresh, isNot(same(old)));
    pending.complete([
      XFile.fromData(Uint8List.fromList([1, 2, 3])),
    ]);
    await pumpCommandTurns(tester);
    expect(old.assets, isEmpty);
    expect(fresh.assets, isEmpty);
    expect(fresh.state.city, isNull);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  testOwnerUI('the app router restores idle Progress above a fresh form', (
    tester,
  ) async {
    final harness = createHarness();
    final repository = harness.submissionRepository;
    await harness.pumpForm(tester, withGallerySentinel: true);
    await fillValidForm(tester);
    final old = harness.viewModel;
    final id = old.state.clientSubmissionId;
    await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
    await pumpCommandTurns(tester);
    expect(repository.submitCallCount, 1);
    expect(
      tester
          .widget<ContentSubmissionProgressScreen>(
            find.byType(ContentSubmissionProgressScreen),
          )
          .viewModel,
      same(old),
    );
    await tester.restartAndRestore();
    await tester.pumpAndSettle();

    final fresh = tester
        .widget<ContentSubmissionProgressScreen>(
          find.byType(ContentSubmissionProgressScreen),
        )
        .viewModel;
    expect(fresh, isNot(same(old)));
    expect(fresh.state.clientSubmissionId, isNot(id));
    expect(fresh.submitSnapshot.idle, isTrue);
    expect(fresh.state.city, isNull);
    expect(find.textContaining('un duplicato'), findsOneWidget);
    expect(find.text('Riprova'), findsNothing);
    expect(find.text('Torna alla home'), findsNothing);
    repository.completeSubmission(const Result.success(null));
    await pumpCommandTurns(tester);
    expect(fresh.submitSnapshot.idle, isTrue);
    await tester.tap(find.text('Torna al modulo'));
    await tester.pumpAndSettle();
    expect(harness.viewModel, same(fresh));
    expect(repository.submitCallCount, 1);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(ContentSubmissionScreen), findsNothing);
  }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

  group('Content Submission session presentation', () {
    for (final action in ['Torna alla home', 'Back', 'Nuovo suggerimento']) {
      testOwnerUI(
        action == 'Torna alla home'
            ? 'successful Home performs no additional lifecycle work'
            : 'submitted contacts stay retired through $action',
        (tester) async {
          final harness = createHarness();
          await harness.pumpForm(tester, withGallerySentinel: true);
          await fillValidForm(tester);
          final recovered = harness.viewModel.state;
          final oldForms = tester
              .stateList<FormState>(find.byType(Form))
              .toList();
          for (final label in ['E-mail', 'Autore']) {
            final field = find.widgetWithText(TextFormField, label);
            await tester.scrollUntilVisible(
              field,
              200,
              scrollable: mainScrollable,
            );
            expect(
              tester
                  .widget<TextField>(
                    find.descendant(
                      of: field,
                      matching: find.byType(TextField),
                    ),
                  )
                  .controller!
                  .text,
              label == 'E-mail' ? recovered.userEmail : recovered.userName,
            );
          }
          for (final form in tester.stateList<FormState>(find.byType(Form))) {
            if (!oldForms.contains(form)) oldForms.add(form);
          }
          expect(oldForms, hasLength(2));
          final nextIdentities = <String>{};
          harness.viewModel.addListener(() {
            final id = harness.viewModel.state.clientSubmissionId;
            if (id != recovered.clientSubmissionId) nextIdentities.add(id);
          });
          await scrollToAndTap(
            tester,
            find.widgetWithText(FilledButton, 'Invia'),
          );
          await tester.pump(const Duration(milliseconds: 400));
          expect(harness.submissionRepository.submitCallCount, 1);
          harness.submissionRepository.completeSubmission(
            const Result.success(null),
          );
          await tester.pumpAndSettle();
          expect(harness.viewModel.submitSnapshot.completed, isTrue);
          expect(tester.takeException(), isNull);
          final freshId = harness.viewModel.state.clientSubmissionId;
          expect(nextIdentities, {freshId});
          expect(freshId, isNot(recovered.clientSubmissionId));
          if (action != 'Torna alla home') {
            expect(
              harness.viewModel.state,
              ContentSubmissionDraft(clientSubmissionId: freshId),
            );
            expect(harness.viewModel.hasUnsavedChanges, isFalse);
          }
          await tester.tap(
            action == 'Back' ? find.byType(BackButton) : find.text(action),
          );
          await tester.pumpAndSettle();

          expect(find.text('Uscire senza salvare?'), findsNothing);
          if (action == 'Torna alla home') {
            expect(
              harness.router.routeInformationProvider.value.uri.path,
              RoutePaths.home,
            );
            expect(find.byType(ExploreScreen), findsOneWidget);
          } else {
            expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
            expect(find.byType(ContentSubmissionScreen), findsOneWidget);
            for (final label in [
              'E-mail',
              'Autore',
              'Città',
              'Luogo o evento',
            ]) {
              final field = find.widgetWithText(TextFormField, label);
              await tester.scrollUntilVisible(
                field,
                label == 'Città' || label == 'Luogo o evento' ? -200 : 200,
                scrollable: mainScrollable,
              );
              expect(
                tester
                    .widget<TextField>(
                      find.descendant(
                        of: field,
                        matching: find.byType(TextField),
                      ),
                    )
                    .controller!
                    .text,
                isEmpty,
              );
            }
            final editor = find.byType(QuillEditor);
            await tester.scrollUntilVisible(
              editor,
              200,
              scrollable: mainScrollable,
            );
            expect(
              tester
                  .widget<QuillEditor>(editor)
                  .controller
                  .document
                  .toPlainText()
                  .trim(),
              isEmpty,
            );
            final terms = find.byType(CheckboxFormField);
            await tester.scrollUntilVisible(
              terms,
              200,
              scrollable: mainScrollable,
            );
            expect(
              tester
                  .widget<Checkbox>(
                    find.descendant(of: terms, matching: find.byType(Checkbox)),
                  )
                  .value,
              isFalse,
            );
            final newForms = tester.stateList<FormState>(find.byType(Form));
            expect(newForms.every((form) => !oldForms.contains(form)), isTrue);
            expect(find.text('Modifiche non salvate'), findsNothing);
          }
          expect(
            harness.viewModel.state,
            ContentSubmissionDraft(clientSubmissionId: freshId),
          );
          expect(harness.viewModel.hasUnsavedChanges, isFalse);
          expect(harness.viewModel.assets, isEmpty);
          expect(nextIdentities, {freshId});
          expect(harness.submissionRepository.submitCallCount, 1);
          expect(tester.takeException(), isNull);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    testOwnerUI(
      'same-session text input updates draft and structural dirtiness',
      (tester) async {
        final harness = createHarness();

        await harness.pumpForm(tester);
        final identity = harness.viewModel.state.clientSubmissionId;
        final form = tester.state<FormState>(find.byType(Form).first);
        await enterLabeledField(tester, 'Città', 'Isernia');
        await tester.pumpAndSettle();
        expect(harness.viewModel.state.clientSubmissionId, identity);
        expect(harness.viewModel.state.city, 'Isernia');
        expect(harness.viewModel.hasUnsavedChanges, isTrue);
        expect(tester.state<FormState>(find.byType(Form).first), same(form));
        await tester.scrollUntilVisible(
          find.text('Suggerimento'),
          -200,
          scrollable: mainScrollable,
        );
        await tester.pumpAndSettle();
        expect(find.text('Modifiche non salvate'), findsOneWidget);
        harness.viewModel.setCity(null);
        await tester.pump(Duration.zero);
        expect(harness.viewModel.hasUnsavedChanges, isFalse);
        expect(find.text('Modifiche non salvate'), findsNothing);
        expect(tester.state<FormState>(find.byType(Form).first), same(form));
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('RED 1 retirement stays canonical beneath real progress', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);
      await fillValidForm(tester);
      final submittedIdentity = harness.viewModel.state.clientSubmissionId;
      final retiredSnapshots =
          <({ContentSubmissionDraft draft, bool dirty, StackTrace caller})>[];
      harness.viewModel.addListener(() {
        if (harness.viewModel.state.clientSubmissionId != submittedIdentity) {
          retiredSnapshots.add((
            draft: harness.viewModel.state,
            dirty: harness.viewModel.hasUnsavedChanges,
            caller: StackTrace.current,
          ));
        }
      });

      await scrollToAndTap(tester, find.widgetWithText(FilledButton, 'Invia'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(harness.submissionRepository.submitCallCount, 1);
      expect(harness.submissionRepository.submittedClientSubmissionIds, [
        submittedIdentity,
      ]);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(
        tester
            .widget<ContentSubmissionProgressScreen>(
              find.byType(ContentSubmissionProgressScreen),
            )
            .viewModel,
        same(harness.viewModel),
      );
      expect(
        find.byType(ContentSubmissionScreen, skipOffstage: false),
        findsOneWidget,
      );
      harness.submissionRepository.completeSubmission(
        const Result.success(null),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(harness.viewModel.submitSnapshot.completed, isTrue);
      expect(find.text('Nuovo suggerimento'), findsOneWidget);
      final freshIdentity = harness.viewModel.state.clientSubmissionId;
      final canonical = ContentSubmissionDraft(
        clientSubmissionId: freshIdentity,
      );
      expect(freshIdentity, isNot(submittedIdentity));
      expect(retiredSnapshots, isNotEmpty);
      expect(retiredSnapshots.first.draft, canonical);
      expect(retiredSnapshots.first.dirty, isFalse);
      expect(
        retiredSnapshots
            .map((snapshot) => snapshot.draft.clientSubmissionId)
            .toSet(),
        {freshIdentity},
      );
      final syntheticCalls = retiredSnapshots
          .where((snapshot) => snapshot.dirty)
          .map((snapshot) => snapshot.caller)
          .join('\n');
      expect(
        harness.viewModel.state,
        canonical,
        reason:
            'Retirement first emitted canonical clean state. '
            'Subsequent dirty notifications came from:\n$syntheticCalls',
      );
      expect(harness.viewModel.state.city, isNull);
      expect(harness.viewModel.state.name, isNull);
      expect(harness.viewModel.state.description, isNull);
      expect(harness.viewModel.state.descriptionDelta, isNull);
      expect(harness.viewModel.state.userEmail, isNull);
      expect(harness.viewModel.state.userName, isNull);
      expect(harness.viewModel.state.acceptedTerms, isNull);
      expect(
        harness.viewModel.state.eventDates,
        const EventDateDraft.disabled(),
      );
      expect(harness.viewModel.assets, isEmpty);
      expect(harness.viewModel.hasUnsavedChanges, isFalse);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));
  });

  group('Content Submission production route exit', () {
    testOwnerUI('clean replacement exits without a dialog or draft write', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester);

      harness.router.go(RoutePaths.gallery);
      await tester.pumpAndSettle();

      expect(
        harness.router.routeInformationProvider.value.uri.path,
        RoutePaths.gallery,
      );
      expect(find.text('Salva ed esci'), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('dirty replacement shows cancelable two-choice policy', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester);
      harness.viewModel.setCity('Campobasso');
      await tester.pump(Duration.zero);

      harness.router.go(RoutePaths.gallery);
      await tester.pump(Duration.zero);

      expect(find.text('Esci senza salvare'), findsOneWidget);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      expect(find.text('Annulla'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      expect(find.text('Suggerimento'), findsOneWidget);
      expect(harness.viewModel.hasUnsavedChanges, isTrue);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('dirty AppBar and system Back use the same cancelable policy', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);
      harness.viewModel.setCity('Campobasso');
      await tester.pump(Duration.zero);

      await tester.tap(find.byType(BackButton));
      await tester.pump(Duration.zero);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      expect(find.text('Annulla'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      final systemBack = tester.binding.handlePopRoute();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      expect(await systemBack, isTrue);
      await tester.pumpAndSettle();

      expect(find.text('Suggerimento'), findsOneWidget);
      expect(harness.viewModel.hasUnsavedChanges, isTrue);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'iOS AppBar Back revokes its one-shot allowance after each cancellation',
      (tester) async {
        final harness = createHarness();

        await harness.pumpForm(tester, withGallerySentinel: true);
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        harness.viewModel.setCity('Campobasso');
        await tester.pump(Duration.zero);

        expect(contentSubmissionCanPop(tester), isFalse);
        await tester.tap(find.byType(BackButton));
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);
        expect(find.text('Esci senza salvare'), findsOneWidget);
        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();

        expect(harness.viewModel.hasUnsavedChanges, isTrue);
        expect(find.text('Modifiche non salvate'), findsOneWidget);
        expect(contentSubmissionCanPop(tester), isFalse);

        await tester.tap(find.byType(BackButton));
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);
        expect(find.text('Esci senza salvare'), findsOneWidget);
        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();

        expect(contentSubmissionCanPop(tester), isFalse);
        expect(tester.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'overlapping removals have one owner and preserve the sentinel',
      (tester) async {
        final harness = createHarness();

        await harness.pumpForm(tester, withGallerySentinel: true);
        harness.viewModel.setCity('Campobasso');
        await tester.pump(Duration.zero);

        await tester.tap(find.byType(BackButton));
        await tester.pump(Duration.zero);
        harness.router.go(RoutePaths.logging);
        await tester.pump(Duration.zero);
        expect(find.text('Esci senza salvare'), findsOneWidget);
        await tester.tap(find.text('Esci senza salvare'));
        await tester.pump(Duration.zero);
        expect(find.text('Salva ed esci'), findsNothing);

        await tester.pumpAndSettle();

        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.gallery,
        );
        expect(find.text('Suggerimento'), findsNothing);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('overlap releases after cancel, then permits a reopened exit', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);
      harness.viewModel.setCity('Campobasso');
      await tester.pump(Duration.zero);

      await tester.tap(find.byType(BackButton));
      await tester.pump(Duration.zero);
      harness.router.go(RoutePaths.logging);
      await tester.pump(Duration.zero);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(find.text('Suggerimento'), findsOneWidget);

      await tester.tap(find.byType(BackButton));
      await tester.pump(Duration.zero);
      await tester.tap(find.text('Esci senza salvare'));
      await tester.pumpAndSettle();
      expect(
        harness.router.routeInformationProvider.value.uri.path,
        RoutePaths.gallery,
      );

      unawaited(harness.router.push(RoutePaths.contentSubmission));
      await tester.pumpAndSettle();
      harness.viewModel.setCity('Isernia');
      await tester.pump(Duration.zero);
      await tester.tap(find.byType(BackButton));
      await tester.pump(Duration.zero);
      await tester.tap(find.text('Esci senza salvare'));
      await tester.pumpAndSettle();
      expect(
        harness.router.routeInformationProvider.value.uri.path,
        RoutePaths.gallery,
      );
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('a sole photo makes the form dirty until removed', (
      tester,
    ) async {
      final harness = createHarness(
        imagePicker: FakeImagePicker(
          onPickMultipleMedia: () async => [
            XFile.fromData(Uint8List.fromList([1, 2, 3]), name: 'asset.jpg'),
          ],
        ),
      );

      await harness.pumpForm(tester, withGallerySentinel: true);

      await requestAndPump(
        tester,
        harness.viewModel.requestAddAsset,
        () => harness.viewModel.isAddingAsset,
      );
      await tester.pump(Duration.zero);
      expect(harness.viewModel.hasUnsavedChanges, isTrue);
      expect(find.text('Modifiche non salvate'), findsOneWidget);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        find.text('Perderai le modifiche e le foto selezionate.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      await requestAndPump(
        tester,
        () => harness.viewModel.requestRemoveAssetAt(0),
        () => harness.viewModel.isRemovingAsset,
      );
      await tester.pump(Duration.zero);
      expect(harness.viewModel.assets, isEmpty);
      expect(harness.viewModel.hasUnsavedChanges, isFalse);
      expect(find.text('Modifiche non salvate'), findsNothing);

      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        harness.router.routeInformationProvider.value.uri.path,
        RoutePaths.gallery,
      );
      expect(find.text('Salva ed esci'), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('clean Android predictive Back removes the form directly', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);

      await startPredictiveBack(tester);
      await commitPredictiveBack(tester);

      expect(
        harness.router.routeInformationProvider.value.uri.path,
        RoutePaths.gallery,
      );
      expect(find.text('Salva ed esci'), findsNothing);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('dirty Android predictive Back shares cancellation policy', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);
      harness.viewModel.setCity('Campobasso');
      await tester.pump(Duration.zero);

      await startPredictiveBack(tester);
      await cancelPredictiveBack(tester);
      expect(find.text('Suggerimento'), findsOneWidget);

      await startPredictiveBack(tester);
      await commitPredictiveBack(tester);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      expect(find.text('Suggerimento'), findsOneWidget);
      expect(harness.viewModel.hasUnsavedChanges, isTrue);
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('the outgoing dialog cannot remove a newer form', (
      tester,
    ) async {
      final harness = createHarness();
      await harness.pumpForm(tester);
      final a = harness.viewModel..setName('Form A');
      await tester.pump();
      harness.router.go(RoutePaths.gallery);
      await tester.pumpAndSettle();
      final dialogContext = tester.element(find.byType(UnsavedChangesDialog));
      final dialog = ModalRoute.of<UnsavedChangesDecision>(dialogContext)!;
      final navigator = Navigator.of(dialogContext);

      unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
      await tester.pumpAndSettle();
      final b = harness.viewModel..setName('Form B');
      final bId = b.state.clientSubmissionId;
      expect(b, isNot(same(a)));
      expect(dialog.isActive, isTrue);

      // Complete A's original dialog from underneath B, as can happen with a
      // delayed route result. B must keep its own identity and fields.
      navigator.removeRoute(dialog, UnsavedChangesDecision.discardAndExit);
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      expect(harness.viewModel, same(b));
      expect(b.state.clientSubmissionId, bId);
      expect(b.state.name, 'Form B');
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'concurrent programmatic removals retain only the owner destination',
      (tester) async {
        final harness = createHarness();

        await harness.pumpForm(tester);
        harness.viewModel.setCity('Campobasso');
        await tester.pump(Duration.zero);

        harness.router.go(RoutePaths.gallery);
        await tester.pump(Duration.zero);
        harness.router.go(RoutePaths.logging);
        await tester.pump(Duration.zero);
        await tester.tap(find.text('Esci senza salvare'));
        await tester.pump(Duration.zero);
        await tester.pumpAndSettle();

        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.gallery,
        );

        harness.router.go(RoutePaths.contentSubmission);
        await tester.pumpAndSettle();
        harness.router.go(RoutePaths.logging);
        await tester.pumpAndSettle();
        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.logging,
        );
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'popping progress does not invoke the dirty parent exit policy',
      (tester) async {
        final harness = createHarness();

        await harness.pumpForm(tester);
        harness.viewModel.setCity('Campobasso');
        unawaited(
          harness.router.pushNamed(RouteNames.contentSubmissionUploadProgress),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);

        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();

        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.text('Suggerimento'), findsOneWidget);
        expect(find.text('Salva ed esci'), findsNothing);
        expect(harness.viewModel.hasUnsavedChanges, isTrue);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI(
      'ordinary-error Back and return-to-form each pop one progress route',
      (tester) async {
        final submissionRepository = ControllableSubmissionRepository(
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
        final harness = createHarness(
          submissionRepository: submissionRepository,
          imagePicker: FakeImagePicker(
            onPickMultipleMedia: () async => <XFile>[
              XFile.fromData(Uint8List.fromList(<int>[1, 2, 3]), name: 'a.jpg'),
            ],
          ),
        );

        await harness.pumpForm(tester);
        await fillValidForm(tester);
        await requestAndPump(
          tester,
          harness.viewModel.requestAddAsset,
          () => harness.viewModel.isAddingAsset,
        );
        await tester.pump(Duration.zero);

        await scrollToAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Invia'),
        );
        await tester.pump(Duration.zero);
        expect(submissionRepository.submitCallCount, 1);
        submissionRepository.completeSubmission(
          Result.error(TimeoutException('response lost')),
        );
        await tester.pumpAndSettle();

        final failedState = harness.viewModel.state;
        final failedIdentity = failedState.clientSubmissionId;
        expect(harness.viewModel.assets, hasLength(1));
        expect(find.text('Riprova'), findsNothing);
        expect(find.text('Torna al modulo'), findsOneWidget);

        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();

        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(ContentSubmissionScreen), findsOneWidget);
        expect(harness.viewModel.state, failedState);
        expect(harness.viewModel.state.clientSubmissionId, failedIdentity);
        expect(harness.viewModel.assets, hasLength(1));
        expect(submissionRepository.submitCallCount, 1);

        unawaited(
          harness.router.pushNamed(RouteNames.contentSubmissionUploadProgress),
        );
        await tester.pumpAndSettle();
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        expect(
          find.byType(ContentSubmissionScreen, skipOffstage: false),
          findsOneWidget,
        );

        await tester.tap(find.text('Torna al modulo'));
        await tester.pumpAndSettle();

        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(find.byType(ContentSubmissionScreen), findsOneWidget);
        expect(harness.viewModel.state, failedState);
        expect(harness.viewModel.state.clientSubmissionId, failedIdentity);
        expect(harness.viewModel.assets, hasLength(1));
        expect(submissionRepository.submitCallCount, 1);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });

  group('Content Submission production router boundary ownership', () {
    testOwnerUI(
      'pre-submit ownership rejects system and predictive exit until handoff',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final repository = ControllableSubmissionRepository();
        addTearDown(
          () => repository.completeSubmission(Result.error(Exception())),
        );
        final harness = createHarness(submissionRepository: repository);

        await harness.pumpForm(tester, withGallerySentinel: true);
        await fillValidForm(tester);
        final submit = find.widgetWithText(FilledButton, 'Invia');
        await tester.scrollUntilVisible(
          submit,
          200,
          scrollable: mainScrollable,
        );
        final invoke = tester.widget<FilledButton>(submit).onPressed!;
        invoke();
        invoke();
        unawaited(tester.binding.handlePopRoute());
        await pumpCommandTurns(tester);
        await startPredictiveBack(tester);
        await commitPredictiveBack(tester, settle: false);
        await pumpCommandTurns(tester);
        expect(find.text('Esci senza salvare'), findsNothing);
        debugDefaultTargetPlatformOverride = null;

        expect(repository.submitCallCount, 1);
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        repository.completeSubmission(
          Result.error(Exception('remote failure')),
        );
        await tester.pumpAndSettle();
        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(harness.viewModel.hasUnsavedChanges, isTrue);
        expect(repository.submitCallCount, 1);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    for (final legalLink in <String>[
      'Termini e condizioni',
      'Informativa sulla privacy',
    ]) {
      testOwnerUI(
        '$legalLink ownership rejects system and predictive exit until launch',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          final harness = createHarness();
          final checkpoint = Completer<Result<void>>();
          harness.externalUrlService.pendingLaunch = checkpoint;

          await harness.pumpForm(tester, withGallerySentinel: true);
          harness.viewModel.setCity('Campobasso');
          await tester.pump(Duration.zero);
          await scrollToAndTap(tester, find.text(legalLink));

          expect(harness.externalUrlService.launchedUrls, hasLength(1));
          final systemBack = tester.binding.handlePopRoute();
          await tester.pump(Duration.zero);
          await systemBack;
          await startPredictiveBack(tester);
          await commitPredictiveBack(tester);
          await tester.pump(Duration.zero);
          debugDefaultTargetPlatformOverride = null;

          expect(find.text('Salva ed esci'), findsNothing);
          expect(find.byType(ContentSubmissionScreen), findsOneWidget);

          await tester.pumpAndSettle();

          checkpoint.complete(const Result.success(null));
          await tester.pumpAndSettle();
          expect(harness.externalUrlService.launchedUrls, hasLength(1));
          expect(await tester.binding.handlePopRoute(), isTrue);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Esci senza salvare'));
          await tester.pumpAndSettle();
          expect(
            harness.router.routeInformationProvider.value.uri.path,
            RoutePaths.gallery,
          );
          expect(tester.takeException(), isNull);
        },
        disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
      );
    }

    testOwnerUI('failed Terms boundary releases ownership for normal Back', (
      tester,
    ) async {
      final harness = createHarness();
      final checkpoint = Completer<Result<void>>();
      harness.externalUrlService.pendingLaunch = checkpoint;

      await harness.pumpForm(tester, withGallerySentinel: true);
      harness.viewModel.setCity('Campobasso');
      await tester.pump(Duration.zero);
      await scrollToAndTap(tester, find.text('Termini e condizioni'));

      checkpoint.complete(Result.error(Exception('launch failed')));
      await tester.pumpAndSettle();

      expect(harness.externalUrlService.launchedUrls, hasLength(1));
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      final systemBack = tester.binding.handlePopRoute();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      expect(await systemBack, isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'owning exit denies every form boundary before it removes the form',
      (tester) async {
        final repository = ControllableSubmissionRepository();
        final harness = createHarness(submissionRepository: repository);

        await harness.pumpForm(tester, withGallerySentinel: true);
        await fillValidForm(tester);

        final terms = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Termini e condizioni'),
            matching: find.byType(InkWell),
          ),
        );
        final privacy = tester.widget<InkWell>(
          find.ancestor(
            of: find.text('Informativa sulla privacy'),
            matching: find.byType(InkWell),
          ),
        );
        final submitFinder = find.widgetWithText(FilledButton, 'Invia');
        await tester.scrollUntilVisible(
          submitFinder,
          200,
          scrollable: mainScrollable,
        );
        await tester.ensureVisible(submitFinder);
        final submit = tester.widget<FilledButton>(submitFinder);

        final exitAttempt = tester.binding.handlePopRoute();
        await tester.pump(Duration.zero);
        expect(find.text('Esci senza salvare'), findsOneWidget);

        submit.onPressed!();
        terms.onTap!();
        privacy.onTap!();
        await tester.pump(Duration.zero);

        expect(repository.submitCallCount, 0);
        expect(harness.externalUrlService.launchedUrls, isEmpty);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);

        await tester.tap(find.text('Esci senza salvare'));
        await tester.pumpAndSettle();
        await tester.pump(Duration.zero);
        submit.onPressed!();
        terms.onTap!();
        privacy.onTap!();
        await tester.pump(Duration.zero);

        expect(repository.submitCallCount, 0);
        expect(harness.externalUrlService.launchedUrls, isEmpty);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);

        expect(await exitAttempt, isTrue);
        await tester.pumpAndSettle();

        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.gallery,
        );
        expect(repository.submitCallCount, 0);
        expect(harness.externalUrlService.launchedUrls, isEmpty);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );

    testOwnerUI('cancelled exit releases Terms and Privacy boundaries', (
      tester,
    ) async {
      final harness = createHarness();

      await harness.pumpForm(tester, withGallerySentinel: true);
      await fillValidForm(tester);

      final exitAttempt = tester.binding.handlePopRoute();
      await tester.pump(Duration.zero);
      await tester.tap(find.text('Annulla'));
      expect(await exitAttempt, isTrue);
      await tester.pumpAndSettle();

      await scrollToAndTap(tester, find.text('Termini e condizioni'));
      await tester.pumpAndSettle();
      expect(harness.externalUrlService.launchedUrls, hasLength(1));
      harness.viewModel.setCity('Isernia');
      await tester.pump(Duration.zero);
      await scrollToAndTap(tester, find.text('Informativa sulla privacy'));
      await tester.pumpAndSettle();
      expect(harness.externalUrlService.launchedUrls, hasLength(2));

      harness.viewModel.setCity('Termoli');
      await tester.pump(Duration.zero);
      final laterBack = tester.binding.handlePopRoute();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);
      expect(find.text('Esci senza salvare'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      expect(await laterBack, isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI('cancelled exit releases a later submit boundary', (
      tester,
    ) async {
      final repository = ControllableSubmissionRepository();
      addTearDown(
        () => repository.completeSubmission(Result.error(Exception())),
      );
      final harness = createHarness(submissionRepository: repository);

      await harness.pumpForm(tester, withGallerySentinel: true);
      await fillValidForm(tester);

      final exitAttempt = tester.binding.handlePopRoute();
      await tester.pump(Duration.zero);
      await tester.tap(find.text('Annulla'));
      expect(await exitAttempt, isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(ContentSubmissionScreen), findsOneWidget);

      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Invia'))
          .onPressed!();
      await tester.pump(Duration.zero);
      await tester.pump(Duration.zero);

      expect(repository.submitCallCount, 1);
      expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals));

    testOwnerUI(
      'failed progress Home uses the parent exit policy and releases the '
      'form handoff',
      (tester) async {
        final repository = ControllableSubmissionRepository();
        final harness = createHarness(submissionRepository: repository);

        await harness.pumpForm(tester, withGallerySentinel: true);
        await fillValidForm(tester);

        await scrollToAndTap(
          tester,
          find.widgetWithText(FilledButton, 'Invia'),
        );
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);
        expect(find.byType(ContentSubmissionProgressScreen), findsOneWidget);
        repository.completeSubmission(
          Result.error(Exception('remote failure')),
        );
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);

        final submittedIdentity = harness.viewModel.state.clientSubmissionId;
        harness.viewModel.setCity('Isernia');
        await tester.pump(Duration.zero);
        await tester.tap(find.text('Torna alla home'));
        await tester.pump(Duration.zero);

        expect(find.text('Esci senza salvare'), findsOneWidget);
        expect(repository.submitCallCount, 1);

        await tester.tap(find.text('Esci senza salvare'));
        await tester.pumpAndSettle();

        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.home,
        );
        expect(harness.viewModel.state.clientSubmissionId, submittedIdentity);
        expect(find.byType(ContentSubmissionProgressScreen), findsNothing);

        unawaited(harness.router.pushNamed(RouteNames.contentSubmission));
        await tester.pumpAndSettle();
        expect(find.byType(ContentSubmissionScreen), findsOneWidget);
        expect(await tester.binding.handlePopRoute(), isTrue);
        await tester.pumpAndSettle();
        expect(
          harness.router.routeInformationProvider.value.uri.path,
          RoutePaths.home,
        );
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => disposeContentSubmissionOwners(ownerDisposals),
    );
  });
}

final class _ContentSubmissionRouteHarness {
  _ContentSubmissionRouteHarness({
    required this.imagePicker,
    required this.submissionRepository,
    required this.externalUrlService,
  }) {
    final syncUseCase = SyncUseCase(
      logger: MockLogger(),
      cityRepository: FakeCityRepository(),
      eventRepository: FakeEventRepository(),
      mediaRepository: FakeMediaRepository(),
      placeRepository: FakePlaceRepository(),
      settingsRepository: FakeSettingsRepository(
        lastSyncedAt: DateTime.now(),
        contentSyncCursorAt: DateTime.utc(2026, 10, 12),
      ),
      cursorSource: FakeSyncCursorSource(),
      transactionCoordinator: FakeTransactionCoordinator(),
    );
    syncViewModel = SyncViewModel(syncUseCase: syncUseCase);
    urlLaunchService = UrlLaunchService(
      logger: MockLogger(),
      externalUrlService: externalUrlService,
    );
    router = buildAppRouter(syncViewModel: syncViewModel);
  }

  final FakeImagePicker imagePicker;
  final ControllableSubmissionRepository submissionRepository;
  final FakeExternalUrlService externalUrlService;
  late final GoRouter router;
  late final SyncViewModel syncViewModel;
  late ContentSubmissionViewModel _lastViewModel;
  ContentSubmissionViewModel get viewModel {
    final visible = find.byType(ContentSubmissionScreen).evaluate();
    if (visible.length == 1) {
      _lastViewModel =
          (visible.single.widget as ContentSubmissionScreen).viewModel;
    }
    return _lastViewModel;
  }

  late final UrlLaunchService urlLaunchService;

  Future<void> pumpForm(
    WidgetTester tester, {
    bool withGallerySentinel = false,
    bool settleAfterPush = true,
  }) async {
    router.go(
      withGallerySentinel ? RoutePaths.gallery : RoutePaths.contentSubmission,
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<EventRepository>.value(value: FakeEventRepository()),
          Provider<PlaceRepository>.value(value: FakePlaceRepository()),
          Provider<SearchRepository>.value(value: FakeSearchRepository()),
          Provider<Logger>.value(value: MockLogger()),
          Provider<ContentSubmissionRepository>.value(
            value: submissionRepository,
          ),
          Provider<GuestIdentityRepository>.value(
            value: FakeGuestIdentityRepository(),
          ),
          Provider<ImagePicker>.value(value: imagePicker),
          ChangeNotifierProvider<SyncViewModel>.value(value: syncViewModel),
          Provider<UrlLaunchService>.value(value: urlLaunchService),
        ],
        child: MaterialApp.router(
          restorationScopeId: 'app',
          scaffoldMessengerKey: $scaffoldMessengerKey,
          routerConfig: router,
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: const [Locale('en'), Locale('it')],
        ),
      ),
    );
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    if (withGallerySentinel) {
      unawaited(router.push(RoutePaths.contentSubmission));
      if (settleAfterPush) {
        await tester.pumpAndSettle();
      } else {
        await tester.pump(Duration.zero);
        await tester.pump(Duration.zero);
      }
    }
    _lastViewModel = viewModel;
  }

  void dispose() {
    router.dispose();
    syncViewModel.dispose();
  }
}
