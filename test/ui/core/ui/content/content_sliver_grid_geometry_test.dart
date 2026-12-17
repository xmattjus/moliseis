import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/ui/content/content_base_list_item.dart';
import 'package:moliseis/ui/core/ui/content/content_sliver_grid.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:provider/provider.dart';

import '../../../../support/fake_repositories.dart';
import '../../../../support/fixtures.dart';

const _longName =
    'Festa patronale di San Giorgio Martire con processione e fuochi';
const _longCity = 'San Martino in Pensilis';

final Map<String, ContentBase> _contents = {
  'place long name/city': makePlace(
    name: _longName,
    city: testCity(name: _longCity),
  ),
  'event single day + time': makeEvent(
    name: _longName,
    city: testCity(name: _longCity),
    startDate: DateTime.utc(2026, 8, 15, 18, 30),
  ),
  'event multi-year range': makeEvent(
    name: _longName,
    city: testCity(name: _longCity),
    startDate: DateTime.utc(2026, 12, 28, 9),
    endDate: DateTime.utc(2027, 1, 3, 9),
  ),
};

void main() {
  late FavouriteViewModel favouriteViewModel;

  setUpAll(() async {
    await initializeDateFormatting('it');

    favouriteViewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: FakeEventRepository(),
        placeRepository: FakePlaceRepository(),
      ),
    );
  });

  // 600 dp is the first non-compact width: the grid switches to cards there.
  for (final width in <double>[320, 390]) {
    for (final scale in <double>[1, 1.5, 2]) {
      for (final MapEntry(key: label, value: content) in _contents.entries) {
        testWidgets(
          'compact list item fits its content: ${width}dp, ${scale}x, $label',
          (tester) async {
            tester.view
              ..physicalSize = Size(width, 844)
              ..devicePixelRatio = 1;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(tester.platformDispatcher.clearAllTestValues);

            final errors = <FlutterErrorDetails>[];
            final previousOnError = FlutterError.onError;
            FlutterError.onError = errors.add;

            var pressed = 0;
            await tester.pumpWidget(
              ChangeNotifierProvider<FavouriteViewModel>.value(
                value: favouriteViewModel,
                child: MaterialApp(
                  locale: const Locale('it'),
                  home: Scaffold(
                    body: CustomScrollView(
                      slivers: <Widget>[
                        ContentSliverGrid(<ContentBase>[
                          content,
                        ], onPressed: (_) => pressed++),
                      ],
                    ),
                  ),
                ),
              ),
            );
            FlutterError.onError = previousOnError;

            final item = find.byType(ContentBaseListItem);
            final itemRect = tester.getRect(item);
            final favourite = find.descendant(
              of: item,
              matching: find.byType(FavouriteButton),
            );
            final date = find.byType(EventFormattedDateTime);

            printOnFailure(
              'item=$itemRect '
              'favourite=${tester.getRect(favourite)} '
              'date=${date.evaluate().isEmpty ? '-' : tester.getRect(date)} '
              'errors=${errors.map((e) => e.exceptionAsString()).toList()}',
            );

            expect(errors, isEmpty, reason: 'layout exceptions');
            if (date.evaluate().isNotEmpty) {
              expect(
                itemRect.contains(tester.getRect(date).bottomRight),
                isTrue,
                reason: 'event date clipped by the list item',
              );
            }
            expect(
              itemRect.contains(tester.getRect(favourite).center),
              isTrue,
              reason: 'favourite button outside the list item',
            );

            await tester.tap(find.text(_longName));
            expect(pressed, 1);
          },
        );
      }
    }
  }
}
