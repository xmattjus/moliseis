import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/themes/app_colors_theme_extension.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/result.dart';
import 'package:provider/provider.dart';

import 'compact_content_harness.dart';
import 'fake_repositories.dart';
import 'fixtures.dart';

/// Builds the provider, app theme, global messenger, and scaffold required by
/// favourite-button widget tests.
Widget favouriteButtonHarness({
  required FavouriteViewModel viewModel,
  required Widget child,
  bool ownsViewModel = false,
  Brightness brightness = Brightness.light,
}) => Builder(
  builder: (context) {
    final app = MaterialApp(
      scaffoldMessengerKey: $scaffoldMessengerKey,
      theme: brightness == Brightness.light
          ? AppThemeData.light(context: context)
          : AppThemeData.dark(context: context),
      home: Scaffold(body: child),
    );
    return ownsViewModel
        ? ChangeNotifierProvider<FavouriteViewModel>(
            create: (_) => viewModel,
            lazy: false,
            child: app,
          )
        : ChangeNotifierProvider<FavouriteViewModel>.value(
            value: viewModel,
            child: app,
          );
  },
);

/// The [Material] that [button] paints now. Read it again after every pump.
Material buttonMaterial(WidgetTester tester, Finder button) =>
    tester.widget(find.descendant(of: button, matching: find.byType(Material)));

/// The outline and corners that [button] paints now.
OutlinedBorder buttonShape(WidgetTester tester, Finder button) =>
    buttonMaterial(tester, button).shape! as OutlinedBorder;

/// The corner radius that [button] really paints, measured on its clip.
double paintedCornerRadius(WidgetTester tester, Finder button) {
  final box = find.descendant(of: button, matching: find.byType(PhysicalShape));
  final rect = Offset.zero & tester.getSize(box);
  final path = tester.widget<PhysicalShape>(box).clipper.getClip(rect.size);
  // On the diagonal a round corner starts at radius * (1 - 1 / sqrt(2)).
  var outside = 0.0;
  var inside = rect.shortestSide / 2;
  while (inside - outside > 0.001) {
    final middle = (inside + outside) / 2;
    path.contains(Offset(middle, middle)) ? inside = middle : outside = middle;
  }
  return inside / (1 - math.sqrt1_2);
}

/// The colour that [button] gives to its heart, once animations have settled.
Color heartColor(WidgetTester tester, Finder button) {
  final heart = find.descendant(of: button, matching: find.byType(Icon));
  return tester.widget<Icon>(heart).color ??
      IconTheme.of(tester.element(heart)).color!;
}

