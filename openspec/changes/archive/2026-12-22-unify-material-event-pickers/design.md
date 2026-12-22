# Design

## Context

`ContentSubmissionDateChip` served Material pickers except on compact iOS, where a Cupertino wheel popup with `minuteInterval: 5` and its own confirm/cancel state was used. Both paths shared a December 31 upper bound. See proposal.md - Why.

## Decisions

- **Material everywhere.** `showDatePicker` and `showTimePicker` already preserve arbitrary minutes and localize through the existing `MaterialApp` delegates. Alternative: set `minuteInterval: 1` and widen the Cupertino bounds; rejected because it keeps two implementations and a custom confirm/cancel flow.
- **Rolling five-year horizon.** `lastDate = Dec 31 of max(current Rome year, initial year) + 5`. Using the current Rome year keeps the range from shrinking as the year advances; using the initial year keeps saved far-future dates selectable and unclamped.
- **Keep the State.** The chip stays a `StatefulWidget` so the `mounted` check and the latest `widget` callbacks are read after the picker returns. `ownerValid` is captured before the await, as before.
- **Presentation-only locale.** The picker follows locale and `MediaQuery.alwaysUse24HourFormat`; the value crosses the boundary only as `EventClockTime`, so no timezone conversion occurs.

## Risks / Trade-offs

- [Compact iOS users lose the native wheel] → Accepted for a single, consistent implementation; Material pickers are fully supported on iOS.
- [Real-device iOS behaviour is only covered by widget tests] → Manual check listed in tasks.
