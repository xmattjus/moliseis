# Proposal

## Why

Event editors cannot reliably create events in the following calendar years, because the date picker ends on December 31 of the initial date's year ([TASK-32](https://app.notion.com/p/40d1b5e75aa780ae9310d30a1bfa19cf)). On compact iOS the time picker only offers five-minute steps, so an existing time such as 14:32 cannot be kept ([TASK-33](https://app.notion.com/p/40d1b5e75aa7801c8747ebeef80be5fe)). A single Material picker on every platform fixes both with less code than patching two implementations.

## What Changes

- The shared submission date and time pickers use Material on every platform, including compact iOS. The dedicated Cupertino popup is removed.
- The date picker's upper bound becomes December 31 of five years after the later of the current Rome calendar year and the picker's initial year.
- The time picker keeps any valid hour and minute and follows the app locale and the system 24-hour preference for presentation only.
- The chip's start-time label follows the same 24-hour preference as the picker.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `event-temporal-input-validity`: platform-neutral inverted-range bounds, a rolling multi-year selectable range and minute-precise time selection.
- `app-typography`: the compact iOS picker header requirement is removed with the Cupertino popup.
- `admin-submission-editor`: private picker ownership no longer names Cupertino pickers.

## Impact

- Flutter: `ContentSubmissionDateChip`, the start-time label in `ContentSubmissionFields` and their widget tests.
- No change to event-time policy, domain values, persistence, backend or dependencies.
