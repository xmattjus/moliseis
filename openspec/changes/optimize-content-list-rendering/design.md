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

### Measured cost

Physical Galaxy S25 Ultra, Android 17, Profile, Impeller/Vulkan, 120 Hz, warm cache, three runs per condition with equal image and widget counters. These are historical figures, recomputed from the saved frame timings and not measured again.

| Raster | Blur on | Blur off |
| --- | ---: | ---: |
| p50 / p95 / p99 | 3.43 / 19.17 / 26.01 ms | 1.64 / 7.51 / 17.79 ms |
| Frames over 8.33 ms | 155/1263, 12.27% | 63/1354, 4.65% |
| Per run | 13.48, 11.69, 11.64% | 2.21, 9.21, 2.47% |

The experiment turned off every blur on the route, so it does not isolate one instance, and it measures neither GPU time nor dropped display frames. Removing the image fade showed no consistent gain, so the fade stays.

## Goals / Non-Goals

**Goals:** one implementation of the favourite interaction, styled by context; native button behavior instead of wrappers; less raster work without moving anything on cards.

**Non-Goals:** switching the app to the expressive icon button theme, a shared overlay component, a new shape system, repaint boundaries or caches, and changes to who rebuilds. The button keeps its `Consumer`, because it needs both membership and the global busy state.

## Decisions

### One native toggle button, two presentations

The small form becomes a single `IconButton` with `isSelected`, `tooltip` and a `ButtonStyle` resolved by state. The existing named-constructor pattern carries the context:

- `FavouriteButton(...)` for ordinary surfaces.
- `FavouriteButton.overlay(...)` for photographs. Its optional radius defaults to the one for standard cards, and only the carousel passes another. The `color` parameter goes away.
- `FavouriteButton.wide(...)` keeps its `OutlinedButton`, and only its saved colours change.

The caller states the context, so it is never inferred from a colour, a radius or a route. `_handlePressed`, Undo, haptics and the ViewModel are untouched.

Alternatives: separate list and card widgets (duplicates the interaction), a boolean flag (less readable than the existing constructors), `IconButton.filledTonal` (gives unsaved list buttons a background).

### State matrix

| State | List | Photograph |
| --- | --- | --- |
| Unsaved | transparent, outlined heart in `onSurfaceVariant` | scrim, outlined white heart |
| Saved | `tertiaryContainer`, filled heart in `onTertiaryContainer` | the same resolved colours |
| Pressed, focused / hovered | 10% / 8% state layer in the heart colour of that state | same rule |
| Focused | plus a 2 dp ring in the heart colour | same rule |
| Disabled | background of its saved state, heart at 38% | same rule |
| Painted size / target | 40 / 48 dp | 48 / 48 dp |

- Selection comes only from `isFavourite`, so it covers optimistic changes, rollback and Undo. Pressed, hovered and focused belong to the button.
- State layers must be set explicitly. The defaults use `onSurfaceVariant`, which is dark in the light theme and would be invisible on the scrim.
- The ring follows the focused shape that filled and outlined buttons already have in `BaseThemeData`. A 10% tint alone is too faint on a photograph.
- The heart colour is set through the button style, not on the `Icon`. Otherwise the disabled state has no effect, as happens today on photographs.
- The saved background does not dim while disabled, because every accepted tap goes through that state while it is stored.

### Favourite colours

Every favourite heart uses `tertiaryContainer` as background and `onTertiaryContainer` as foreground. The pair comes from the terracotta brand seed and is opaque. The `ColorScheme` roles are the single source, so no theme property is needed. In the light theme the background (`#FFDBCF`) is close to today's red tint.

| Pair, heart on background | Light | Dark |
| --- | ---: | ---: |
| Today: `redAccent` on the red tint | 2.48:1 | 4.91:1 |
| `tertiaryContainer` pair | 7.24:1 | 7.24:1 |

Alternatives: an opaque version of today's red (fails 3:1 in the light theme), `errorContainer` (wrong meaning), `primaryContainer` (green, the app's general accent), `tertiary` with `onTertiary` (6 to 11:1 against the page, too heavy when repeated down a list).

Beyond the small button, the pair applies as follows:

- **Post action, saved:** the background is added, and icon, label and the existing 2 dp outline take the foreground colour, at 38% while disabled. Pressing keeps these colours and still tightens the corners. Today a press briefly drops them, which would look like removal once there is a background. The unsaved state is not touched.
- **Empty Favourites:** the outlined heart sits on a circle in the background colour, built in `FavouriteScreen` and passed as the icon. `EmptyView` does not change, because its other uses, including the red error icon, do not mean favourite.

