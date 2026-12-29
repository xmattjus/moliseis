# Proposal

## Why

Content lists stutter while scrolling on a physical phone, and the cost is on the raster side: in the category list 146 of 1,037 frames exceeded the 120 Hz raster budget and none exceeded it on the UI thread. Disabling backdrop filtering on the same list lowered that share from 12.27% to 4.65%. The blur sits behind small favourite buttons and date labels, where it adds little, and on list rows it blurs a plain background.

## What Changes

- Backdrop filtering is removed from the application. `BlurredBox` and the theme properties that only it uses are deleted.
- On list rows an unsaved favourite button shows only an outlined heart. A saved one has a persistent opaque background and a filled heart.
- On photographic cards, the grid, Nearby and the suggestions carousel, an unsaved button sits on a plain translucent scrim.
- Saved content has the same colours everywhere: lists, photographs and the labelled action on the Post page. They are an existing brand colour pair that reaches 7.24:1 in both themes. Today's red heart reaches about 2.5:1 on its light background.
- The heart shown when Favourites is empty uses the same pair, so no favourite heart stays red.
- The shape of the button on a card follows the corner of that card, and the button exposes its selected state to assistive technology.
- Event dates on photographic cards use the same scrim instead of a blur.
- Widget layers in the affected components that were shown to have no effect are removed.

## Capabilities

### New Capabilities

- `content-list-presentation`: how favourite controls and event dates are presented on content lists, photographic cards and the Post page, including states, shared favourite colours, shape and the absence of backdrop filtering.

### Modified Capabilities

None. `command-execution-concurrency` keeps ownership of favourite admission, optimistic updates and rollback, and `image-presentation` keeps ownership of image decoding and its outstanding TASK-16 and TASK-43 acceptance. The active change `harden-compact-content-accessibility` keeps ownership of card readability, geometry and action labels, and its requirements still apply.

## Impact

- Flutter widgets: favourite button, Favourites screen, event card, place card, content grid, Nearby list and suggestions carousel. `BlurredBox` is deleted.
- Theme: `modalBlurEffect` and `blurredBoxBackgroundColor` are removed and one scrim colour is added. The weather colours in the effects extension stay.
- Tests: the nearest existing widget and theme tests are extended.
- No change to dependencies, data, favourite logic, navigation, backend, or image loading and fade-in.

## Non-goals

- Favourite queries and membership lookups, Provider subscriptions, calendar, search, marker state and image cache work.
- The labelled favourite action on the Post page beyond its saved colours: labels, shapes, outline width and unsaved look stay as they are.
- Red that does not mean favourite: the error icon and the map marker.
- A general restyling of cards or lists.