/// Moves keyboard focus to [button] with the Tab key.
///
/// Focus stays visible after later touches, as with a mouse or a keyboard.
Future<void> focusWithKeyboard(WidgetTester tester, Finder button) async {
  FocusManager.instance.highlightStrategy =
      FocusHighlightStrategy.alwaysTraditional;
  addTearDown(
    () => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic,
  );
  final heart = find.descendant(of: button, matching: find.byType(Icon));
  for (var i = 0; i < 5 && !Focus.of(tester.element(heart)).hasFocus; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(Focus.of(tester.element(heart)).hasFocus, isTrue);
  await tester.pump(const Duration(milliseconds: 300));
}

/// Moves keyboard focus one stop forwards, or [back], and lets it scroll.
Future<void> moveKeyboardFocus(WidgetTester tester, {bool back = false}) async {
  if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

/// The area around [button] in which its focus ring can be painted.
Rect focusRingArea(WidgetTester tester, Finder button) =>
    tester.getRect(find.byWidget(buttonMaterial(tester, button))).inflate(8);

/// Expects [button] to paint its whole focus ring now: 2 dp dark at its edge,
/// then 2 dp light, and nothing of it further out or in.
///
/// At every point one of the two strokes must reach 3:1 against the background
/// of the button, and one against what surrounds it. Returns the points
/// examined on the dark and on the light stroke.
Future<List<(Offset, Offset)>> expectWholeFocusRing(
  WidgetTester tester,
  Finder button,
) async {
  final colors = Theme.of(tester.element(button)).colorScheme;
  final (dark, light) = (colors.onSecondaryFixed, colors.secondaryFixed);
  final edge = tester.getRect(find.byWidget(buttonMaterial(tester, button)));
  final corner = paintedCornerRadius(tester, button);
  final painted = await paintedArea(tester, focusRingArea(tester, button));

  // Points all along the button's shape, [by] inside its edge.
  List<Offset> outline(double by) {
    final rect = edge.deflate(by);
    final radius = math.max<double>(0, corner - by);
    // On the diagonal a round corner starts at radius * (1 - 1 / sqrt(2)).
    final round = rect.deflate(radius * (1 - math.sqrt1_2));
    final straight = rect.deflate(radius);
    return [
      round.topLeft,
      round.topRight,
      round.bottomLeft,
      round.bottomRight,
      for (var step = 1; step < 10; step++) ...[
        Offset(straight.left + straight.width * step / 10, rect.top),
        Offset(straight.left + straight.width * step / 10, rect.bottom),
        Offset(rect.left, straight.top + straight.height * step / 10),
        Offset(rect.right, straight.top + straight.height * step / 10),
      ],
    ];
  }

  final strokes = [(1.0, dark), (3.0, light)];
  for (final (by, color) in strokes) {
    for (final at in outline(by)) {
      expect(painted(at), isSameColorAs(color), reason: 'at $at of $edge');
    }
  }
  for (final at in [...outline(-1), ...outline(5)]) {
    final beside = painted(at);
    for (final (_, color) in strokes) {
      expect(beside, isNot(isSameColorAs(color)), reason: 'at $at of $edge');
    }
    expect(
      math.max(contrastRatio(dark, beside), contrastRatio(light, beside)),
      greaterThanOrEqualTo(3),
      reason: 'beside $beside at $at of $edge',
    );
  }
  return [
    for (final (index, at) in outline(1).indexed) (at, outline(3)[index]),
  ];
}

/// Like [expectWholeFocusRing], and expects the ring to stand out from
/// [unfocused], the same pixels in the same state without focus.
///
/// At every point one stroke must reach 3:1. Over a [patterned] image, where
/// the two strokes can lie on different details, single points may miss it if
/// the area that reaches 3:1 is as large as a 2 dp line along the edge.
Future<void> expectFocusRing(
  WidgetTester tester,
  Finder button,
  Color Function(Offset at) unfocused, {
  bool patterned = false,
}) async {
  final points = await expectWholeFocusRing(tester, button);
  final area = focusRingArea(tester, button);
  final painted = await paintedArea(tester, area);
  double change(Offset at) => contrastRatio(painted(at), unfocused(at));

  final weakest = points
      .map((point) => math.max(change(point.$1), change(point.$2)))
      .reduce(math.min);
  if (!patterned || weakest >= 3) {
    expect(weakest, greaterThanOrEqualTo(3));
    return;
  }
  final colors = Theme.of(tester.element(button)).colorScheme;
  var line = 0;
  var contrasting = 0;
  // Only whole pixels of a stroke count, not those that smooth its edges.
  for (var y = area.top + 1 / 6; y < area.bottom; y += 1 / 3) {
    for (var x = area.left + 1 / 6; x < area.right; x += 1 / 3) {
      final at = Offset(x, y);
      final color = painted(at);
      final isDark = color == colors.onSecondaryFixed;
      if (isDark) line++;
      if ((isDark || color == colors.secondaryFixed) && change(at) >= 3) {
        contrasting++;
      }
    }
  }
  expect(contrasting, greaterThanOrEqualTo(line), reason: 'weakest $weakest');
}

/// The three presentations of the favourite toggle.
enum FavouriteLook {
  list(FavouriteButton.new, unsaved: 20, saved: 12, pressed: 8),
  overlay(FavouriteButton.overlay, unsaved: 4, saved: 4, pressed: 4),
  labelled(FavouriteButton.wide, unsaved: 20, saved: 12, pressed: 8);

  const FavouriteLook(
    this.create, {
    required this.unsaved,
    required this.saved,
    required this.pressed,
  });

  final FavouriteButton Function({required ContentBase content}) create;

  /// Painted corner radius in each state, for a 40 dp high round button.
  final double unsaved;
  final double saved;
  final double pressed;

  Color containerColor(ColorScheme colors, {required bool saved}) => saved
      ? colors.tertiaryContainer
      : this == overlay
      ? AppColorsThemeExtension.imageScrim
      : Colors.transparent;

  Color contentColor(ColorScheme colors, {required bool saved}) => saved
      ? colors.onTertiaryContainer
      : this == overlay
      ? Colors.white
      : colors.onSurfaceVariant;
}

/// Expects [button] to look and be exposed as [saved] and [usable], with the
/// corners of [pressed] and the ring of [focused].
void expectFavouriteLook(
  WidgetTester tester,
  Finder button,
  FavouriteLook look, {
  required bool saved,
  bool usable = true,
  bool pressed = false,
  bool focused = false,
}) {
  final colors = Theme.of(tester.element(find.byType(Scaffold))).colorScheme;
  final container = look.containerColor(colors, saved: saved);
  final content = look.contentColor(colors, saved: saved);
  final shownContent = usable ? content : content.withValues(alpha: 0.38);

  expect(buttonMaterial(tester, button).color, container);
  expect(heartColor(tester, button), shownContent);
  final heart = tester.widget<Icon>(
    find.descendant(of: button, matching: find.byType(Icon)),
  );
  expect(heart.icon, saved ? Symbols.favorite : Symbols.favorite_border);
  expect(heart.fill, saved ? 1 : 0);

  expect(
    paintedCornerRadius(tester, button),
    moreOrLessEquals(
      pressed
          ? look.pressed
          : saved
          ? look.saved
          : look.unsaved,
      epsilon: 0.1,
    ),
  );
  final side = buttonShape(tester, button).side;
  if (look == FavouriteLook.labelled && !saved) {
    expect(side, BorderSide(color: colors.outlineVariant));
  } else {
    expect(side, BorderSide.none);
  }

  // What the ring paints is checked by expectFocusRing. Without focus the
  // button must not carry its layers.
  expect(
    find.descendant(of: button, matching: find.byType(AnimatedContainer)),
    findsNWidgets(focused ? 2 : 0),
  );

  final labelled = look == FavouriteLook.labelled;
  if (labelled) {
    final label = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.descendant(of: button, matching: find.byType(Text)),
        matching: find.byType(RichText),
      ),
    );
    expect(label.text.style!.color, shownContent);
  }
  final node = tester.getSemantics(button);
  expect(
    node,
    isSemantics(
      label: labelled ? (saved ? 'Rimuovi' : 'Salva') : '',
      tooltip: labelled
          ? ''
          : saved
          ? 'Rimuovi dai preferiti'
          : 'Salva nei preferiti',
      isButton: true,
      hasEnabledState: true,
      isEnabled: usable,
      hasSelectedState: true,
      isSelected: saved,
      hasTapAction: usable,
    ),
  );
  expect(node.childrenCount, 0);
}

