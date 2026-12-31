import 'dart:ui' show Tristate;

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_decision_area.dart';

import '../../../../support/typography_harness.dart';
import '../../../../support/typography_measurement_harness.dart';

void main() {
  setUpAll(loadTypographyMeasurementFont);
  for (final scale in [1.0, 2.0]) {
    for (final expanded in [false, true]) {
      testWidgets('complete secondary target survives '
          '${expanded ? 'expanded' : 'compact'} constraints at scale $scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(expanded ? 1200 : 320, 500);
        tester.view.viewInsets = const FakeViewPadding(bottom: 100);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetViewInsets);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final semantics = tester.ensureSemantics();
        try {
          var published = 0;
          var rejected = 0;
          await tester.pumpWidget(
            typographyHarness(
              child: Scaffold(
                body: LayoutBuilder(
                  builder: (context, constraints) => Column(
                    children: [
                      const Expanded(
                        child: SingleChildScrollView(
                          primary: false,
                          child: Text('Contenuto lungo da verificare'),
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: expanded ? 360 * scale : 320,
                          maxHeight: constraints.maxHeight - 48,
                        ),
                        child: AdminSubmissionDecisionArea(
                          expanded: expanded,
                          primaryAction: FilledButton(
                            onPressed: () => published++,
                            child: const Text('Pubblica come evento'),
                          ),
                          secondaryActions: [
                            FilledButton.tonal(
                              onPressed: () => rejected++,
                              child: const Text('Rifiuta'),
                            ),
                            for (var index = 0; index < 8; index++)
                              TextButton(
                                onPressed: () {},
                                child: Text('Azione secondaria $index'),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final primary = find.widgetWithText(
            FilledButton,
            'Pubblica come evento',
          );
          expect(primary.hitTestable(), findsOneWidget);
          expect(find.text('Pubblica come evento'), findsOneWidget);
          final toggle = find.byKey(const ValueKey('admin_secondary_toggle'));
          final initialNode = tester.getSemantics(toggle);
          expect(initialNode.label, 'Altre azioni');
          expect(initialNode.flagsCollection.isButton, isTrue);
          expect(initialNode.flagsCollection.isExpanded, isNot(Tristate.none));
          expect(
            initialNode.flagsCollection.isExpanded,
            expanded ? Tristate.isTrue : Tristate.isFalse,
          );
          if (!expanded) {
            await tester.tap(find.text('Altre azioni'));
            await tester.pumpAndSettle();
          }
          final expandedNode = tester.getSemantics(toggle);
          expect(expandedNode.label, 'Altre azioni');
          expect(expandedNode.flagsCollection.isButton, isTrue);
          expect(expandedNode.flagsCollection.isExpanded, isNot(Tristate.none));
          expect(expandedNode.flagsCollection.isExpanded, Tristate.isTrue);
          expect(primary.hitTestable(), findsOneWidget);
          final secondaryViewport = find.byKey(
            const ValueKey('admin_decision_secondary_scroll'),
          );
          final secondary = find.widgetWithText(FilledButton, 'Rifiuta');
          final viewport = tester.getRect(secondaryViewport);
          final target = tester.getRect(secondary);
          expect(target.height, greaterThanOrEqualTo(48));
          expect(viewport.contains(target.topLeft), isTrue);
          expect(
            viewport.contains(target.bottomRight - const Offset(.01, .01)),
            isTrue,
          );
          expect(secondary.hitTestable(), findsOneWidget);
          expect(find.bySemanticsLabel('Rifiuta'), findsOneWidget);
          expect(
            tester.widget<SingleChildScrollView>(secondaryViewport).primary,
            isFalse,
          );
          expect(published, 0);
          expect(rejected, 0);
          await tester.tap(secondary);
          await tester.pumpAndSettle();
          expect(rejected, 1);
          expect(tester.takeException(), isNull);
        } finally {
          semantics.dispose();
        }
      });
    }
  }

  testWidgets('mobile primary scrolling and panel scrolling stay independent', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(600, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final primary = ScrollController();
      final backFocus = FocusNode();
      final panelFocus = FocusNode();
      addTearDown(primary.dispose);
      addTearDown(backFocus.dispose);
      addTearDown(panelFocus.dispose);
      await tester.pumpWidget(
        typographyHarness(
          child: PrimaryScrollController(
            controller: primary,
            child: Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  focusNode: backFocus,
                  onPressed: () {},
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
              body: Column(
                children: [
                  Expanded(
                    child: CustomScrollView(
                      key: const ValueKey('main_content'),
                      slivers: [
                        SliverList.list(
                          children: [
                            for (var index = 0; index < 50; index++)
                              SizedBox(
                                height: 48,
                                child: Text('Contenuto $index'),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 300,
                    child: AdminSubmissionDecisionArea(
                      expanded: true,
                      primaryAction: FilledButton(
                        onPressed: () {},
                        child: const Text('Salva modifiche'),
                      ),
                      secondaryActions: [
                        for (var index = 0; index < 20; index++)
                          TextButton(
                            focusNode: index == 0 ? panelFocus : null,
                            onPressed: () {},
                            child: Text('Azione $index'),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(primary.positions, hasLength(1));
      final panel = find.byKey(
        const ValueKey('admin_decision_secondary_scroll'),
      );
      final panelScrollable = tester.state<ScrollableState>(
        find.descendant(of: panel, matching: find.byType(Scrollable)).first,
      );
      expect(panelScrollable.position, isNot(same(primary.position)));
      backFocus.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      final bodyAfterDown = primary.offset;
      expect(bodyAfterDown, greaterThan(0));
      expect(panelScrollable.position.pixels, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(primary.offset, lessThan(bodyAfterDown));
      panelFocus.requestFocus();
      await tester.pumpAndSettle();
      final bodyBeforePanelScroll = primary.offset;
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(panelScrollable.position.pixels, greaterThan(0));
      expect(primary.offset, bodyBeforePanelScroll);
      await tester.drag(panel, const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(primary.offset, bodyBeforePanelScroll);
      expect(find.text('Salva modifiche').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
