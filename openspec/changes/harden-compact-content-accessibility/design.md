# Design

## Context

Grid cards, the Nearby list and the carousel have fixed heights and draw white text over an image. `app-typography` fixes the carousel height to a fraction of the viewport, independent of text size. See proposal.md - Why.

## Goals / Non-Goals

**Goals:** information that is complete at 1× stays complete at 2×; no change at 1× when the content already fits.

**Non-Goals:** the city that 160 dp cards already shorten at 1×, list row names and cities (TASK-50), weather, snack bars, `EmptyView`, image loading and error states, and an overlay for text contrast over bright images.

## Decisions

- **Cards grow with the text.** Grid, Nearby and grid skeleton heights are multiplied by the body-text enlargement, never below 1. A name, a city, a three-line date and the favourite control need about 390 dp at 2×, against 216 dp. Alternatives: capping text scaling (rejected, it defeats the user's setting) and hiding or moving information (rejected, larger redesign). Measuring a body size rather than the card height keeps nonlinear platform scaling correct.
- **Fewer columns with enlarged text.** From 840 dp these grids sit in a 360 dp pane, where two columns leave 160 dp per card and an enlarged three-line date reaches the name. With enlarged text a row is split only when each column gets at least 280 dp, the width of a card at 600 dp. The grid and its skeleton share the same geometry. At 1× the columns are unchanged.
- **Second line only for enlarged text.** Keeps ordinary density. A name truncated at 1× is available by opening the content.
- **Carousel keeps its height.** The favourite control and the text are anchored to opposite edges instead of stacked in a column, and the second line is used only where it fits. On the shortest landscape screens not even one line fits below the control, so the text stays to its left.
- **Nearby width set by the caller**, as decided in TASK-30.
- **Nearby height belongs to the cards.** Cards and skeleton grow; the empty and error views keep their 216 dp contract. When a load fails after some results, the message sits below the cards instead of taking 48 dp or more from them. Both owners scroll.
- **Dark background only without an image.** `onPrimaryFixedVariant` is dark in both themes, so one colour serves text, date and favourite control. Making every foreground colour conditional would touch each caller.
- **Icon label is a row.** Inline widget spans moved the icon to a line of its own when the label wrapped, and needed a disabled outer text scaler to avoid scaling twice. The unused second text slot is removed with them.
- **Icons do not scale.** They are decorative and the text beside them carries the meaning.
- **Semantics are merged at the owner.** The favourite button merges its own tooltip and action, which also corrects list rows.

## Risks / Trade-offs

- [Fewer cards per screen with enlarged text] → Applies only above 1×, and the lists scroll. The column count changes as soon as text exceeds 1×.
- [Multi-year dates take more height in list rows, also at 1×] → Rows already grow with their content; the end date was cut before.
- [Spoken output is not observed on a device] → Semantics are asserted in widget tests; a TalkBack and VoiceOver pass is suggested in tasks.md.
