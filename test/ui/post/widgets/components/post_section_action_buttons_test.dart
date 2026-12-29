import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/core/ui/horizontal_button_list.dart';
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
