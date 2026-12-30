# Design

## Context

See proposal.md for the motivation. Everything below was checked at `d40edd77` with Flutter 3.47.5 and `material_ui` 1.5.0.

`BlurredBox` is a `ClipRRect`, a `BackdropFilter` (sigma 15) and a decorated box. It has three consumers: `FavouriteButton` in its small form, the date in `ContentEventCardGridItem`, and a second box around the button of Nearby places. No other `BackdropFilter` exists in `lib/`.

| Surface | Where | Card corner | Button today |
| --- | --- | --- | --- |
| List row, below 600 dp | `ContentBaseListItem` in `ContentSliverGrid` | none | 48 dp blurred box |
| Grid card, Nearby card | `ContentBaseCardGridItem`, `ContentEventCardGridItem` | `cornerMedium`, 12 dp | 48 dp blurred box, 8 dp inset, 8 dp corner |
| Suggestions carousel | `_CarouselViewItem` | `cornerExtraLarge`, 28 dp | 48 dp blurred box, 8 dp inset, 16 dp corner |

`ContentSliverGrid` serves Explore, Category, Favourites, Events and full search. GeoMap and Post share the Nearby list.

Two more places draw a favourite heart, both in `redAccent`: the saved state of `FavouriteButton.wide`, used only on the Post page, and the icon of the empty state in `FavouriteScreen`.

Two defects exist today and were reproduced with widget tests on the real compositions:

- **List row:** the button sits inside the row's `InkWell`. While favourites are being updated the button is disabled and claims no taps, so a tap on it opens the content. No second write starts and the pending one is not disturbed. Cards and the carousel are not affected, because there the button is a sibling above the tap surface.
- **Post page:** `HorizontalButtonList` gives its children a fixed height of `kButtonHeight`, 40 dp, so the target of the labelled action is 40 dp high instead of 48.

The labelled action today has `redAccent` text and a 2 dp outline when saved. Unsaved it rests round and becomes 12 dp while pressed. Saved it rests at 12 dp and stays 12 dp while pressed, so a press does not tighten it. It does not expose whether it is selected.

### Measured cost

Physical Galaxy S25 Ultra, Android 17, Profile, Impeller/Vulkan, 120 Hz, three repeated runs per condition. These are two separate historical samples, recomputed from the saved frame timings and not measured again.

**Production build, category list:** 146 of 1,037 frames (14.08%) over 8.33 ms on raster, none on UI.

**Diagnostic build, blur on and off:** same list, warm cache, equal image and widget counters, route entry and return included.

| Raster | Blur on | Blur off |
| --- | ---: | ---: |
| p50 / p95 / p99 | 3.43 / 19.17 / 26.01 ms | 1.64 / 7.51 / 17.79 ms |
| Frames over 8.33 ms | 155/1263, 12.27% | 63/1354, 4.65% |
| Per run | 13.48, 11.69, 11.64% | 2.21, 9.21, 2.47% |

The two samples are not comparable with each other. The experiment turned off every blur on the route, so it does not isolate one instance, and frames over budget are neither dropped display frames nor GPU time. It motivates the change and does not accept it. The 9.21% run is a valid run far from its neighbours, which the acceptance rule must tolerate. Removing the image fade showed no consistent gain, so the fade stays.

## Goals / Non-Goals

**Goals:** one implementation of the favourite interaction, styled by context; native button behavior instead of wrappers; less raster work without moving anything on cards; an Expressive labelled action that the native one can replace later.

**Non-Goals:** upgrading `material_ui`, switching the app to the Expressive button themes, a shared overlay component, a new shape system, repaint boundaries or caches, and changes to who rebuilds. The button keeps its `Consumer`, because it needs both membership and the global busy state.

## Decisions

### One native toggle button, two presentations

The small form becomes a single `IconButton` with `isSelected`, `tooltip` and a `ButtonStyle` resolved by state. The existing named-constructor pattern carries the context:

- `FavouriteButton(...)` for ordinary surfaces.
- `FavouriteButton.overlay(...)` for photographs. Its optional radius defaults to the one for standard cards, and only the carousel passes another. The `color` parameter goes away.
- `FavouriteButton.wide(...)` keeps its `OutlinedButton` and becomes an Expressive toggle, described below.

The caller states the context, so it is never inferred from a colour, a radius or a route. `_handlePressed`, Undo, haptics and the ViewModel are untouched.

