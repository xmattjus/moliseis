import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_location_editor.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_fields.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_editor_interactions.dart';
import '../../../../support/admin_save_route_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  late AdminSaveRouteHarness harness;
  testOwnerUI('forms and drafts survive scrolling and responsive resizing', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    await tester.binding.setSurfaceSize(const Size(840, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.openEditor(tester, target: 1);

    expect(find.text('Target 1'), findsWidgets);

    final contentForm = find.descendant(
      of: find.byType(ContentSubmissionFields),
      matching: find.byType(Form),
    );
    final locationForm = find.descendant(
      of: find.byType(AdminSubmissionLocationEditor),
      matching: find.byType(Form),
    );
    final contentState = tester.state<FormState>(contentForm);
    final locationState = tester.state<FormState>(locationForm);

    final quill = tester.widget<QuillEditor>(find.byType(QuillEditor));
    quill.controller.replaceText(
      0,
      0,
      'Rich text survives resizing',
      const TextSelection.collapsed(offset: 28),
    );
    quill.controller.updateSelection(
      TextSelection.collapsed(offset: quill.controller.document.length - 1),
      ChangeSource.local,
    );
    final selection = quill.controller.selection;

    final coordinateMode = find.text('Coordinate');
    await tester.ensureVisible(coordinateMode);
    await tester.tap(coordinateMode);
    await tester.pumpAndSettle();
    final latitude = find
        .descendant(
          of: find.byType(AdminSubmissionLocationEditor),
          matching: find.byType(TextFormField),
        )
        .first;
    await tester.enterText(latitude, '-');
    await tester.pump();

    for (final width in [320.0, 600.0, 840.0, 1200.0]) {
      await tester.binding.setSurfaceSize(Size(width, 1600));
      await tester.pumpAndSettle();
      expect(tester.state<FormState>(contentForm), same(contentState));
      expect(tester.state<FormState>(locationForm), same(locationState));
      final currentQuill = tester.widget<QuillEditor>(find.byType(QuillEditor));
      expect(currentQuill.controller.selection, selection);
      expect(
        harness.owner.fields.description,
        quill.controller.document.toPlainText().trim(),
      );
      expect(harness.owner.fields.latitudeText, '-');
    }

    final scrollable = find
        .descendant(
          of: find.byKey(const ValueKey('admin_submission_editor_scroll')),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.drag(scrollable, const Offset(0, -1200));
    await tester.pumpAndSettle();
    await tester.drag(scrollable, const Offset(0, 1200));
    await tester.pumpAndSettle();
    expect(tester.state<FormState>(contentForm), same(contentState));
    expect(tester.state<FormState>(locationForm), same(locationState));
    expect(harness.owner.fields.latitudeText, '-');
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'unresolved timed start keeps Save blocked with reachable feedback',
    (tester) async {
      harness = AdminSaveRouteHarness();
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(modifiedAtToken: '2026-08-20T00:00:00.123456Z'),
      );
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester, target: 1);
      harness.owner.fields.setEventEnabled(
        enabled: true,
        activation: harness.owner.activation,
      );
      harness.owner.fields.setStartCalendarDate(
        EventCalendarDate(2026, 3, 29),
        activation: harness.owner.activation,
      );
      await tester.pump();

      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Controlla data e ora dell’evento'),
        findsOneWidget,
      );
      expect(harness.repository.updateInputs, isEmpty);
      expect(
        harness.owner.fields.startCalendarDate,
        EventCalendarDate(2026, 3, 29),
      );
      expect(harness.owner.fields.startClockTime, isNull);
      expect(harness.repository.promoteCalls, isEmpty);
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('admin_validation_feedback')));
      await tester.pumpAndSettle();
      expect(
        find.text('Seleziona un orario di inizio.').hitTestable(),
        findsOneWidget,
      );
      expect(harness.repository.updateInputs, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI(
    'valid Save is admitted when the unvisited location section is off-screen',
    (tester) async {
      harness = AdminSaveRouteHarness();
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester, target: 1);
      final location = tester.widget<AdminSubmissionLocationEditor>(
        find.byType(AdminSubmissionLocationEditor, skipOffstage: false),
      );
      expect(location.formKey.currentState, isNotNull);
      harness.owner.fields.setName(
        'Unvisited location Save',
        activation: harness.owner.activation,
      );
      await tester.pumpAndSettle();

      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      expect(save, findsOneWidget);
      expect(save.hitTestable(), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
      expect(harness.repository.updateInputs, hasLength(1));
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('rejected Rome DST time edit blocks Save and reveals its error', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        startDate: DateTime.utc(2026, 3, 29, 0, 30),
      ),
    );
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.openEditor(tester, target: 1);
    expect(harness.owner.isActivationCurrent(harness.owner.activation), isTrue);
    harness.owner.fields.setStartClockTime(
      EventClockTime(2, 30),
      activation: harness.owner.activation,
    );
    await tester.pump();

    expect(
      harness.owner.fields.eventTimeIssue,
      EventTimeIssue.nonexistentLocalTime,
    );
    expect(harness.owner.fields.startDate, DateTime.utc(2026, 3, 29, 0, 30));
    final save = find.widgetWithText(FilledButton, 'Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Controlla data e ora dell’evento'),
      findsOneWidget,
    );
    expect(harness.repository.updateInputs, isEmpty);
    await tester.tap(find.byKey(const ValueKey('admin_validation_feedback')));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('non esiste in Italia').hitTestable(),
      findsOneWidget,
    );
    expect(harness.owner.fields.startDate, DateTime.utc(2026, 3, 29, 0, 30));
    expect(harness.repository.updateInputs, isEmpty);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('coordinate error action reveals fields hidden by Map mode', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        latitude: 41,
        longitude: 14,
      ),
    );
    await tester.binding.setSurfaceSize(const Size(600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.openEditor(tester, target: 1);
    await revealAdminEditorWidget(
      tester,
      find.byType(AdminSubmissionLocationEditor),
    );
    harness.owner.fields.setLatitudeText(
      '91',
      activation: harness.owner.activation,
    );
    await tester.pump();
    expect(find.text('Mappa').hitTestable(), findsOneWidget);
    final latitude = find
        .descendant(
          of: find.byType(AdminSubmissionLocationEditor, skipOffstage: false),
          matching: find.byType(TextFormField, skipOffstage: false),
          skipOffstage: false,
        )
        .first;
    expect(latitude.hitTestable(), findsNothing);

    final save = find.widgetWithText(FilledButton, 'Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Correggi le coordinate della posizione.'),
      findsOneWidget,
    );
    expect(harness.repository.updateInputs, isEmpty);
    await tester.tap(find.byKey(const ValueKey('admin_validation_feedback')));
    await tester.pumpAndSettle();

    await revealAdminEditorWidget(tester, latitude);
    expect(latitude.hitTestable(), findsOneWidget);
    expect(tester.widget<TextFormField>(latitude).controller!.text, '91');
    expect(harness.repository.updateInputs, isEmpty);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('scaled decision panel falls back and save remains reachable', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    await tester.binding.setSurfaceSize(const Size(1200, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await harness.openEditor(tester, target: 1);

    expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
    await revealAdminEditorWidget(tester, find.text('Salva modifiche'));
    expect(find.text('Salva modifiche').hitTestable(), findsOneWidget);
    final layout = find
        .ancestor(
          of: find.byKey(const ValueKey('admin_submission_editor_scroll')),
          matching: find.byType(Flex),
        )
        .first;
    expect(tester.widget<Flex>(layout).direction, Axis.vertical);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());
  testOwnerUI('invalid off-screen content reveals its field without Save', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    await tester.binding.setSurfaceSize(const Size(320, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.openEditor(tester, target: 1);
    final name = find.widgetWithText(TextFormField, 'Luogo o evento');
    await revealAdminEditorWidget(tester, name);
    await tester.enterText(name, '');
    await tester.pumpAndSettle();
    final body = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(
                  const ValueKey('admin_submission_editor_scroll'),
                ),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    body.jumpTo(body.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(name.hitTestable(), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
    await tester.pumpAndSettle();
    expect(
      find.text('Controlla i campi del contributo.').hitTestable(),
      findsOneWidget,
    );
    expect(name.hitTestable(), findsOneWidget);
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
    expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
    expect(harness.repository.updateIds, isEmpty);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'new validation callbacks cannot scroll a covered or disposed editor',
    (tester) async {
      harness = AdminSaveRouteHarness();
      await harness.openEditor(tester, target: 1);
      harness.owner.fields.setEventEnabled(
        enabled: true,
        activation: harness.owner.activation,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
      await tester.pumpAndSettle();
      final reveal = tester
          .widget<TextButton>(
            find.byKey(const ValueKey('admin_validation_feedback')),
          )
          .onPressed!;
      final editorContext = tester.element(
        find.byType(AdminSubmissionEditorScreen),
      );
      final body =
          tester
              .state<ScrollableState>(
                find
                    .descendant(
                      of: find.byKey(
                        const ValueKey('admin_submission_editor_scroll'),
                      ),
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position
            ..jumpTo(0);
      await tester.pumpAndSettle();
      final dialog = showDialog<void>(
        context: editorContext,
        builder: (_) => const AlertDialog(content: Text('Cover editor')),
      );
      await tester.pumpAndSettle();
      reveal();
      await tester.pumpAndSettle();
      expect(body.pixels, 0);
      Navigator.of(tester.element(find.text('Cover editor'))).pop();
      await dialog;
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      reveal();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(harness.repository.updateInputs, isEmpty);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('local constraints choose compact layout inside a wide window', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    harness.pushEditor(tester, target: 1);
    await tester.pumpWidget(
      Center(child: SizedBox(width: 600, child: harness.app())),
    );
    await tester.pumpAndSettle();
    final layout = find
        .ancestor(
          of: find.byKey(const ValueKey('admin_submission_editor_scroll')),
          matching: find.byType(Flex),
        )
        .first;
    expect(tester.widget<Flex>(layout).direction, Axis.vertical);
    expect(find.text('Pubblica come luogo').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());
  testOwnerUI(
    'narrow editor keeps fields and decisions reachable above keyboard',
    (tester) async {
      harness = AdminSaveRouteHarness();
      await tester.binding.setSurfaceSize(const Size(320, 500));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      tester.view.viewInsets = FakeViewPadding(
        bottom: 100 * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetViewInsets);
      await harness.openEditor(tester, target: 1);
      final city = find.widgetWithText(TextFormField, 'Città');
      await revealAdminEditorWidget(tester, city);
      await tester.tap(city);
      await tester.enterText(city, 'Isernia');
      await tester.pumpAndSettle();
      expect(city.hitTestable(), findsOneWidget);
      await openAdminEditorDecisions(tester);
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      expect(save.hitTestable(), findsOneWidget);
      expect(tester.getBottomRight(save).dy, lessThanOrEqualTo(400));
      expect(harness.owner.fields.city, 'Isernia');
      expect(harness.repository.updateIds, isEmpty);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );
}