### One scrim

`AppColorsThemeExtension` gets a static constant equal to `Colors.black54`, used by the overlay button and the event date. White on it reaches 4.61:1 over pure white, which covers both the heart (3:1) and the date text (4.5:1) without looking at the image. It does not depend on the theme, so it needs no constructor, `copyWith` or `lerp` entry. The date keeps its padding and loses the blur and its border.

### Shapes

[Material guidance](https://m3.material.io/styles/shape/corner-radius-scale) asks nested corners to follow outer radius minus padding. The painted button on cards stays 48 dp at an 8 dp inset, so the values are exact:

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

Extend `favourite_button_test.dart`, `favourite_screen_test.dart`, `compact_content_accessibility_test.dart` and the theme tests with their existing harnesses. Three references in existing tests point to removed details and need an equivalent, with no assertion relaxed: the date container is found through its decorated box, the heart colour is read from the resolved icon theme, and the theme test drops the deleted property.

One structural assertion is justified by the rendering constraint: no `BackdropFilter` on the affected surfaces.

## Performance validation

Compare two Profile APKs, never the historical no-blur build: the merge base and the final change, with the same Flutter version, lockfile and signing. Use the SM-S938B, or measure both builds on the replacement device.

- **Fixed for both builds:** renderer, sampled 120 Hz, portrait size, text scale, theme, content and its order, favourites, no CPU sampling or extra tracing, no heavy background work, similar battery temperature. Record any deviation.
- **Primary scenarios:** Storia category list and full search with the same query. Gestures as in the audit: one 1.1 s upward drag, one 200 ms fast swipe, two 160 ms return flings, then 1.1 s to settle.
- **Secondary scenarios:** Home, carousel, Nearby, and Category in landscape for the photographic grid. Confirm first that the window is at least 600 dp wide, which is where the grid replaces the list.
- **Cache:** after one discarded warm-up pass, compare with images still decoded. Take a pass from warm disk only as a separate, descriptive result. Never mix the two.
- **Runs:** at least three measured runs per build and scenario, in alternating blocks (before, after, before, after) through in-place installs, so that drift affects both.
- **Report per run and pooled:** frames, UI and raster p50, p95 and p99, and frames over the budget of the sampled refresh rate as count and share.

A primary scenario passes when every run of the final build has a lower share of raster overruns than every baseline run, the gap between the two medians is larger than the spread of the baseline runs, and pooled raster p95 is lower. If the runs overlap, add three per build once and judge all of them. If they still overlap, the result is inconclusive and is not a pass. No percentage is fixed in advance, and the historical 62% is not a target.

On secondary scenarios, and for UI time everywhere, a median worse than the worst baseline run is a possible regression. It must be repeated, then explained or fixed.

A scenario that cannot be run on physical hardware is recorded as NOT VERIFIED. Emulator results do not replace it, and Android results say nothing about iOS. Collectors and raw data stay outside the repository; the PR carries the summary.

## Risks / Trade-offs

- [Favourite hearts are no longer red anywhere] → Decided by the owner, for one consistent look and for contrast. Screenshots in both themes are reviewed before merge.
- [The saved Post action is heavier, because it gains a background] → Same review, next to the tonal category button.
- [Without blur the scrim is more visible on dark, busy photographs] → Reviewed in the same screenshots. The value may rise, but not fall below 4.5:1 for the date.
- [Selected state and a label that changes with it are announced together, "remove from favourites, selected"] → Both are correct, and the label is existing behavior. Checked once with TalkBack.
- [A button that has keyboard focus loses it if storing lasts longer than a frame, because disabled buttons cannot hold focus] → Already the case today on every toggle. Changing it would alter the admission contract, so it is left out.
- [All hearts dim briefly while any favourite is stored] → New on photographs, where the disabled state had no visible effect. The colour change is animated, so a short write is barely visible. Checked on the device.
- [Raster gains depend on the device, and long frames remain without blur] → Judged by the comparison above, not assumed.
- [`harden-compact-content-accessibility` is complete but not archived] → It owns separate requirements, so the two can be archived in any order. Its tests must stay green.

## Migration Plan

One PR with no data or configuration change. Reverting it restores the previous presentation.