Alternatives: separate list and card widgets (duplicates the interaction), a boolean flag (less readable than the existing constructors), `IconButton.filledTonal` (gives unsaved list buttons a background).

### State matrix of the small button

| State | List | Photograph |
| --- | --- | --- |
| Unsaved | transparent, outlined heart in `onSurfaceVariant` | scrim, outlined white heart |
| Saved | `tertiaryContainer`, filled heart in `onTertiaryContainer` | the same resolved colours |
| Pressed, focused / hovered | 10% / 8% state layer in the heart colour of that state | same rule |
| Focused by keyboard | plus the two-stroke focus ring | plus the one-stroke focus ring |
| Disabled | background of its saved state, heart at 38% | same rule |
| Painted size / target | 40 / 48 dp | 48 / 48 dp |

- Selection comes only from `isFavourite`; see the next section. Pressed, hovered and focused belong to the button.
- State layers must be set explicitly. The defaults use `onSurfaceVariant`, which is dark in the light theme and would be invisible on the scrim.
- The ring is described under Focus ring. A 10% tint alone is too faint on a photograph.
- The heart colour is set through the button style, not on the `Icon`. Otherwise the disabled state has no effect, as happens today on photographs.
- The saved background does not dim while disabled, because every accepted tap goes through that state while it is stored.

### Membership and interaction are separate

`FavouriteViewModel` changes membership before it stores it, so the direction of the write decides what is shown. The global `isUpdating` only disables activation and dims the heart and label. Neither a press nor a pending write makes a control look selected. This holds for all three forms.

| Moment | Shown as | Can be activated |
| --- | --- | --- |
| Save pending | saved | no |
| Removal pending, including Undo of a save | unsaved | no |
| Save or removal stored | as while pending | yes |
| Save failed | unsaved again | yes |
| Removal or Undo failed | saved again | yes |
| Another write, or the initial load, is running | its own membership | no |

A disabled small button must still claim its taps. While it is disabled it is wrapped in a `GestureDetector` with an empty `onTap`, kept out of semantics. The wrapper stays in the tree with a null callback when the button is usable, so the button is not recreated. This also fixed the list row in the prototype. Changing the row's layout or adding a callback to the row was rejected as larger.

### Labelled action: Expressive toggle

[Material](https://m3.material.io/components/buttons/specs) defines toggle buttons only for Expressive. The action uses the *Small* size, which is 40 dp high like today's button and is the default, and the *Round* shape. Values come from the labelled button specification and were compared with `_OutlinedButtonDefaultsM3E` in `material_ui` 1.13.0.

| State | Corners | Container | Icon and label | Outline | State layer |
| --- | --- | --- | --- | --- | --- |
| Unsaved, at rest | full | transparent | `onSurfaceVariant`, outlined heart, "Salva" | 1 dp `outlineVariant` | none |
| Saved, at rest | `cornerMedium`, 12 dp | `tertiaryContainer` | `onTertiaryContainer`, filled heart, "Rimuovi" | none | none |
| Hovered | as at rest | as at rest | as at rest | as at rest | 8% of the label colour |
| Focused by keyboard | as at rest | as at rest | as at rest | as at rest, under the focus ring | 10% |
| Pressed, saved or unsaved | `cornerSmall`, 8 dp | as at rest | as at rest | as at rest | 10% |
| Disabled | as at rest | as at rest | at 38% | as at rest | none |

"As at rest" always means the row of the current membership. Combined states resolve in this order:

- **Corners:** pressed, then membership. Focus and hover never change them.
- **Outline:** membership. The focus ring covers it. A button that is focused and pressed has 8 dp corners and the focus ring.
- **State layers** add up. The framework paints one layer per active state, for the native Expressive button too.
- **Disabled** excludes pressed and focused. The shape follows membership, so a pending removal is round and a pending save is square.

What Material asks for and what the app chooses:

| Material 3 Expressive | Chosen by the app |
| --- | --- |
| Round to square on selection, one pressed shape for both, state layers, unsaved colours and outline, no outline when saved | `tertiaryContainer` pair instead of `inverseSurface`. Material allows other roles with at least 3:1 |
| Disabled content at 38% | Dimmed from the current label colour, and the saved container does not fade, as on the small button |
| Focus shown by the state layer; 1.13.0 defines no ring | the focus ring, as on the small button |

The specification does not state the outline of a focused or disabled toggle in its text. The disabled outline follows the 1.13.0 source, and the ring below covers the focused one.

**On the pinned 1.5.0:** a `ButtonStyle` on the existing `OutlinedButton.icon` resolves the table from membership and the button's own states, with 16 dp horizontal padding and a 20 dp icon as in the Small size. Three details matter:

- Unsaved corners use `StadiumBorder`. With `cornerFull` (1000 dp) the change of shape is invisible until the last instant of the animation.
- The saved outline is `BorderSide.none`. A null value would fall back to the default outline.
- `OutlinedButton` has no `isSelected` here. `Semantics(selected: ...)` around the label merges into the button's node, so one node carries label, button role, selected and enabled state.

**Later, on 1.13.0 or newer:** `isSelected` and the Expressive variant replace the corners, outline, state layers, sizes and the `Semantics` wrapper. The saved colours, their disabled form and the focus ring remain as overrides. The app's `outlinedButtonTheme` sets its own shape, which hides the native selected and pressed shapes, so the upgrade must handle that. In a throwaway 1.13.0 package the native button gave the same corners, unfocused outlines, size and selected state as the prototype of this design. Tests check what is rendered, so they stay valid across the upgrade.

**Target:** in `HorizontalButtonList`, 4 dp above and below move from the row's own padding to its children, which are centred. The Post row keeps its height and painted buttons, and their targets become 48 dp. The other user, the gallery, passes no padding and does not change.

### Favourite colours

Every favourite heart uses `tertiaryContainer` as background and `onTertiaryContainer` as foreground. The pair comes from the terracotta brand seed and is opaque. The `ColorScheme` roles are the single source, so no theme property is needed. In the light theme the background (`#FFDBCF`) is close to today's red tint.

| Pair, heart on background | Light | Dark |
| --- | ---: | ---: |
| Today: `redAccent` on the red tint | 2.48:1 | 4.91:1 |
| `tertiaryContainer` pair | 7.24:1 | 7.24:1 |

Alternatives: an opaque version of today's red (fails 3:1 in the light theme), `errorContainer` (wrong meaning), `primaryContainer` (green, the app's general accent), `tertiary` with `onTertiary` (6 to 11:1 against the page, too heavy when repeated down a list).

