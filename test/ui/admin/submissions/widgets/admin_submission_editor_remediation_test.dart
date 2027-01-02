import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_decision_area.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_fields.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_editor_interactions.dart';
import '../../../../support/admin_save_route_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/typography_measurement_harness.dart';

void main() {
  setUpAll(loadTypographyMeasurementFont);
  late AdminSaveRouteHarness harness;

  testOwnerUI(
    'name feedback survives unrelated changes and clears on correction',
    (tester) async {
      harness = AdminSaveRouteHarness();
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester, target: 1);
      final name = find.widgetWithText(TextFormField, 'Luogo o evento');
      await revealAdminEditorWidget(tester, name);
      await tester.enterText(name, '');
      await tester.pump();
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final feedback = find.byKey(const ValueKey('admin_validation_feedback'));
      expect(feedback, findsOneWidget);
      final obsoleteReveal = tester.widget<TextButton>(feedback).onPressed!;
      harness.owner.fields.setCoordinates(
        41,
        14,
        activation: harness.owner.activation,
      );
      await tester.pump();
      expect(feedback, findsOneWidget);
      final city = find.widgetWithText(TextFormField, 'Città');
      await revealAdminEditorWidget(tester, city);
      await tester.enterText(city, 'Isernia');
      await tester.pump();
      expect(feedback, findsOneWidget);
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(harness.repository.updateIds, isEmpty);
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      expect(feedback, findsOneWidget);
      await revealAdminEditorWidget(tester, name);
      await tester.enterText(name, 'Nome corretto');
      await tester.pump();
      expect(harness.owner.fields.name, 'Nome corretto');
      expect(feedback, findsNothing);
      final contentScroll = tester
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
      final correctedOffset = contentScroll.pixels;
      obsoleteReveal();
      await tester.pumpAndSettle();
      expect(contentScroll.pixels, correctedOffset);
      expect(feedback, findsNothing);
      expect(harness.repository.updateIds, isEmpty);
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(harness.repository.updateIds, [1]);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('coordinate feedback clears after correcting the actual input', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        description: null,
        latitude: 41,
        longitude: 14,
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
      ),
    );
    await tester.binding.setSurfaceSize(const Size(600, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await harness.openEditor(tester, target: 1);
    await revealAdminEditorWidget(tester, find.text('Coordinate'));
    await tester.tap(find.text('Coordinate'));
    await tester.pumpAndSettle();
    final latitude = find.widgetWithText(TextFormField, 'Latitudine');
    await revealAdminEditorWidget(tester, latitude);
    await tester.enterText(latitude, '91');
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Correggi le coordinate della posizione.'),
      findsOneWidget,
    );
    harness.owner.fields.setName(
      'unrelated',
      activation: harness.owner.activation,
    );
    await tester.pump();
    expect(
      find.text('Correggi le coordinate della posizione.'),
      findsOneWidget,
    );
    await revealAdminEditorWidget(tester, latitude);
    await tester.enterText(latitude, '41.2');
    await tester.pump();
    expect(
      find.byKey(const ValueKey('admin_validation_feedback')),
      findsNothing,
    );
    expect(harness.repository.updateIds, isEmpty);
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'rejected DST time preserves start and feedback clears on valid correction',
    (tester) async {
      harness = AdminSaveRouteHarness();
      final start = DateTime.utc(2026, 3, 29, 0, 30);
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          description: null,
          startDate: start,
          modifiedAtToken: '2026-08-20T00:00:00.123456Z',
        ),
      );
      await tester.binding.setSurfaceSize(const Size(600, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await harness.openEditor(tester, target: 1);
      tester
          .widget<ContentSubmissionFields>(find.byType(ContentSubmissionFields))
          .onStartTimeChanged(EventClockTime(2, 30));
      await tester.pump();
      expect(harness.owner.fields.startDate, start);
      expect(harness.owner.fields.eventTimeIssue, isNotNull);
      final save = find.widgetWithText(FilledButton, 'Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      final feedback = find.byKey(const ValueKey('admin_validation_feedback'));
      expect(find.text('Controlla data e ora dell’evento.'), findsOneWidget);
      final obsoleteReveal = tester.widget<TextButton>(feedback).onPressed!;
      harness.owner.fields.setName(
        'unrelated',
        activation: harness.owner.activation,
      );
      await tester.pump();
      expect(feedback, findsOneWidget);
      tester
          .widget<ContentSubmissionFields>(find.byType(ContentSubmissionFields))
          .onStartTimeChanged(EventClockTime(3, 30));
      await tester.pump();
      expect(harness.owner.fields.eventTimeIssue, isNull);
      expect(harness.owner.fields.startDate, DateTime.utc(2026, 3, 29, 1, 30));
      expect(feedback, findsNothing);
      expect(harness.repository.updateIds, isEmpty);
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      obsoleteReveal();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );

  testOwnerUI('activation replacement revokes pending validation navigation', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness();
    harness.repository.getByIdResults[2] = Result.success(
      sampleAdminSubmission(
        id: 2,
        name: 'Nuovo contributo',
        description: null,
        modifiedAtToken: '2026-08-20T00:00:00.123456Z',
      ),
    );
    await harness.openEditor(tester, target: 1);
    final name = find.widgetWithText(TextFormField, 'Luogo o evento');
    await revealAdminEditorWidget(tester, name);
    await tester.enterText(name, '');
    await tester.pump();
    final save = find.widgetWithText(FilledButton, 'Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final feedback = find.byKey(const ValueKey('admin_validation_feedback'));
    final obsoleteReveal = tester.widget<TextButton>(feedback).onPressed!;
    // One local departure decision precedes Dashboard's next selection.
    harness.back(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Esci senza salvare'));
    await tester.pumpAndSettle();
    harness.pushEditor(tester, target: 2);
    await tester.pumpAndSettle();
    expect(harness.owner.submissionId, 2);
    expect(feedback, findsNothing);
    final contentScroll = tester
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
    final offset = contentScroll.pixels;
    obsoleteReveal();
    await tester.pumpAndSettle();
    expect(contentScroll.pixels, offset);
    expect(tester.takeException(), isNull);
    expect(harness.repository.updateIds, isEmpty);
  }, disposeOwners: () => harness.dispose());

  for (final scale in [1.0, 2.0]) {
    for (final expanded in [false, true]) {
      testOwnerUI(
        'actual editor pins the publication and complete alternatives '
        '${expanded ? 'expanded' : 'compact'} at scale $scale',
        (tester) async {
          harness = AdminSaveRouteHarness();
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(expanded ? 1800 : 320, 500);
          tester.view.viewInsets = const FakeViewPadding(bottom: 100);
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetViewInsets);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          harness.repository.getByIdResults[1] = Result.success(
            sampleAdminSubmission(
              name: List.filled(8, 'Festa del paese').join(' '),
              description: null,
              startDate: DateTime.utc(2026, 10, 2),
              imported: true,
              modifiedAtToken: '2026-08-20T00:00:00.123456Z',
            ),
          );
          harness.pushEditor(tester, target: 1);
          await tester.pumpWidget(
            Builder(
              builder: (context) =>
                  harness.app(theme: AppThemeData.light(context: context)),
            ),
          );
          await tester.pumpAndSettle();
          await openAdminEditorDecisions(tester);
          final area = find.byType(AdminSubmissionDecisionArea);
          expect(
            tester.widget<AdminSubmissionDecisionArea>(area).expanded,
            expanded,
          );
          final publish = find.widgetWithText(
            FilledButton,
            'Pubblica come evento',
          );
          expect(tester.widget<FilledButton>(publish).onPressed, isNotNull);
          await tester.ensureVisible(publish);
          await tester.pumpAndSettle();
          expect(publish.hitTestable(), findsOneWidget);
          await showAdminEditorActions(tester);
          final secondary = find.byKey(
            const ValueKey('admin_decision_complete_scroll'),
          );
          final reject = find.widgetWithText(FilledButton, 'Rifiuta');
          await tester.ensureVisible(reject);
          await tester.pumpAndSettle();
          final target = tester.getRect(reject);
          final viewport = tester.getRect(secondary);
          expect(target.height, greaterThanOrEqualTo(48));
          expect(viewport.contains(target.topLeft), isTrue);
          expect(
            viewport.contains(target.bottomRight - const Offset(.01, .01)),
            isTrue,
          );
          expect(reject.hitTestable(), findsOneWidget);
          expect(tester.widget<FilledButton>(reject).onPressed, isNotNull);
          expect(
            tester.widget<SingleChildScrollView>(secondary).primary,
            isFalse,
          );
          await tester.ensureVisible(publish);
          await tester.pumpAndSettle();
          expect(publish.hitTestable(), findsOneWidget);
          expect(harness.repository.promoteCalls, isEmpty);
          expect(tester.takeException(), isNull);
        },
        disposeOwners: () => harness.dispose(),
      );
    }
  }
}
