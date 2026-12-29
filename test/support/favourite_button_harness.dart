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

/// Expects [button] to paint the whole focus ring of [look] now, and nothing of
/// it further out or in.
///
/// Compares only colours that touch. On photographs the background of the
/// button lies on both sides of the ring, and the ring must reach 3:1 against
/// both. Elsewhere, at every point, one of its two edges must.
///
/// With [unfocused], the same pixels in the same state without focus, one
/// stroke must also reach 3:1 against them at every point.
Future<void> expectFocusRing(
  WidgetTester tester,
  Finder button,
  FavouriteLook look, {
  required bool saved,
  Color Function(Offset at)? unfocused,
}) async {
  final colors = Theme.of(tester.element(button)).colorScheme;
  final ring = look.focusRing(colors, saved: saved);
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

  for (final (:from, :to, :color) in ring) {
    for (final at in [...outline(from + 1), ...outline(to - 1)]) {
      expect(painted(at), isSameColorAs(color), reason: 'at $at of $edge');
    }
  }
  final outside = outline(ring.first.from - 1);
  final inside = outline(ring.last.to + 1);
  final strokes = [for (final stroke in ring) outline(stroke.from + 1)];
  final screen = Offset.zero & tester.binding.renderViews.single.size;
  for (var point = 0; point < outside.length; point++) {
    // At the edge of the screen the ring has no neighbour there.
    if (!screen.contains(outside[point])) continue;
    final (outer, inner) = (painted(outside[point]), painted(inside[point]));
    final reason = '$outer, ring, $inner at ${outside[point]} of $edge';
    for (final stroke in ring) {
      expect(outer, isNot(isSameColorAs(stroke.color)), reason: reason);
      expect(inner, isNot(isSameColorAs(stroke.color)), reason: reason);
    }
    final edges = [
      contrastRatio(ring.first.color, outer),
      contrastRatio(ring.last.color, inner),
    ];
    expect(
      edges.reduce(look == FavouriteLook.overlay ? math.min : math.max),
      greaterThanOrEqualTo(3),
      reason: reason,
    );
    if (unfocused != null) {
      expect(
        [
          for (final stroke in strokes)
            contrastRatio(painted(stroke[point]), unfocused(stroke[point])),
        ].reduce(math.max),
        greaterThanOrEqualTo(3),
        reason: 'change, $reason',
      );
    }
  }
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

  /// The strokes of the focus ring from the outside in, each with its distance
  /// from the edge of the button.
  List<({double from, double to, Color color})> focusRing(
    ColorScheme colors, {
    required bool saved,
  }) => this == overlay
      ? [(from: 2, to: 5, color: contentColor(colors, saved: saved))]
      : [
          (from: 0, to: 2, color: colors.onSecondaryFixed),
          (from: 2, to: 4, color: colors.secondaryFixed),
        ];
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
    findsNWidgets(focused ? look.focusRing(colors, saved: saved).length : 0),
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