The labelled action uses the same pair, as described above. In the empty Favourites state the outlined heart sits on a circle in the background colour, built in `FavouriteScreen` and passed as the icon. `EmptyView` does not change, because its other uses, including the red error icon, do not mean favourite.

### Focus ring

The ring lies inside the button in every form, so nothing outside can cut it. What it looks like depends on who controls the colours around it:

| Button | Stroke | Colour | Width | From the edge |
| --- | --- | --- | --- | --- |
| Photographic | one | the content colour: white, or `onTertiaryContainer` when saved | 3 dp | 2 dp |
| List, Post | outer | `onSecondaryFixed`, dark | 2 dp | 0 dp |
| List, Post | inner | `secondaryFixed`, light | 2 dp visible | 2 dp |

On a photograph the button's own background separates the ring from the image on one side and fills the button on the other, so one colour known to contrast with that background is enough, whatever the image. On lists and the Post page an unsaved button has no background, and the two strokes stand out from the page and from the button in both themes. The owner accepted this difference between surfaces.

**What was wrong before.**

1. The first version, one stroke in the content colour at the very edge, disappeared on bright photographs.
2. The second, 3 dp thick, lay 2 dp outside list and Post buttons. Moving focus scrolls a button only just into view, so the screen or scroll edge cut up to 5 dp off that ring, a whole side:

   | Where | Cut |
   | --- | --- |
   | Post row, scrolled sideways, 320 to 412 dp wide, 1× to 2× text | 12 of 224 positions |
   | Post row at the bottom of the screen, at 1× and at 2× text | 8 of 13 each |
   | List rows, moving backwards with Shift+Tab, at 1× / 2× text | 8 / 9 of 13 |

   An earlier version of this document said that it happened only on the Post row, with large text on small screens. That was wrong.
3. The third used the two strokes on photographs too. On a saved button in the light theme over a dark image, the dark stroke was 1.1 to 2.9:1 against the image and the light one about 1.2:1 against the button. Without colour vision, focus looked mostly like a slightly smaller button. These figures are about the strokes; the heart keeps 7:1 at rest and more than 3:1 in every state. The tests missed it, because they compared both strokes with the same neighbour, which a pair this far apart always passes.

**Details**

