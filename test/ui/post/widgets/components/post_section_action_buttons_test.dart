import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/core/ui/horizontal_button_list.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/ui/post/widgets/components/post_section_action_buttons.dart';

import '../../../../support/compact_content_harness.dart';
import '../../../../support/favourite_button_harness.dart';
import '../../../../support/fixtures.dart';
import '../../../../support/typography_measurement_harness.dart';

void main() {
  setUpAll(loadTypographyMeasurementFont);

  for (final scale in [1.0, 2.0]) {
    testWidgets('the Post row and its painted buttons keep their height: '
        '${scale}x', (tester) async {
      await pumpCompactContent(
        tester,
        CustomScrollView(
          slivers: [
            PostSectionActionButtons(
              content: makePlace(),
              onCategoryPressed: () {},
            ),
          ],
        ),
        size: const Size(800, 600),
        scale: scale,
      );

      final row = tester.getRect(find.byType(HorizontalButtonList));
      expect(row.height, 72);
      final buttons = find.bySubtype<ButtonStyleButton>();
      expect(buttons, findsNWidgets(3));
      for (var index = 0; index < 3; index++) {
        final painted = tester.getRect(
          find.byWidget(buttonMaterial(tester, buttons.at(index))),
        );
        expect((painted.top, painted.bottom), (row.top + 16, row.bottom - 16));
      }
    });
  }

  for (final scale in [1.0, 2.0]) {
    testWidgets('the whole labelled target works on the Post row: ${scale}x', (
      tester,
    ) async {
      await pumpCompactContent(
        tester,
        CustomScrollView(
          slivers: [PostSectionActionButtons(content: makePlace())],
        ),
        size: const Size(800, 600),
        scale: scale,
      );
      final button = find.descendant(
        of: find.byType(FavouriteButton),
        matching: find.bySubtype<OutlinedButton>(),
      );
      final target = tester.getRect(button);
      expect(target.width, greaterThanOrEqualTo(48));
      expect(target.height, 48);

      expect(find.text('Salva'), findsOneWidget);
      for (final (edge, label) in [
        (target.topCenter + const Offset(0, 1), 'Rimuovi'),
        (target.bottomCenter - const Offset(0, 1), 'Salva'),
      ]) {
        await tester.tapAt(edge);
        await tester.pumpAndSettle();
        final text = find.text(label);
        expect(text, findsOneWidget, reason: 'tap at $edge');
        expectFullyVisible(
          tester,
          text,
          tester.getRect(find.byWidget(buttonMaterial(tester, button))),
        );
        expect(
          glyphRects(tester, text).map((word) => word.top).toSet(),
          hasLength(1),
        );
      }
    });
  }

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('keyboard focus rings the action on the Post row: '
          '${brightness.name}, ${scale}x', (tester) async {
        await pumpCompactContent(
          tester,
          CustomScrollView(
            slivers: [
              PostSectionActionButtons(
                content: makePlace(),
                onCategoryPressed: () {},
              ),
            ],
          ),
          size: const Size(800, 600),
          scale: scale,
          brightness: brightness,
        );
        final button = find.descendant(
          of: find.byType(FavouriteButton),
          matching: find.bySubtype<OutlinedButton>(),
        );
        final row = tester.getRect(find.byType(HorizontalButtonList));
        final area = focusRingArea(tester, button);
        final unfocused = await paintedArea(tester, area);
        await focusWithKeyboard(tester, button);
        await expectFocusRing(
          tester,
          button,
          FavouriteLook.labelled,
          saved: false,
          unfocused: unfocused,
        );
        expect(focusRingArea(tester, button), area);
        expect(tester.getRect(find.byType(HorizontalButtonList)), row);
      });
    }
  }

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('no ring on the Post row is cut by the screen: ${scale}x', (
      tester,
    ) async {
      final button = find.descendant(
        of: find.byType(FavouriteButton),
        matching: find.bySubtype<OutlinedButton>(),
      );
      // Long and short categories move the action along the row; the space
      // above moves the row across the bottom of the screen.
      for (final width in [320.0, 360.0]) {
        for (final (category, above) in [
          for (final category in ContentCategory.values) (category, 0.0),
          for (var above = 520.0; above <= 592; above += 8)
            (ContentCategory.values.first, above),
        ]) {
          await pumpCompactContent(
            tester,
            CustomScrollView(
              key: UniqueKey(),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: above)),
                PostSectionActionButtons(
                  content: makePlace(category: category),
                  onCategoryPressed: () {},
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 900)),
              ],
            ),
            size: Size(width, 600),
            scale: scale,
          );
          await focusWithKeyboard(tester, button);
          await tester.pumpAndSettle();
          await expectFocusRing(
            tester,
            button,
            FavouriteLook.labelled,
            saved: false,
          );
          await moveKeyboardFocus(tester);
          await moveKeyboardFocus(tester, back: true);
          await expectFocusRing(
            tester,
            button,
            FavouriteLook.labelled,
            saved: false,
          );
        }
      }
    });
  }

  testWidgets('a row without padding is as high as its painted buttons', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: HorizontalButtonList(
            items: [
              ElevatedButton(onPressed: () {}, child: const Text('Condividi')),
            ],
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byType(HorizontalButtonList)).height, 40);
    final button = find.byType(ElevatedButton);
    expect(
      tester.getSize(find.byWidget(buttonMaterial(tester, button))).height,
      40,
    );
  });
}