/// Pumps the labelled favourite action of an event, loaded as [saved] or not.
///
/// Returns a finder for its button, the event, and the repository that records
/// writes. [onWrite] settles each write; by default writes succeed at once.
Future<(Finder, Event, FakeEventRepository)> pumpLabelledFavouriteAction(
  WidgetTester tester, {
  required bool saved,
  Future<Result<void>> Function()? onWrite,
}) => pumpFavouriteButton(
  tester,
  FavouriteButton.wide,
  saved: saved,
  onWrite: onWrite,
);

/// Like [pumpLabelledFavouriteAction], for the button that [create] returns.
Future<(Finder, Event, FakeEventRepository)> pumpFavouriteButton(
  WidgetTester tester,
  FavouriteButton Function({required ContentBase content}) create, {
  required bool saved,
  Future<Result<void>> Function()? onWrite,
  Brightness brightness = Brightness.light,
}) async {
  final event = makeEvent();
  final eventRepository = FakeEventRepository(
    getFavouriteEventIdsResult: Result.success([if (saved) event.remoteId]),
    getByIdResults: {event.remoteId: Result.success(event)},
    setFavouriteEventHandler: onWrite == null
        ? null
        : (_, {required save}) => onWrite(),
  );
  final viewModel = FavouriteViewModel(
    favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
      eventRepository: eventRepository,
      placeRepository: FakePlaceRepository(),
    ),
  );
  addTearDown(viewModel.dispose);
  await tester.pumpWidget(
    favouriteButtonHarness(
      viewModel: viewModel,
      ownsViewModel: true,
      brightness: brightness,
      child: Center(child: create(content: event)),
    ),
  );
  await tester.pumpAndSettle();
  final button = find.descendant(
    of: find.byType(FavouriteButton),
    matching: find.bySubtype<ButtonStyleButton>(),
  );
  return (button, event, eventRepository);
}
