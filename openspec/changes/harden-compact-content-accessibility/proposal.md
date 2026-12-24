# Proposal

## Why

The TASK-53 audit ([Notion](https://app.notion.com/p/41a1b5e75aa781f69b54c5336db91814)) rendered the content cards, the suggestions carousel and the bottom sheet titles at 320/390/600 dp and 1×/1.5×/2× text. It reproduced lost event dates and cities, invisible cards, unreadable text and mislabelled screen-reader actions, none of which raised a layout exception except in landscape.

## What Changes

- Event cards in "Nelle vicinanze" get the same width as place cards. They were laid out 0 dp wide. This also covers [TASK-30](https://app.notion.com/p/40d1b5e75aa780b2a6d5d1d184aa665a), following its decision.
- The favourite control exposes its own label, and opening a card is announced with the content's name and city. The favourite label was attached to the open action instead.
- Content without an image gets a dark background behind its white text and controls.
- Event dates wrap instead of being cut, and the date chip stays inside its card.
- With enlarged text, names and cities can take a second line, and grid and Nearby cards grow in proportion to the text. The grid uses fewer columns where they would be too narrow.
- An icon stays beside its label when the label wraps.
- Bottom sheet titles wrap instead of ending in an ellipsis.

## Capabilities

### New Capabilities

- `compact-content-accessibility`: readability, geometry and action semantics of content cards, the suggestions carousel, icon labels and bottom sheet titles.

### Modified Capabilities

None. The carousel viewport height contract in `app-typography` is unchanged.

## Impact

- Flutter widgets: content cards and grid, Nearby list, suggestions carousel, icon label, event date, favourite button, bottom sheet title and grid skeleton.
- No change to data, navigation, dependencies, image loading, image error states or `EmptyView`.
