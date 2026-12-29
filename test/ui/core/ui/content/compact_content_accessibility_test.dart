import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/city.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/models/media.dart';
import 'package:moliseis/ui/core/themes/app_colors_theme_extension.dart';
import 'package:moliseis/ui/core/ui/cards/card_base.dart';
import 'package:moliseis/ui/core/ui/content/content_base_card_grid_item.dart';
import 'package:moliseis/ui/core/ui/content/content_name_and_city.dart';
import 'package:moliseis/ui/core/ui/content/content_sliver_grid.dart';
import 'package:moliseis/ui/core/ui/content/nearby_content_horizontal_list.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/ui/core/ui/media/image_error_placeholder.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/ui/explore/view_models/suggestion_view_model.dart';
import 'package:moliseis/ui/explore/widgets/suggestion_horizontal_list_view.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/ui/post/widgets/components/post_section_header.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/compact_content_harness.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/favourite_button_harness.dart';
import '../../../../support/fixtures.dart';
import '../../../../support/image_decode_support.dart';
import '../../../../support/mock_logger.dart';
import '../../../../support/network_image_harness.dart';
import '../../../../support/test_image_files.dart';
import '../../../../support/typography_measurement_harness.dart';
import '../../../../support/weather_harness.dart';

const _longName =
    'Festa patronale di San Giorgio Martire con processione e fuochi';
const _longCity = 'San Martino in Pensilis';
const _scales = <double>[1, 1.5, 2];
const _portrait = [Size(320, 568), Size(390, 844), Size(600, 960)];

final City _city = testCity(name: _longCity);

final _cardContents = <String, ContentBase>{
  'ordinary place': makePlace(
    name: 'Castello',
    city: testCity(name: 'Termoli'),
    media: compactContentMedia,
  ),
  'long place': makePlace(
    name: _longName,
    city: _city,
    media: compactContentMedia,
  ),
  'event with time': makeEvent(
    name: _longName,
    city: _city,
    startDate: DateTime.utc(2026, 9, 28, 18, 30),
    media: compactContentMedia,
  ),
  'event across years': makeEvent(
    name: _longName,
    city: _city,
    startDate: DateTime.utc(2026, 12, 28, 9),
    endDate: DateTime.utc(2027, 1, 3, 9),
    media: compactContentMedia,
  ),
};

Widget _grid(
  List<ContentBase> items, {
  void Function(ContentBase)? onPressed,
}) => CustomScrollView(
  slivers: [ContentSliverGrid(items, onPressed: onPressed ?? (_) {})],
);

Widget _nearby(
  List<ContentBase> items, {
  void Function(ContentBase)? onPressed,
  Object? error,
}) => ListView(
  children: [
    NearbyContentHorizontalList(
      loadListenable: const AlwaysStoppedAnimation(0),
      loadKey: 0,
      onLoad: () {},
      readState: () => (pending: false, items: items, error: error),
      onPressed: onPressed ?? (_) {},
      onRetry: error == null ? null : () {},
    ),
  ],
);

Widget _carousel(ContentBase content) {
  final viewModel = SuggestionViewModel(
    placeRepository: FakePlaceRepository(
      getSuggestedPlacesResult: Result.success([
        makePlace(name: content.name, city: content.city, media: content.media),
      ]),
    ),
  );
  addTearDown(viewModel.dispose);
  return CustomScrollView(
    slivers: [SuggestiondHorizontalListView(viewModel: viewModel)],
  );
}

