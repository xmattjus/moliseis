import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/media.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/ui/content/content_base_list_item.dart';
import 'package:moliseis/ui/core/ui/content/content_sliver_grid.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/ui/search/widgets/components/search_anchor_suggestion_list.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';

import '../../../../support/command_test_support.dart';
import '../../../../support/fake_cache_manager.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/fixtures.dart';

const _longName =
    'Festa patronale di San Giorgio Martire con processione e fuochi';
const _longCity = 'San Martino in Pensilis';

final _media = <Media>[
  Media(
    remoteId: 1,
    url: 'https://example.com/image.jpg',
    width: 100,
    height: 100,
    createdAt: DateTime.utc(2026),
    modifiedAt: DateTime.utc(2026),
    areaName: '',
    cityName: '',
  ),
];

Map<String, ContentBase> _contents({required bool withImage}) {
  final media = withImage ? _media : const <Media>[];
  final city = testCity(name: _longCity);
  return {
    'place long name/city': makePlace(
      name: _longName,
      city: city,
      media: media,
    ),
    'event single day + time': makeEvent(
      name: _longName,
      city: city,
      startDate: DateTime.utc(2026, 8, 15, 18, 30),
      media: media,
    ),
    'event multi-year range': makeEvent(
      name: _longName,
      city: city,
      startDate: DateTime.utc(2026, 12, 28, 9),
      endDate: DateTime.utc(2027, 1, 3, 9),
      media: media,
    ),
  };
}

void main() {
  final cacheManager = FakeCacheManager();

  setUpAll(() => initializeDateFormatting('it'));

  tearDownAll(cacheManager.dispose);

  Future<List<FlutterErrorDetails>> pumpApp(
    WidgetTester tester,
    Widget body, {
    required double width,
    required double scale,
  }) async {
    tester.view
      ..physicalSize = Size(width, 844)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    final favouriteViewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: FakeEventRepository(),
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(favouriteViewModel.dispose);

    final errors = <FlutterErrorDetails>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = errors.add;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<FavouriteViewModel>.value(
            value: favouriteViewModel,
          ),
          Provider<CacheManager>.value(value: cacheManager),
          Provider<Logger?>.value(value: null),
        ],
        child: MaterialApp(
          locale: const Locale('it'),
          home: Scaffold(body: body),
        ),
      ),
    );
    // Restored before any expect() so the test binding stays consistent.
    FlutterError.onError = previousOnError;
    // Settles the ViewModel's initial load so no command timers stay pending.
    await pumpCommandTurns(tester);
    return errors;
  }

  void expectImageConstraints(WidgetTester tester, Finder item) {
    final image = find.descendant(
      of: item,
      matching: find.byType(AppNetworkImage),
    );
    final itemRect = tester.getRect(item);
    final imageRect = tester.getRect(image);
    expect(imageRect.size, const Size(72, 72));
    expect(imageRect.left, itemRect.left + 16);
    expect(imageRect.center.dy, moreOrLessEquals(itemRect.center.dy));
  }

  // 600 dp is the first non-compact width: the grid switches to cards there.
  for (final width in <double>[320, 390]) {
    for (final scale in <double>[1, 1.5, 2]) {
      for (final withImage in [false, true]) {
        for (final MapEntry(key: label, value: content) in _contents(
          withImage: withImage,
        ).entries) {
          testWidgets('compact list item fits its content: '
              '${width}dp, ${scale}x, $label, image=$withImage', (
            tester,
          ) async {
            var pressed = 0;
            final errors = await pumpApp(
              tester,
              CustomScrollView(
                slivers: <Widget>[
                  ContentSliverGrid(<ContentBase>[
                    content,
                  ], onPressed: (_) => pressed++),
                ],
              ),
              width: width,
              scale: scale,
            );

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
            // The ordinary layout keeps the previous 96 dp list height.
            expect(itemRect.height, greaterThanOrEqualTo(96));
            if (scale == 1 && date.evaluate().isEmpty) {
              expect(itemRect.height, 96);
            }
            if (date.evaluate().isNotEmpty) {
              final dateRect = tester.getRect(date);
              expect(
                itemRect.contains(dateRect.bottomRight - const Offset(1, 1)),
                isTrue,
                reason: 'event date clipped by the list item',
              );
            }
            expect(
              itemRect.contains(tester.getRect(favourite).center),
              isTrue,
              reason: 'favourite button outside the list item',
            );
            if (withImage) expectImageConstraints(tester, item);

            await tester.tap(find.text(_longName));
            expect(pressed, 1);
          });
        }
      }
    }
  }

  testWidgets('compact list item grows when the text scale changes', (
    tester,
  ) async {
    final event = _contents(withImage: true)['event multi-year range']!;
    final errors = await pumpApp(
      tester,
      CustomScrollView(
        slivers: <Widget>[
          ContentSliverGrid([event], onPressed: (_) {}),
        ],
      ),
      width: 390,
      scale: 1,
    );
    final item = find.byType(ContentBaseListItem);
    final initialHeight = tester.getSize(item).height;

    tester.platformDispatcher.textScaleFactorTestValue = 2;
    await tester.pump();

    expect(errors, isEmpty);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(item).height, greaterThan(initialHeight));
    expectImageConstraints(tester, item);
  });

  for (final scale in <double>[1, 2]) {
    for (final MapEntry(key: label, value: content) in _contents(
      withImage: true,
    ).entries) {
      testWidgets('search quick result fits its content: ${scale}x, $label', (
        tester,
      ) async {
        final errors = await pumpApp(
          tester,
          SingleChildScrollView(
            child: SearchAnchorSuggestionList(
              suggestions: <ContentBase>[content],
              onSuggestionPressed: (_) {},
            ),
          ),
          width: 390,
          scale: scale,
        );
        final item = find.byType(ContentBaseListItem);

        expect(errors, isEmpty);
        final height = tester.getSize(item).height;
        if (find.byType(EventFormattedDateTime).evaluate().isNotEmpty) {
          expect(height, greaterThanOrEqualTo(96));
        } else if (scale == 1) {
          // Unchanged baseline height for an item without an event date.
          expect(height, 88);
        }
        expectImageConstraints(tester, item);
      });
    }
  }
}
