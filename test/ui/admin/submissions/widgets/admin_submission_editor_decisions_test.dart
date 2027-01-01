import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_decision_area.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_fields.dart';
import 'package:moliseis/ui/geo_map/widgets/geo_map.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_editor_interactions.dart';
import '../../../../support/admin_save_route_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  late AdminSaveRouteHarness harness;
  for (final expanded in [false, true]) {
    for (final (scenario, isEvent, imported, category, dirty, primary) in [
      ('Place', false, false, ContentCategory.history, false, 'luogo'),
      ('Event', true, false, ContentCategory.history, false, 'evento'),
      ('imported Event', true, true, ContentCategory.history, false, 'evento'),
      ('dirty Event', true, false, ContentCategory.history, true, null),
      ('dirty imported', true, true, ContentCategory.history, true, null),
      (
        'missing category',
        false,
        false,
        ContentCategory.unknown,
        false,
        'luogo',
      ),
      (
        'imported without category',
        true,
        true,
        ContentCategory.unknown,
        false,
        'evento',
      ),
    ]) {
      testOwnerUI('primary action of a pending $scenario '
          '(expanded: $expanded)', (tester) async {
        harness = AdminSaveRouteHarness();
        harness.repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            description: null,
            category: category,
            startDate: isEvent ? DateTime.utc(2026, 3, 29, 0, 30) : null,
            imported: imported,
            modifiedAtToken: '2026-08-20T00:00:00.123456Z',
          ),
        );
        await tester.binding.setSurfaceSize(Size(expanded ? 1200 : 600, 1000));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await harness.openEditor(tester, target: 1);
        if (dirty) {
          harness.owner.fields.setName(
            'Unsaved work',
            activation: harness.owner.activation,
          );
          await tester.pumpAndSettle();
        }
        final area = tester.widget<AdminSubmissionDecisionArea>(
          find.byType(AdminSubmissionDecisionArea),
        );
        expect(area.expanded, expanded);
        final label = dirty ? 'Salva modifiche' : 'Pubblica come $primary';
        final button = find.widgetWithText(FilledButton, label);
        expect(button.hitTestable(), findsOneWidget);
        expect(
          find.descendant(
            of: find.byWidget(area.primaryAction!),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
        // A missing category disables the offer instead of hiding it.
        final publishable = category != ContentCategory.unknown;
        expect(
          tester.widget<FilledButton>(button).onPressed != null,
          dirty || publishable,
        );
        await showAdminEditorActions(tester);
        expect(find.text(label), findsOneWidget);
        final type = isEvent ? 'evento' : 'luogo';
        final publish = find.widgetWithText(
          FilledButton,
          'Pubblica come $type',
        );
        final reject = find.widgetWithText(FilledButton, 'Rifiuta');
        expect(find.textContaining('Pubblica come'), findsOneWidget);
        expect(
          tester.widget<FilledButton>(publish).onPressed != null,
          !dirty && publishable,
        );
        expect(tester.widget<FilledButton>(reject).onPressed != null, !dirty);
        expect(
          find.text(
            'Salva le modifiche prima di moderare. '
            'Il salvataggio non pubblica.',
          ),
          dirty ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Seleziona una categoria e salva prima di pubblicare.'),
          publishable ? findsNothing : findsOneWidget,
        );
        expect(harness.repository.updateIds, isEmpty);
        expect(harness.repository.promoteCalls, isEmpty);
        expect(harness.repository.rejectIds, isEmpty);
        expect(tester.takeException(), isNull);
      }, disposeOwners: () => harness.dispose());
    }

    testOwnerUI('primary action of a new submission is Create '
        '(expanded: $expanded)', (tester) async {
      harness = AdminSaveRouteHarness();
      await tester.binding.setSurfaceSize(Size(expanded ? 1200 : 600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester);
      final create = find.widgetWithText(FilledButton, 'Crea contributo');
      expect(create.hitTestable(), findsOneWidget);
      expect(tester.widget<FilledButton>(create).onPressed, isNotNull);
      await showAdminEditorActions(tester);
      expect(find.textContaining('Pubblica come'), findsNothing);
      expect(find.text('Rifiuta'), findsNothing);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => harness.dispose());
  }

  testOwnerUI(
    'rejected temporal edit retains the saved Event and its rejection',
    (tester) async {
      harness = AdminSaveRouteHarness();
      final originalStart = DateTime.utc(2026, 3, 29, 0, 30);
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          description: null,
          startDate: originalStart,
          modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        ),
      );
      await harness.openEditor(tester, target: 1);
      harness.owner.fields.setStartClockTime(
        EventClockTime(2, 30),
        activation: harness.owner.activation,
      );
      await tester.pumpAndSettle();
      expect(
        harness.owner.fields.eventTimeIssue,
        EventTimeIssue.nonexistentLocalTime,
      );
      expect(harness.owner.fields.startDate, originalStart);
      expect(harness.owner.isDirty, isFalse);
      await showAdminEditorActions(tester);
      final reject = find.widgetWithText(FilledButton, 'Rifiuta');
      expect(tester.widget<FilledButton>(reject).onPressed, isNotNull);
      await tester.tap(reject);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pumpAndSettle();
      expect(harness.repository.rejectIds, [1]);
    },
    disposeOwners: () => harness.dispose(),
  );

  for (final offscreenSection in ['content', 'location']) {
    testOwnerUI('valid Save admits once with $offscreenSection off-screen', (
      tester,
    ) async {
      harness = AdminSaveRouteHarness();
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          description: null,
          modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        ),
      );
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester, target: 1);
      harness.owner.fields.setName(
        'Saved once',
        activation: harness.owner.activation,
      );
      await tester.pumpAndSettle();
      if (offscreenSection == 'content') {
        final scrollable = find
            .descendant(
              of: find.byKey(const ValueKey('admin_submission_editor_scroll')),
              matching: find.byType(Scrollable),
            )
            .first;
        tester
            .state<ScrollableState>(scrollable)
            .position
            .jumpTo(
              tester
                  .state<ScrollableState>(scrollable)
                  .position
                  .maxScrollExtent,
            );
        await tester.pumpAndSettle();
      }
      final fields = tester.widget<ContentSubmissionFields>(
        find.byType(ContentSubmissionFields, skipOffstage: false),
      );
      expect(fields.formKey.currentState, isNotNull);
      final save = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Salva modifiche'),
          )
          .onPressed!;
      save();
      save();
      await tester.pumpAndSettle();
      expect(harness.repository.updateIds, [1]);
      // One admitted execution presents exactly one local Progress page.
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
      expect(harness.repository.promoteCalls, isEmpty);
    }, disposeOwners: () => harness.dispose());
  }

  testOwnerUI('identity placeholders and metadata keep selective privacy', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    await harness.openEditor(tester);
    expect(find.text('Titolo da inserire'), findsOneWidget);
    expect(find.text('Comune da indicare'), findsOneWidget);
    expect(find.text('Luogo · Nuovo contributo'), findsOneWidget);
    harness.owner.fields.setName(
      'Private identity',
      activation: harness.owner.activation,
    );
    await tester.pumpAndSettle();
    expect(find.text('Private identity'), findsOneWidget);
    expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
    expect(harness.repository.createInputs, isEmpty);
  }, disposeOwners: () => harness.dispose());
  for (final status in [
    AdminSubmissionStatus.accepted,
    AdminSubmissionStatus.rejected,
  ]) {
    testOwnerUI(
      'final $status blocks keyboard and pointer editing at normal contrast',
      (tester) async {
        harness = AdminSaveRouteHarness();
        harness.repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            status: status,
            startDate: DateTime.utc(2026, 3, 29, 0, 30),
            modifiedAtToken: '2026-08-20T00:00:00.123456Z',
          ),
        );
        await harness.openEditor(tester, target: 1);
        expect(find.text('Contributo concluso · sola lettura'), findsOneWidget);
        final fields = find.byType(
          ContentSubmissionFields,
          skipOffstage: false,
        );
        expect(
          find.ancestor(of: fields, matching: find.byType(Opacity)),
          findsNothing,
        );
        expect(
          find.ancestor(
            of: fields,
            matching: find.byWidgetPredicate(
              (w) => w is IgnorePointer && w.ignoring,
            ),
          ),
          findsOneWidget,
        );
        for (final label in ['Storia', 'Seleziona sulla mappa']) {
          await revealAdminEditorWidget(tester, find.text(label));
          await tester.tap(find.text(label), warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        final date = find.textContaining('Inizia il');
        await revealAdminEditorWidget(tester, date);
        await tester.tap(date, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(DatePickerDialog), findsNothing);
        expect(find.byType(GeoMap), findsNothing);
        for (var tab = 0; tab < 12; tab++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.tab);
          await tester.pump();
          for (final field in tester.widgetList<EditableText>(
            find.byType(EditableText, skipOffstage: false),
          )) {
            expect(field.focusNode.hasFocus, isFalse);
          }
        }
        expect(harness.owner.isDirty, isFalse);
        expect(harness.owner.fields.category, ContentCategory.history);
        expect(find.text('Salva modifiche'), findsNothing);
        expect(find.text('Rifiuta'), findsNothing);
        expect(harness.repository.updateIds, isEmpty);
        expect(harness.repository.promoteCalls, isEmpty);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => harness.dispose(),
    );
  }
}