/// Checks a card's text, controls and actions against its painted bounds.
Future<void> _expectReadableCard(
  WidgetTester tester,
  ContentBase content,
  int Function() presses,
) async {
  expect(tester.takeException(), isNull);
  final card = tester.getRect(find.byType(ContentBaseCardGridItem));
  final name = find.text(content.name);
  final city = find.text(content.city!.name);
  final favourite = find.byType(FavouriteButton);
  final chip = find
      .ancestor(
        of: find.byType(EventFormattedDateTime),
        matching: find.byType(DecoratedBox),
      )
      .first;

  expectFullyVisible(tester, city, card);
  if (content is Event) {
    expect(card.expandToInclude(tester.getRect(chip)), card);
    for (final label
        in find
            .descendant(of: chip, matching: find.byType(Text))
            .evaluate()
            .toList()) {
      if ((label.widget as Text).data == null) continue;
      expectFullyVisible(tester, find.byWidget(label.widget), card);
    }
  }
  expect(card.expandToInclude(tester.getRect(favourite)), card);
  expectNoOverlap({
    'name': tester.getRect(name),
    'city': tester.getRect(city),
    'favourite': tester.getRect(favourite),
    if (content is Event) 'date': tester.getRect(chip),
  });

  await tester.tapAt(tester.getCenter(name));
  expect(presses(), 1);
  await tester.tap(favourite);
  await tester.pumpAndSettle();
  expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
  expect(presses(), 1, reason: 'favourite must not open the content');
}

/// Expects the favourite control and event date to be painted without filters.
void _expectNoBackdropFilter() {
  final filter = find.byType(BackdropFilter);
  for (final control in [
    find.byType(FavouriteButton),
    find.byType(EventFormattedDateTime),
  ]) {
    expect(find.descendant(of: control, matching: filter), findsNothing);
    expect(find.ancestor(of: control, matching: filter), findsNothing);
  }
}

