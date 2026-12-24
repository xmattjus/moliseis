import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/ui/core/ui/app_bottom_sheet_title.dart';
import 'package:moliseis/ui/event/view_models/event_view_model.dart';
import 'package:moliseis/ui/event/widgets/components/events_modal.dart';

import '../../../support/command_test_support.dart';
import '../../../support/compact_content_harness.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/typography_measurement_harness.dart';

void main() {
  setUpAll(loadTypographyMeasurementFont);

  for (final width in <double>[320, 390, 600]) {
    for (final scale in <double>[1, 1.5, 2]) {
      testOwnerUI('events sheet shows the whole date: ${width}dp, ${scale}x', (
        tester,
      ) async {
        final viewModel = EventViewModel(
          repository: FakeEventRepository(),
          nowUtc: () => DateTime.utc(2026, 9, 28, 10),
        );
        addTearDown(viewModel.dispose);
        await pumpCompactContent(
          tester,
          EventsModal(
            localizedMonths: List.filled(12, 'settembre'),
            selectedDate: EventCalendarDate(2026, 9, 28),
            viewModel: viewModel,
          ),
          size: Size(width, 800),
          scale: scale,
        );
        expectFullyVisible(
          tester,
          find.text('Eventi di oggi 28 settembre'),
          Rect.fromLTWH(16, 0, width - 32, 800),
        );
      });

      testWidgets('long title keeps its action reachable: '
          '${width}dp, ${scale}x', (tester) async {
        const title = 'Previsioni meteo per San Martino in Pensilis';
        var closed = 0;
        await pumpCompactContent(
          tester,
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              AppBottomSheetTitle(title: title, onClose: () => closed++),
            ],
          ),
          size: Size(width, 800),
          scale: scale,
        );
        final button = find.byTooltip('Chiudi');
        expectFullyVisible(
          tester,
          find.text(title),
          Rect.fromLTRB(16, 0, tester.getRect(button).left, 800),
        );
        await tester.tap(button);
        expect(closed, 1);
      });
    }
  }
}
