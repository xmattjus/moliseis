# Proposal

## Why

Content lists stutter while scrolling on a physical phone, and the cost is on the raster side. In the production category list, 146 of 1,037 frames (14.08%) exceeded the 120 Hz raster budget and none exceeded it on the UI thread.

A separate diagnostic experiment on the same list compared two groups of runs: 155 of 1,263 frames (12.27%) were over budget with backdrop filtering and 63 of 1,354 (4.65%) without it. It turned off every blur on the route, so it does not isolate one control, and frames over budget are neither dropped display frames nor GPU time. It motivates this change and is not evidence that the change is accepted.

The blur sits behind small favourite buttons and date labels, where it adds little, and on list rows it blurs a plain background.

## What Changes

- Favourite controls and event dates on cards no longer filter what is behind them. `BlurredBox`, its three uses and the theme properties that only it uses are deleted. Other legitimate uses of image filters stay possible.
- On list rows an unsaved favourite button shows only an outlined heart. A saved one has a persistent opaque background and a filled heart.
- On photographic cards, the grid, Nearby and the suggestions carousel, an unsaved button sits on a plain translucent scrim.
- Saved content has the same colours everywhere: lists, photographs and the labelled action on the Post page. They are an existing brand colour pair with a contrast of 7.24:1 in both themes. Today's red heart reaches about 2.5:1 on its light background.
- Keyboard focus shows a ring inside every favourite button, where the edge of the screen cannot cut it: one stroke in the heart colour on photographs, a dark and a light one on lists and the Post page.
- The labelled action on the Post page becomes a Material 3 Expressive toggle button: round when unsaved, squarer when saved, tighter while pressed. It exposes whether it is selected and gets a 48 dp target; today that target is 40 dp high.
- Tapping a favourite button in a list row while favourites are being updated no longer opens the content. Today it does.
- The heart shown when Favourites is empty uses the same pair, so no favourite heart stays red.
- The shape of the button on a card follows the corner of that card, and the button exposes its selected state to assistive technology.
- Event dates on photographic cards use the same scrim instead of a blur.
- Widget layers in the affected components that were shown to have no effect are removed.

## Capabilities

### New Capabilities

- `content-list-presentation`: how favourite controls and event dates are presented on content lists, photographic cards and the Post page, including states, shared favourite colours, shape, accessible interaction and overlays without backdrop filtering.

### Modified Capabilities

None. `command-execution-concurrency` keeps ownership of favourite admission, optimistic updates and rollback, and `image-presentation` keeps ownership of image decoding and its outstanding TASK-16 and TASK-43 acceptance. The active change `harden-compact-content-accessibility` keeps ownership of card readability, geometry and action labels, and its requirements still apply.

## Impact

- Flutter widgets: favourite button, Favourites screen, event card, place card, content grid, Nearby list, suggestions carousel and the button row of the Post page. `BlurredBox` is deleted.
- Theme: `modalBlurEffect` and `blurredBoxBackgroundColor` are removed and one scrim colour is added. The weather colours in the effects extension stay.
- Tests: the nearest existing widget and theme tests are extended.
- No change to dependencies, data, favourite logic, navigation, backend, or image loading and fade-in.

## Non-goals

- Favourite queries and membership lookups, Provider subscriptions, calendar, search, marker state and image cache work.
- Upgrading `material_ui`. A separate future change will do it and can then replace the styling added here with the native Expressive button, without changing what the user sees.
- Expressive styling for any other button, or an app-wide button system.
- Red that does not mean favourite: the error icon and the map marker.
- A general restyling of cards or lists.
