import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/models/media.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';

import 'command_test_support.dart';
import 'fake_cache_manager.dart';
import 'fake_repositories.dart';
import 'typography_measurement_harness.dart';

/// One image, so cards render their ordinary (pictured) variant.
final compactContentMedia = <Media>[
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

/// Pumps [home] with the app theme and Italian dates at [size] and [scale].
///
/// Pass [placeRepository] to control favourite writes and [cacheManager] to
/// control image bytes. By default writes succeed and images never load.
///
/// Returns the text inputs, which can change while the tree stays mounted.
Future<ValueNotifier<MediaQueryData>> pumpCompactContent(
  WidgetTester tester,
  Widget home, {
  required Size size,
  double scale = 1,
  Brightness brightness = Brightness.light,
  FakePlaceRepository? placeRepository,
  CacheManager? cacheManager,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final mediaQuery = ValueNotifier(
    MediaQueryData(size: size, textScaler: TextScaler.linear(scale)),
  );
  addTearDown(mediaQuery.dispose);
  final favourites = FavouriteViewModel(
    favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
      eventRepository: FakeEventRepository(),
      placeRepository: placeRepository ?? FakePlaceRepository(),
    ),
  );
  addTearDown(favourites.dispose);

  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<FavouriteViewModel>.value(value: favourites),
        Provider<CacheManager>.value(value: cacheManager ?? FakeCacheManager()),
        Provider<Logger?>.value(value: null),
      ],
      child: Builder(
        builder: (context) => TypographyMeasurementApp(
          mediaQuery: mediaQuery,
          locale: const Locale('it'),
          scaffoldMessengerKey: $scaffoldMessengerKey,
          theme: brightness == Brightness.light
              ? AppThemeData.light(context: context)
              : AppThemeData.dark(context: context),
          home: Scaffold(body: home),
        ),
      ),
    ),
  );
  await pumpCommandTurns(tester);
  await tester.pump(const Duration(seconds: 1));
  return mediaQuery;
}

/// Global rects of every word painted for [text].
List<Rect> glyphRects(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  final origin = paragraph.localToGlobal(Offset.zero);
  return [
    // Word by word: spaces hanging at a line break paint nothing.
    for (final word in RegExp(r'\S+').allMatches(paragraph.text.toPlainText()))
      for (final box in paragraph.getBoxesForSelection(
        TextSelection(baseOffset: word.start, extentOffset: word.end),
      ))
        box.toRect().shift(origin),
  ];
}

/// Expects the whole of [text] to be readable inside [within]: no ellipsis,
/// fade or clipping by its own paragraph or by the surrounding surface.
void expectFullyVisible(WidgetTester tester, Finder text, Rect within) {
  final paragraph = tester.renderObject<RenderParagraph>(
    find.descendant(of: text, matching: find.byType(RichText)),
  );
  final label = paragraph.text.toPlainText();
  expect(
    paragraph.didExceedMaxLines,
    isFalse,
    reason: '"$label" is ellipsized',
  );
  final own = paragraph.localToGlobal(Offset.zero) & paragraph.size;
  for (final rect in glyphRects(tester, text)) {
    for (final bounds in [own, within]) {
      expect(
        rect.left >= bounds.left - 0.5 &&
            rect.right <= bounds.right + 0.5 &&
            rect.top >= bounds.top - 0.5 &&
            rect.bottom <= bounds.bottom + 0.5,
        isTrue,
        reason: '"$label" at $rect is cut by $bounds',
      );
    }
  }
}

/// Expects no two of [rects] to cover each other.
void expectNoOverlap(Map<String, Rect> rects) {
  final entries = rects.entries.toList();
  for (var i = 0; i < entries.length; i++) {
    for (final other in entries.skip(i + 1)) {
      final overlap = entries[i].value.intersect(other.value);
      expect(
        overlap.width > 0.5 && overlap.height > 0.5,
        isFalse,
        reason:
            '${entries[i].key} ${entries[i].value} covers '
            '${other.key} ${other.value}',
      );
    }
  }
}

/// Expects the [foreground] of [target] to reach [ratio] against the pixel
/// actually painted just left of it.
///
/// `textContrastGuideline` skips nodes whose label merges several texts, which
/// is how cards expose their name and city.
Future<void> expectContrast(
  WidgetTester tester,
  Finder target,
  Color foreground, {
  required double ratio,
}) async {
  final rect = tester.getRect(target);
  final background = await paintedColor(
    tester,
    Offset(rect.left - 2, rect.center.dy),
  );
  expect(
    contrastRatio(foreground, background),
    greaterThanOrEqualTo(ratio),
    reason: '$foreground on $background',
  );
}

/// The WCAG contrast ratio of two opaque colours.
double contrastRatio(Color a, Color b) {
  final luminances = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (luminances.last + 0.05) / (luminances.first + 0.05);
}

/// The colour actually painted at the global position [at].
Future<Color> paintedColor(WidgetTester tester, Offset at) async =>
    (await paintedArea(tester, at & const Size.square(1)))(at);

/// The colours actually painted in the global [area], by global position.
///
/// Three samples per logical pixel, whatever the pixel ratio of the view.
Future<Color Function(Offset at)> paintedArea(
  WidgetTester tester,
  Rect area,
) async {
  const scale = 3.0;
  final view = tester.binding.renderViews.single;
  final ratio = view.flutterView.devicePixelRatio;
  final (rgba, width) = (await tester.runAsync(() async {
    final image = await (view.debugLayer! as OffsetLayer).toImage(
      Rect.fromPoints(area.topLeft * ratio, area.bottomRight * ratio),
      pixelRatio: scale / ratio,
    );
    final data = await image.toByteData();
    image.dispose();
    return (data!.buffer.asUint8List(), image.width);
  }))!;
  Color colorAt(Offset at) {
    final pixel = (at - area.topLeft) * scale;
    final offset = (pixel.dy.floor() * width + pixel.dx.floor()) * 4;
    return Color.fromARGB(
      255,
      rgba[offset],
      rgba[offset + 1],
      rgba[offset + 2],
    );
  }

  return colorAt;
}