void main() {
  setUpAll(() async {
    await initializeDateFormatting('it');
    await loadTypographyMeasurementFont();
  });

  for (final scale in _scales) {
    for (final MapEntry(key: label, value: content) in _cardContents.entries) {
      // Below 600 dp the grid is a list; its rows have their own test.
      testWidgets('grid card stays readable: 600dp, ${scale}x, $label', (
        tester,
      ) async {
        var presses = 0;
        await pumpCompactContent(
          tester,
          _grid([content], onPressed: (_) => presses++),
          size: _portrait.last,
          scale: scale,
        );
        if (scale == 1) {
          expect(
            tester.getSize(find.byType(ContentBaseCardGridItem)).height,
            kGridViewCardHeight,
          );
        }
        await _expectReadableCard(tester, content, () => presses);
      });

      for (final size in _portrait) {
        testWidgets(
          'nearby card stays readable: ${size.width}dp, ${scale}x, $label',
          (tester) async {
            var presses = 0;
            await pumpCompactContent(
              tester,
              _nearby([content], onPressed: (_) => presses++),
              size: size,
              scale: scale,
            );
            expect(
              tester.getSize(find.byType(ContentBaseCardGridItem)).width,
              kGridViewCardWidth,
            );
            await _expectReadableCard(tester, content, () => presses);
          },
        );
      }
    }

    testWidgets('nearby card keeps its height above a load error: ${scale}x', (
      tester,
    ) async {
      final content = _cardContents['event across years']!;
      var presses = 0;
      await pumpCompactContent(
        tester,
        _nearby(
          [content],
          onPressed: (_) => presses++,
          error: StateError('failure'),
        ),
        size: const Size(320, 800),
        scale: scale,
      );
      expect(
        tester.getRect(find.text('Riprova')).top,
        greaterThan(
          tester.getRect(find.byType(ContentBaseCardGridItem)).bottom,
        ),
      );
      await _expectReadableCard(tester, content, () => presses);
    });

    // Expanded windows show these grids in a 360 dp pane, and a medium window
    // just above 600 dp fits a third, narrower column at 1x.
    for (final (window, pane) in [(900.0, 360.0), (626.0, 626.0)]) {
      testWidgets('narrow columns do not collide: ${pane}dp, ${scale}x', (
        tester,
      ) async {
        await pumpCompactContent(
          tester,
          Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: pane,
              child: _grid([_cardContents['event across years']!]),
            ),
          ),
          size: Size(window, 960),
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final date = find.byType(EventFormattedDateTime);
        final card = tester.getRect(find.byType(ContentBaseCardGridItem));
        expectFullyVisible(
          tester,
          find.descendant(of: date, matching: find.byType(Text)),
          card,
        );
        expectNoOverlap({
          'name': tester.getRect(find.text(_longName)),
          'city': tester.getRect(find.text(_longCity)),
          'favourite': tester.getRect(find.byType(FavouriteButton)),
          'date': tester.getRect(date),
        });
      });
    }

    // In landscape the carousel is only 167 dp tall, or 136 dp on the smallest
    // phones, where even single lines reach the height of the favourite button.
    for (final size in [
      ..._portrait,
      const Size(844, 390),
      const Size(640, 360),
      const Size(568, 320),
    ]) {
      testWidgets('carousel stays readable: $size, ${scale}x', (tester) async {
        await pumpCompactContent(
          tester,
          _carousel(_cardContents['long place']!),
          size: size,
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final viewport = tester.getRect(find.byType(ListView));
        expect(viewport.height, moreOrLessEquals(size.height * .45 - 8));
        final name = tester.getRect(find.text(_longName));
        final city = tester.getRect(find.text(_longCity));
        final favourite = find.byType(FavouriteButton);
        expectNoOverlap({
          'name': name,
          'city': city,
          'favourite': tester.getRect(favourite),
        });
        expect(viewport.expandToInclude(city), viewport);
        if (size.height > size.width) {
          expectFullyVisible(tester, find.text(_longCity), viewport);
        }
        await tester.tap(favourite);
        await tester.pumpAndSettle();
        expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
      });
    }
  }

  testWidgets(
    'ordinary text keeps one-line names, enlarged text gains a line',
    (tester) async {
      final mediaQuery = await pumpCompactContent(
        tester,
        _grid([_cardContents['long place']!]),
        size: _portrait.last,
      );
      expect(tester.getSize(find.text(_longName)).height, 24);
      // Focus and element state survive a live text-size change.
      final focus = Focus.of(
        tester.element(
          find.descendant(
            of: find.byType(FavouriteButton),
            matching: find.byType(Icon),
          ),
        ),
      )..requestFocus();
      await tester.pump();

      mediaQuery.value = mediaQuery.value.copyWith(
        textScaler: const TextScaler.linear(2),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.text(_longName)).height, 96);
      expect(focus.hasFocus, isTrue);
    },
  );

  group('actions announce what they do', () {
    final event = _cardContents['event with time']!;
    for (final MapEntry(key: surface, value: (home, size)) in {
      'grid card': (_grid([event]), _portrait.last),
      'list row': (_grid([event]), _portrait.first),
      'nearby card': (_nearby([event]), _portrait.first),
      'carousel': (null, _portrait.first),
    }.entries) {
      testWidgets(surface, (tester) async {
        final semantics = tester.ensureSemantics();
        await pumpCompactContent(tester, home ?? _carousel(event), size: size);

        final open = find.semantics.byPredicate(
          (node) =>
              !node.isMergedIntoParent &&
              node.getSemanticsData().label.contains(_longName),
        );
        expect(open, isSemantics(tooltip: '', hasTapAction: true));
        expect(
          open.evaluate().single.getSemanticsData().label,
          contains(_longCity),
        );
        SemanticsFinder favourite(String tooltip) => find.semantics.byPredicate(
          (node) =>
              !node.isMergedIntoParent &&
              node.getSemanticsData().tooltip == tooltip,
        );
        expect(
          favourite('Salva nei preferiti'),
          isSemantics(
            isButton: true,
            hasTapAction: true,
            hasSelectedState: true,
            isSelected: false,
          ),
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        await tester.tap(find.byType(FavouriteButton));
        await tester.pumpAndSettle();
        expect(
          favourite('Rimuovi dai preferiti'),
          isSemantics(isButton: true, hasTapAction: true, isSelected: true),
        );
        expect(open, isSemantics(tooltip: '', hasTapAction: true));
        semantics.dispose();
      });
    }
  });

  group('the whole favourite target works without opening the content', () {
    for (final media in [compactContentMedia, const <Media>[]]) {
      final place = makePlace(name: 'Castello', city: _city, media: media);
      final event = makeEvent(name: 'Concerto', city: _city, media: media);
      for (final (surface, content, size) in [
        ('list row', place, _portrait.first),
        ('list row', event, _portrait.first),
        ('grid card', place, _portrait.last),
        ('grid card', event, _portrait.last),
        ('nearby card', place, _portrait.first),
        ('nearby card', event, _portrait.first),
        ('carousel', place, _portrait.first),
      ]) {
        testWidgets('$surface, ${content.name}, media=${media.length}', (
          tester,
        ) async {
          var presses = 0;
          await pumpCompactContent(tester, switch (surface) {
            'nearby card' => _nearby([content], onPressed: (_) => presses++),
            'carousel' => _carousel(content),
            _ => _grid([content], onPressed: (_) => presses++),
          }, size: size);

          final target = tester.getRect(find.byType(FavouriteButton));
          expect(target.width, greaterThanOrEqualTo(48));
          expect(target.height, greaterThanOrEqualTo(48));
          if (surface != 'list row') {
            final surfaceRect = tester.getRect(
              surface == 'carousel'
                  ? find
                        .ancestor(
                          of: find.byType(FavouriteButton),
                          matching: find.byType(ClipRRect),
                        )
                        .last
                  : find.byType(CardBase),
            );
            expect(
              target,
              surfaceRect.topRight + const Offset(-56, 8) & const Size(48, 48),
            );
          }

          var saved = false;
          for (final edge in [
            target.centerLeft + const Offset(1, 0),
            target.topCenter + const Offset(0, 1),
            target.centerRight - const Offset(1, 0),
            target.bottomCenter - const Offset(0, 1),
          ]) {
            await tester.tapAt(edge);
            await tester.pumpAndSettle();
            saved = !saved;
            expect(
              find.byTooltip(
                saved ? 'Rimuovi dai preferiti' : 'Salva nei preferiti',
              ),
              findsOneWidget,
              reason: 'tap at $edge',
            );
            _expectNoBackdropFilter();
            if (surface != 'list row') {
              expect(
                paintedCornerRadius(tester, find.byType(FavouriteButton)),
                moreOrLessEquals(surface == 'carousel' ? 20 : 4, epsilon: 0.1),
              );
            }
          }
          expect(presses, 0);
          // The carousel opens through a router, which is absent here.
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  for (final brightness in Brightness.values) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('keyboard focus rings the favourite of a list row: '
          '${brightness.name}, ${scale}x', (tester) async {
        await pumpCompactContent(
          tester,
          _grid([_cardContents['long place']!]),
          size: _portrait.first,
          scale: scale,
          brightness: brightness,
        );
        final button = find.bySubtype<IconButton>();
        for (final saved in [false, true]) {
          expect(
            tester.widget<IconButton>(button).tooltip,
            saved ? 'Rimuovi dai preferiti' : 'Salva nei preferiti',
          );
          final unfocused = await paintedArea(
            tester,
            focusRingArea(tester, button),
          );
          await focusWithKeyboard(tester, button);
          await expectFocusRing(
            tester,
            button,
            FavouriteLook.list,
            saved: saved,
            unfocused: unfocused,
          );
          FocusManager.instance.primaryFocus!.unfocus();
          await tester.pump();
          await tester.tap(button);
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 10));
          await tester.pumpAndSettle();
        }
      });
    }
  }

  for (final (look, surface) in [
    (FavouriteLook.list, _grid),
    (FavouriteLook.overlay, _nearby),
  ]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('no ${look.name} ring is cut by the screen when focus moves '
          'forwards or backwards: ${scale}x', (tester) async {
        await pumpCompactContent(
          tester,
          surface([
            for (var id = 1; id <= 12; id++)
              makePlace(remoteId: id, name: 'Luogo $id'),
          ]),
          size: const Size(360, 600),
          scale: scale,
        );
        await focusWithKeyboard(tester, find.bySubtype<IconButton>().first);
        final visited = <int>[];
        for (final back in [false, true]) {
          // A content item and its favourite are two stops.
          for (var stop = 0; stop <= 22; stop++) {
            final focused = find.ancestor(
              of: find.byElementPredicate(
                (element) =>
                    element == FocusManager.instance.primaryFocus!.context,
              ),
              matching: find.byType(FavouriteButton),
            );
            if (focused.evaluate().isNotEmpty) {
              visited.add(
                tester.widget<FavouriteButton>(focused).content.remoteId,
              );
              await expectFocusRing(tester, focused, look, saved: false);
            }
            if (stop < 22) await moveKeyboardFocus(tester, back: back);
          }
        }
        expect(visited, [
          for (var id = 1; id <= 12; id++) id,
          for (var id = 12; id >= 1; id--) id,
        ]);
      });
    }
  }

  group('a busy favourite target stores nothing more', () {
    for (final surface in [
      'list row',
      'grid card',
      'nearby card',
      'carousel',
    ]) {
      testWidgets('on a $surface', (tester) async {
        final place = makePlace(name: 'Castello', city: _city);
        final pendingWrite = Completer<Result<void>>();
        final places = FakePlaceRepository(
          setFavouritePlaceHandler: (_, {required save}) => pendingWrite.future,
        );
        var presses = 0;
        await pumpCompactContent(
          tester,
          switch (surface) {
            'nearby card' => _nearby([place], onPressed: (_) => presses++),
            'carousel' => _carousel(place),
            _ => _grid([place], onPressed: (_) => presses++),
          },
          size: surface == 'grid card' ? _portrait.last : _portrait.first,
          placeRepository: places,
        );
        final target = tester.getRect(find.byType(FavouriteButton));
        final writes = [(id: place.remoteId, save: true)];

        await tester.tapAt(target.center);
        await tester.pump(const Duration(milliseconds: 300));
        expect(places.setFavouritePlaceCalls, writes);
        expect(presses, 0);

        for (final point in [
          target.center,
          target.centerLeft + const Offset(1, 0),
        ]) {
          await tester.tapAt(point);
          await tester.pump(const Duration(milliseconds: 300));
        }
        expect(places.setFavouritePlaceCalls, writes);
        expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
        expect(presses, 0);
        expect(
          tester.getSemantics(find.bySubtype<IconButton>()),
          isSemantics(
            tooltip: 'Rimuovi dai preferiti',
            hasEnabledState: true,
            isEnabled: false,
            hasTapAction: false,
          ),
        );
        // The carousel opens through a router, which is absent here.
        expect(tester.takeException(), isNull);

        pendingWrite.complete(const Result.success(null));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
        await tester.tapAt(target.center);
        await tester.pump();
        expect(places.setFavouritePlaceCalls, [
          ...writes,
          (id: place.remoteId, save: false),
        ]);
      });
    }
  });

  group('the favourite works on a photographic card', () {
    for (final (surface, isEvent) in [
      ('grid card', false),
      ('grid card', true),
      ('nearby card', false),
      ('nearby card', true),
      ('carousel', false),
    ]) {
      for (final (image, brightness) in [
        for (final image in [
          'loaded',
          'checked',
          'loading',
          'failed',
          'absent',
        ])
          for (final brightness in Brightness.values) (image, brightness),
      ]) {
        testWidgets('$surface, event=$isEvent, image $image, '
            '${brightness.name}', (tester) async {
          PaintingBinding.instance.imageCache
            ..clear()
            ..clearLiveImages();
          final images = ControlledImageCacheManager();
          addTearDown(images.dispose);
          final media = image == 'absent'
              ? const <Media>[]
              : compactContentMedia;
          final content = isEvent
              ? makeEvent(name: 'Concerto', city: _city, media: media)
              : makePlace(name: 'Castello', city: _city, media: media);
          await pumpCompactContent(
            tester,
            switch (surface) {
              'nearby card' => _nearby([content]),
              'carousel' => _carousel(content),
              _ => _grid([content]),
            },
            size: surface == 'grid card' ? _portrait.last : _portrait.first,
            brightness: brightness,
            cacheManager: images,
          );

          // Prove what is painted: a Media entry alone says nothing about it.
          switch (image) {
            case 'loaded' || 'checked':
              final checked = image == 'checked';
              final files = TestImageFiles.create();
              addTearDown(files.dispose);
              images.complete(
                0,
                files
                    .createSizedPng(64, 64, white: !checked, checked: checked)
                    .readAsBytesSync(),
              );
              await tester.pump();
              await tester.runAsync(() async {
                final frame = await decodeImage(
                  tester.widget<Image>(find.byType(Image)).image,
                );
                final pixels = await frame.image.toByteData();
                expect(
                  pixels!.buffer.asUint8List().toSet(),
                  checked ? {255, 0} : {255},
                );
                frame.dispose();
              });
              await tester.pumpAndSettle();
              expect(
                tester.widget<RawImage>(find.byType(RawImage)).image,
                isNotNull,
              );
            case 'loading':
              expect(images.requests, hasLength(1));
              expect(
                tester.widget<RawImage>(find.byType(RawImage)).image,
                isNull,
              );
            case 'failed':
              images.fail(0, Exception('unreachable'));
              await tester.pumpAndSettle();
              expect(find.byType(ImageErrorPlaceholder), findsOneWidget);
            case 'absent':
              expect(find.byType(AppNetworkImage), findsNothing);
              expect(images.requests, isEmpty);
          }

          final button = find.byType(FavouriteButton);
          expect(
            buttonMaterial(tester, button).color,
            AppColorsThemeExtension.imageScrim,
          );
          await expectContrast(
            tester,
            find.descendant(of: button, matching: find.byType(Icon)),
            heartColor(tester, button),
            ratio: 3,
          );
          if (isEvent) {
            final date = find.text('1 gennaio');
            expect(
              tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(of: date, matching: find.byType(DecoratedBox))
                        .first,
                  )
                  .decoration,
              BoxDecoration(
                color: AppColorsThemeExtension.imageScrim,
                borderRadius: BorderRadius.circular(4),
              ),
            );
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: date, matching: find.byType(RichText)),
            );
            await expectContrast(
              tester,
              date,
              paragraph.text.style!.color!,
              ratio: 4.5,
            );
          }

          // Every state layer at once, which is lightest over a white image.
          final area = focusRingArea(tester, button);
          final mouse = await tester.createGesture(
            kind: PointerDeviceKind.mouse,
          );
          for (final saved in [false, true]) {
            final unfocused = <Color Function(Offset)>[];
            for (final focused in [false, true]) {
              if (focused) await focusWithKeyboard(tester, button);
              for (final (index, enter) in [
                () async {},
                () => mouse.addPointer(location: area.center),
                () => mouse.down(area.center),
              ].indexed) {
                await enter();
                await tester.pump(const Duration(milliseconds: 150));
                await tester.pump(const Duration(milliseconds: 200));
                if (focused) {
                  await expectFocusRing(
                    tester,
                    button,
                    FavouriteLook.overlay,
                    saved: saved,
                    unfocused: unfocused[index],
                  );
                } else {
                  unfocused.add(await paintedArea(tester, area));
                }
              }
              await mouse.cancel();
              await mouse.removePointer();
              await tester.pump(const Duration(milliseconds: 300));
            }
            FocusManager.instance.primaryFocus!.unfocus();
            await tester.pump();
            if (saved) continue;

            await tester.tap(button);
            await tester.pump(const Duration(milliseconds: 300));
            await tester.pump(const Duration(milliseconds: 300));
            expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  testWidgets('place and event cards fill their grid cell and Nearby slot', (
    tester,
  ) async {
    final items = [
      makePlace(name: 'Castello', city: _city, media: compactContentMedia),
      makeEvent(name: 'Concerto', city: _city, media: compactContentMedia),
    ];
    // Two 280 dp columns, 16 dp margins and an 8 dp gap.
    await pumpCompactContent(tester, _grid(items), size: _portrait.last);
    for (var index = 0; index < items.length; index++) {
      expect(
        tester.getSize(find.byType(CardBase).at(index)),
        const Size(280, kGridViewCardHeight),
      );
    }

    await pumpCompactContent(tester, _nearby(items), size: _portrait.last);
    for (var index = 0; index < items.length; index++) {
      expect(
        tester.getSize(find.byType(CardBase).at(index)).width,
        kGridViewCardWidth,
      );
    }
  });

  group('content without an image keeps contrast', () {
    final event = makeEvent(name: 'Senza foto', city: _city);
    for (final brightness in Brightness.values) {
      for (final surface in ['grid card', 'nearby card', 'carousel']) {
        testWidgets('$surface, ${brightness.name}', (tester) async {
          await pumpCompactContent(
            tester,
            switch (surface) {
              'grid card' => _grid([event]),
              'nearby card' => _nearby([event]),
              _ => _carousel(event),
            },
            size: _portrait.last,
            brightness: brightness,
          );
          for (final label in [
            event.name,
            _longCity,
            if (surface != 'carousel') '1 gennaio',
          ]) {
            final text = find.text(label);
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: text, matching: find.byType(RichText)),
            );
            await expectContrast(
              tester,
              text,
              paragraph.text.style!.color!,
              ratio: 4.5,
            );
          }
          final heart = find.descendant(
            of: find.byType(FavouriteButton),
            matching: find.byType(Icon),
          );
          await expectContrast(
            tester,
            heart,
            heartColor(tester, find.byType(FavouriteButton)),
            ratio: 3,
          );
        });
      }
    }
  });

  for (final size in _portrait) {
    for (final scale in _scales) {
      testWidgets('post header keeps city, dates and icons together: '
          '${size.width}dp, ${scale}x', (tester) async {
        final weather = buildWeatherViewModel(MockLogger());
        addTearDown(weather.dispose);
        await pumpCompactContent(
          tester,
          CustomScrollView(
            slivers: [
              PostSectionHeader(
                content: _cardContents['event across years']!,
                weatherViewModel: weather,
              ),
            ],
          ),
          size: Size(size.width, 3000),
          scale: scale,
        );
        expect(tester.takeException(), isNull);
        final header = tester.getRect(
          find.ancestor(
            of: find.byType(ContentNameAndCity),
            matching: find.byType(Column),
          ),
        );
        final date = find.text('28 dicembre 2026 - 3 gennaio 2027');
        for (final (icon, label) in [
          (
            find.descendant(
              of: find.byType(ContentNameAndCity),
              matching: find.byType(Icon),
            ),
            find.text(_longCity),
          ),
          (
            find.descendant(
              of: find.byType(EventFormattedDateTime),
              matching: find.byType(Icon),
            ),
            date,
          ),
        ]) {
          expectFullyVisible(tester, label, header);
          final iconRect = tester.getRect(icon);
          final labelRect = tester.getRect(label);
          expect(iconRect.right + 4, moreOrLessEquals(labelRect.left));
          expect(
            iconRect.center.dy,
            moreOrLessEquals(labelRect.center.dy, epsilon: 1),
          );
          // The label scales exactly once; the decorative icon does not.
          final style = DefaultTextStyle.of(tester.element(label)).style;
          final lines =
              labelRect.height / (style.fontSize! * style.height! * scale);
          expect(lines, moreOrLessEquals(lines.roundToDouble(), epsilon: .02));
          expect(iconRect.height, style.fontSize! + 4);
        }
      });
    }
  }
}