- **Two strokes:** the geometry is the one proposed for `material_ui` in [flutter/flutter#198090](https://github.com/flutter/flutter/issues/198090) and drafted in [flutter/packages#14060](https://github.com/flutter/packages/pull/14060), which follows Compose. On 29 December 2026 neither was released or final. A first attempt, [flutter/packages#13508](https://github.com/flutter/packages/pull/13508), was reverted by [flutter/packages#13859](https://github.com/flutter/packages/pull/13859). The colours are a choice of this app, where upstream uses `secondary` outside `onSecondary`. The fixed pair has the same values in both themes, `#001F2A` and `#BDE9FF`, 13.2:1 between them against 6.5:1 and 7.7:1.
- **Precedence:** hover and press add their layers under the ring and, on lists and the Post page, change the corners; the ring follows them during the animation. The resting outline stays under the ring. A disabled button cannot hold focus and shows no ring.
- **When it shows:** while the button has focus and `FocusManager` reports the traditional highlight mode, like the focus layer of the button. In Flutter a mouse counts as traditional. Touching the screen hides it and the next key shows it again.
- **How:** `ButtonStyle.backgroundBuilder` puts one small private widget around the content of a focused button and gives it the strokes to paint. It uses an `AnimatedContainer` for each, with the duration and curve with which `Material` animates the shape, and listens to the highlight mode, because a button that keeps its focus is not rebuilt when the mode changes. The `side` of the style allows only one stroke. A button without focus gets nothing. Layout, targets, hit testing, semantics and scrolling do not change.

**Contrast rule.** Settled at rest, hovered, pressed, and both, at every point of the ring, between colours that touch in the rendered image:

1. on photographs, the stroke reaches 3:1 against the button's background on both of its sides. The image outside does not touch it and does not count;
2. on lists and the Post page, the outer stroke reaches 3:1 against the page or the inner one against the button;
3. everywhere, one stroke reaches 3:1 against the same pixels without focus.

An earlier version allowed single points over a detailed photograph to miss point 3 if a large enough area reached it. Nothing needs this any more, so it is gone.

Measured on 1,776 settled combinations of theme, surface, membership, photograph and state, over eight kinds of photograph at pixel densities 1×, 2× and 3×, and over three at 1.5×, 2.625× and 3.5×. No point failed. The worst values, rounded down:

| State | Photographs: touching | Photographs: without focus | List, Post: touching | List, Post: without focus |
| --- | --- | --- | --- | --- |
| Focused | 5.0:1 | 7.0:1 | 4.2:1 | 5.2:1 |
| Focused and hovered | 4.3:1 | 5.7:1 | 3.6:1 | 4.4:1 |
| Focused and pressed | 3.5:1 | 4.2:1 | 3.9:1 | 4.6:1 |
| Focused, hovered and pressed | 3.1:1 | 3.7:1 | 3.4:1 | 4.0:1 |

**What this does and does not say**

- The rule is meant to cover what WCAG 2.2 asks of this ring at level AA: a visible focus (2.4.7) and 3:1 against adjacent colours (1.4.11). The comparison with the state without focus goes beyond AA.
- **Accepted, AAA area:** Focus Appearance (2.4.13) asks for the area of a 2 dp line along the edge, computed from the shape of the button without focus. On photographs the ring reaches 1.1 times that or more. On lists and the Post page it reaches 79 to 98% of it without hover or press, because the inner stroke is shorter than the edge. The owner accepted this.
- **Accepted, ripple:** while a press spreads, its bright front briefly crosses the ring on the saved Post action in the dark theme. At up to 5 of 96 sampled points the contrast then falls to 1.9:1 against the touching colour, and at up to 3 to 2.7:1 against the pixels without focus. The two strokes keep their 13.2:1 against each other. Other surfaces stay above 3:1.
- This is not a claim of conformance for the app.

**Rejected:** scrolling further when focus moves, extra focus widgets, the two strokes on photographs, a different order of the strokes for some buttons, `secondary` with `onSecondary`.

**Later upgrade:** when a `material_ui` with its own ring is adopted, delete the private ring widget and the `backgroundBuilder`, enable the native ring and give it these strokes. Run the ring tests before keeping its defaults.

### One scrim

`AppColorsThemeExtension` gets a static constant, 65% black, used by the overlay button and the event date. White on it reaches 7.0:1 over pure white, which covers both the heart (3:1) and the date text (4.5:1) without looking at the image. The first value was `Colors.black54`, 4.61:1. The white state layers of a focused and pressed button lighten the scrim, and with that value the ring and the heart fell to 2.75:1, or 2.5:1 with hover. The owner chose the darker scrim over weaker press feedback. It does not depend on the theme, so it needs no constructor, `copyWith` or `lerp` entry. The date keeps its padding and loses the blur and its border.

### Shapes

[Material guidance](https://m3.material.io/styles/shape/corner-radius-scale) asks nested corners to follow outer radius minus padding. The painted small button on cards stays 48 dp at an 8 dp inset, so the values are exact:

| Surface | Radius | Token |
| --- | --- | --- |
| Standard card: button and date | 12 − 8 = 4 dp | `cornerExtraSmall` |
| Carousel button | 28 − 8 = 20 dp | `cornerLargeIncreased` |
| List: unsaved / saved / pressed | round / 12 dp / 8 dp | `StadiumBorder`, `cornerMedium`, `cornerSmall` |

The list values are those of the small expressive icon button in `material_ui` 1.5.0. They are set as an ordinary state-dependent shape, which `Material` already animates. Opting in to `StyleVariant.material3Expressive` is only possible through the theme and is documented as still changing, so it is left out.

On cards the shape does not change with the state: its job there is to match the card, and the pressed value (8 dp) would be rounder than the resting one. A 40 dp button on cards was rejected because it moves the button, the date and the space the carousel reserves for text.

### Redundant composition

Each row was checked on the running widgets in a throwaway copy of the repository. "Remove" rows were also prototyped there: the 181 existing content, favourite, carousel and Post tests passed with only the finder changes listed under Tests.

| Construction | What it does | Finding | Action, and what must hold |
| --- | --- | --- | --- |
| `AnimatedSwitcher` and `FadeTransition` in the button | Should cross-fade on save | Never runs: the key is on the `IconButton`, not on the direct child, so the switcher sees the same widget. One child at full opacity mid-toggle | Remove. Heart colour and shape animate in the button itself |
| `ValueKey(isSaved)` on the `IconButton` | Recreates the button on every toggle | Cuts off the ink feedback and drops keyboard focus | Remove. The button's element survives a toggle |
| `MergeSemantics` and `Tooltip` around the button | Attach the label to the button, not the card | The native `tooltip` sits inside the button's own semantic container | Replace with `tooltip`. Label and open action stay separate |
| Outer `BlurredBox` and one-child `Wrap` in Nearby | Second blur | Same rectangle as the button's own box | Remove. Same position and size |
| `LayoutBuilder` in `ContentEventCardGridItem` | Passes the minimum width to the card | Both callers give a tight width and the card fills it | Remove. Same card size in grid and Nearby |
| `SizedBox` without dimensions around the card image | Nothing | Passes constraints through | Remove |
| Repeated colour and radius at four call sites | Configure the same button | Same decision copied | Replaced by `.overlay` and its default |
| `LayoutBuilder` in `ContentBaseCardGridItem` | Gives the image finite dimensions | Needed: they choose the decode size | **Keep** |
| Inner `ClipPath` in `ContentBaseCardGridItem` | Clips the image to the card shape | Not redundant: the card clips with a hard edge, and without the inner clip corner pixels differ by up to 113/255 | **Keep** |
| `ClipPath` in list rows, `ClipRRect` in the carousel | Only clip of the image | Needed | **Keep** |
| `SizedBox` around Nearby events | Gives a width inside a horizontal list | Needed | **Keep** |

### Tests

Extend `favourite_button_test.dart`, `favourite_screen_test.dart`, `compact_content_accessibility_test.dart` and the theme tests with their existing harnesses.

- **Reference changes only**, with no assertion relaxed: the date container is found through its decorated box, the heart colour is read from the resolved icon theme, and the theme test drops the deleted property.
- **Intentional contract change:** the group "legacy look of the labelled action" describes today's outline, corners and colours. It is replaced by tests of the table above. The behavior tests of the same action stay.
- **Photographs:** a `Media` entry does not prove that a photograph is painted. Tests that depend on the image use the four states already covered by the characterization tests, loaded with a white image, loading, failed and absent, and a checked image for the focus ring.

One structural assertion is justified by the rendering constraint: no `BackdropFilter` inside the affected favourite controls and event dates. It is scoped to them, so other uses of image filters stay possible.

## Performance validation

The rule and the conditions below are fixed before the final measurements.

### Builds and scenarios

Two Profile APKs, never the historical no-blur build: the merge base and the final commit, with the same Flutter version, lockfile and signing. Both carry the same temporary instrumentation, which is never committed.

- **Device and refresh rate:** one physical device and one refresh rate for the whole campaign, chosen and recorded before the first acceptance run. Prefer the SM-S938B at 120 Hz. If it cannot be used, record why and take another physical device, at the highest rate it holds steadily. Never change the rate because of a timing. If it must change for another reason, start again: runs at different rates are never compared or combined.
- **Frame budget:** 1000 / selected rate in Hz, for example 16.67 ms at 60, 11.11 ms at 90 and 8.33 ms at 120. It does not follow the observed samples.
- **Primary:** Storia category list, and full search with the same query.
- **Secondary:** Home, carousel, Nearby, and Category in landscape for the photographic grid, where the window must be at least 600 dp wide.
- **Gestures:** the scripts under *Gesture scripts*, identical for both builds. The interval runs from the first touch to 1.1 s after the last gesture.
- **Pairs:** a pair is one run per build. Take five pairs and alternate which build goes first. After each in-place install, one discarded warm-up pass per scenario precedes its measured run.
- **Cache:** compare with images still decoded in memory. A pass from disk only, after clearing the memory cache in both builds, is a separate descriptive result. Never mix the two.

### Gesture scripts

Each gesture is `adb shell input swipe x1 y1 x2 y2 ms`, in pixels of a 1080 × 2340 display held in portrait. `wait` is a pause in ms after the previous gesture ends. The refresh rate is read after the pause, just before the next gesture.

| Scenario | State before the first touch | Script |
| --- | --- | --- |
| Storia category list | Storia opened from Home, list at the top | vertical script |
| Full search | results page for the fixed query, at the top | vertical script |
| Home | Home at the top | vertical script |
| Suggestions carousel | Home at the top, carousel at its first item | `900 1000 240 1000 450`, wait 700, `240 1000 900 1000 450` |
| Nearby | map sheet "Esplora i dintorni" at full height for a fixed place, list at its first item | `900 730 230 730 420`, wait 600, `230 730 900 730 420` |
| Photographic grid | Storia in landscape, 2340 × 1080, grid at the top | landscape script |

- **Vertical script:** `540 1860 540 650 1100`, wait 400, `540 1850 540 430 200`, wait 650, `540 460 540 1920 160`, wait 450, `540 460 540 1920 160`.
- **Landscape script:** `1170 780 1170 200 1100`, wait 400, `1170 780 1170 200 200`, wait 650, `1170 420 1170 1000 160`, wait 450, `1170 420 1170 1000 160`.

**Where they come from.** The first five gesture sequences are copied from the captures of the performance audit made at `d40edd77` on the SM-S938B. The audit did not measure the landscape grid, so that script is new. It is the vertical one shortened to start below the header and above the navigation bar. The audit also did not record the submitted query, nor which map sheet was open. This plan fixes the sheet to the one in the table and the query to `san`, which returned 19 results in the audit's search measurements. The audit read the refresh rate after every step, so its real pauses were slightly longer.

**On another display size**, multiply x by width / 1080 and y by height / 2340, or by width / 2340 and height / 1080 for the landscape script, and round. For the two horizontal scripts, use the vertical centre of the list as y.

**Before the first acceptance run**, try every script on discarded passes, on the merge base. Each gesture must start on the intended list, open nothing and start no pull-to-refresh, and the results must be long enough to scroll. If a gesture fails this, correct its coordinates, never its timing. If the query returns too few results, choose another. Record the final scripts, the query and the fixed place in the PR. From then on they do not change.

### Is the pair valid?

Decide this from the recorded conditions before reading any frame timing. A pair is invalid when any of these fails:

| Condition | Required |
| --- | --- |
| Route, ordered content ids, favourite membership, theme, text scale, gesture script | identical |
| Renderer, Profile mode, instrumentation version | identical |
| Start | fresh route, scroll offset 0, same number and bytes of images in memory |
| Refresh rate | same device and selected rate; every sample within 1 Hz of it, taken before each gesture and at the end |
| Device | thermal status "none" and battery saver off before and after, same power source |
| Scroll | furthest and final offsets within one row or card of each other |
| Images during the interval | no network fetch in either run; loads decoded from disk differ by at most one |

- An invalid pair is discarded whole and repeated. At most three pairs per scenario may be repeated; after that the scenario is NOT VERIFIED.
- Every discarded pair is reported with its failed condition.
- A surprising timing is never a reason to discard. If the conditions hold, the run is valid and stays.
- The 1 Hz tolerance accepts reported rates such as 59.94, moves the budget by less than 2% at 60 Hz, and is far smaller than the distance between common display modes. A sample is the rate the display reports. It says nothing about how many frames the application produced or the display dropped, so a low frame count is not a refresh-rate failure.
- **Outcomes, not conditions:** frame count, widget constructions and `saveLayer` count. They are recorded, and they may change because of the optimization. In the audit, runs without blur produced more frames.

Example, with 120 Hz selected: the baseline run has 21 images from memory and 1 from disk at 120 Hz. The other run has 12 and 19 and reports 60 Hz in two samples. The pair is invalid because of images, start and refresh rate, whatever its frame times are.

### Acceptance rule

Per run, compute for raster and for UI: p50, p95, p99, and the count and share of frames that take longer than the frame budget. Percentiles use the nearest rank. Compare the medians of the runs, and count in how many pairs the final build is better or worse; equal is neither.

**Regression limits.** A limit is reached when the final median is worse than the baseline median by at least:

| Metric | Limit, whichever is larger |
| --- | --- |
| Raster share over budget | 2 percentage points, or 25% of the baseline |
| Raster p95 and UI p95 | 1 ms, or 10% of the baseline |
| Raster p99 and UI p99 | 2 ms, or 10% of the baseline |
| UI share over budget | 1 percentage point |

**Improvement**, for a primary scenario. All three must hold:

- The median raster share falls by at least the largest of 2 percentage points, 25% of the baseline median, and the median absolute deviation of either build.
- The median number of frames over the raster budget falls by at least 25%. The interval is fixed, so extra cheap frames alone cannot pass.
- The raster share is lower in at least 4 of 5 pairs, or 7 of 9.

**Outcome of a scenario.** Judge the five pairs. Where the table says "add pairs", add four once and judge all nine from the first row. The first row that applies decides:

| Situation | After five pairs | After nine pairs |
| --- | --- | --- |
| 1. A regression limit is reached | add pairs | **FAILED** if one of those metrics is worse in at least 7 pairs, otherwise **INCONCLUSIVE** |
| 2. Secondary scenario | **NO REGRESSION** | **NO REGRESSION** |
| 3. Primary, both medians of the raster share under 2% | **ALREADY WITHIN BUDGET — NO REGRESSION** | same |
| 4. Primary, only the baseline median under 2% | add pairs | **INCONCLUSIVE** |
| 5. Primary, baseline median 2% or more, improvement holds | **PASSED** | **PASSED** |
| 6. The same, a fall in share or count is too small | add pairs | **NOT PASSED** |
| 7. The same, both falls are large enough but in too few pairs | add pairs | **INCONCLUSIVE** |

Regressions come first, so neither a smooth baseline nor a raster improvement can hide one, on raster or on UI. A scenario without enough valid pairs, or that cannot be measured, is **NOT VERIFIED**.

**Outcome of the gate:**

| Scenarios | Gate |
| --- | --- |
| Every secondary is NO REGRESSION, every primary is PASSED or ALREADY WITHIN BUDGET, and at least one is PASSED | **ACCEPTED** |
| The same, but both primaries are ALREADY WITHIN BUDGET | **OWNER DECISION**: report that no material improvement was demonstrated. The gate stays open until the owner accepts that explicitly |
| Anything else | **NOT ACCEPTED**: reported, and the gate stays open |

The absence of a regression is never reported as an improvement. The owner decision belongs to the final acceptance and does not hold back the implementation.

Known limits: the historical 62% reduction is not a target. p50 and the slowest frame are reported and decide nothing, so a slowdown that touches fewer than 1% of the frames is visible but not judged. The 2% threshold is a sharp edge: a fall from 2.1% to 0.2% is NOT PASSED, because it is under 2 points. The rule is a fixed decision procedure, not a test of statistical significance.

It was run on synthetic runs before being adopted. This checks the logic of the rule and says nothing about the application:

| Case | Outcome |
| --- | --- |
| Raster share from 11.7–17.4% to 2.5–4% | PASSED |
| Same, but one valid final run at 14.9%, or one baseline run at 0% | PASSED |
| Same improvement, with both builds at a steady 60 Hz | valid pairs, PASSED |
| Baseline 0.4, 0.8, 1.1, 0.7, 0.5%, final always 0% | ALREADY WITHIN BUDGET — NO REGRESSION |
| Same kind of baseline, but UI p99 from 9 to 70 ms | nine pairs, FAILED |
| Baseline 1.5%, final 2.4% in every run | nine pairs, INCONCLUSIVE |
| Baseline 1.9%, final 1.9% / exactly 2% | ALREADY WITHIN BUDGET — NO REGRESSION / nine pairs, INCONCLUSIVE |
| Baseline exactly 2%, final 0% | PASSED |
| Raster share improved, and in every run 20 of 1,000 UI frames go from 9 to 70 ms; UI p50, p95 and share do not change | nine pairs, FAILED on UI p99 |
| The same slowdown in pairs 1, 2, 3, 6 and 7 only | four more pairs after the first five, then INCONCLUSIVE: worse in 5 of 9 |
| The same slowdown in pairs 1 and 2 only | PASSED after five pairs, no more are taken |
| The same slowdown in pairs 1, 2 and 3 only | nine pairs, PASSED |
| Final within the baseline's variability | nine pairs, NOT PASSED |
| Same slow frames but more cheap ones, so the share falls by 28% | nine pairs, NOT PASSED |
| One run at 120 Hz and the other at 60 Hz, or a switch within a run | invalid pair |
| One primary PASSED, the other ALREADY WITHIN BUDGET | gate ACCEPTED |
| Both primaries ALREADY WITHIN BUDGET | gate OWNER DECISION |
| One scenario FAILED, INCONCLUSIVE, NOT PASSED or NOT VERIFIED, the others successful | gate NOT ACCEPTED |

In 20,000 simulated campaigns with 15% noise between runs and one anomalous run in ten, two equal builds passed about 1% of the time and a halved share always passed. With 30% noise the figures were about 7% and 97%. An improvement of exactly 25% is borderline by construction.

### Reporting

- **Campaign:** device, selected refresh rate, the reason if it is not the preferred one, and the frame budget.
- **Per run:** raster and UI p50, p95, p99 and slowest frame, the count and share over budget on both, the observed refresh rates, the validity conditions and the outcome counters.
- **Per build:** the median, minimum, maximum and median absolute deviation of each of those metrics.
- **Discarded pairs**, with the failed condition.

A scenario that cannot be run on physical hardware is NOT VERIFIED. Emulator results do not replace it, and Android results say nothing about iOS. Collectors and raw data stay outside the repository; the PR carries the summary.

## Risks / Trade-offs

- [Favourite hearts are no longer red anywhere] → Decided by the owner, for one consistent look and for contrast. Screenshots in both themes are reviewed before merge.
- [The saved Post action is heavier, because it gains a background] → Same review, next to the tonal category button.
- [The other buttons of the Post row stay non-Expressive next to an Expressive one] → Accepted: restyling them belongs to the future upgrade.
- [`outlineVariant` is faint, 1.6:1 on the light surface] → It is Material's value. The label and icon identify the action, at 8.8:1 or more in both themes. Same review.
- [Without blur the scrim is more visible on dark, busy photographs] → Reviewed in the same screenshots. The value may rise, but not fall below 4.5:1 for the date.
- [Selected state and a label that changes with it are announced together, "remove from favourites, selected"] → Both are correct, and the label is existing behavior. Checked once with TalkBack.
- [The saved container is close to the light surface, 1.2:1] → Selection is also shown by the filled heart, the label and the corners, and exposed to assistive technology.
- [A button that has keyboard focus loses it if storing lasts longer than a frame, because disabled buttons cannot hold focus] → Already the case today on every toggle. Changing it would alter the admission contract, so it is left out.
- [The ring is a local stand-in for one that `material_ui` does not have yet, and its proposal can still change] → It is one private widget. See the later upgrade under Focus ring.
- [In the dark theme only the 2 dp light stroke of the ring stands out on the page] → It reaches 14:1 there. Same review.
- [All hearts dim briefly while any favourite is stored] → New on photographs, where the disabled state had no visible effect. The colour change is animated, so a short write is barely visible. Checked on the device.
- [Raster gains depend on the device, and long frames remain without blur] → Judged by the comparison above, not assumed.
- [`harden-compact-content-accessibility` is complete but not archived] → It owns separate requirements, so the two can be archived in any order. Its tests must stay green.

## Migration Plan

One PR with no data or configuration change. Reverting it restores the previous presentation.
