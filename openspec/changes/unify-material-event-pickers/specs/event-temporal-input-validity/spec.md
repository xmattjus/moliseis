## MODIFIED Requirements

### Requirement: Date pickers present valid bounds for an inverted draft
When an event editor holds an end calendar date earlier than the start calendar date used as its lower bound, opening the end-date picker SHALL present lower-bound, initial-date, and upper-bound values that satisfy the active platform picker's invariants. At least one supported regression SHALL place the selected end in an earlier calendar year than the lower bound so both initial-before-lower and upper-before-lower failures are exercised. The presentation adjustment SHALL be limited to picker inputs and SHALL preserve behavior for ranges whose selected date is already within bounds.

#### Scenario: Material end picker opens for a cross-year inverted range
- **WHEN** a Material end-date picker is opened with a persisted selected end in December 2026 and its first selectable date in January 2027
- **THEN** the picker opens without an invariant failure, `initialDate >= firstDate`, `lastDate >= firstDate`, the effective initial date is clamped only for presentation, and the administrator can select a valid replacement date

#### Scenario: Compact iOS end picker opens for a cross-year inverted range
- **WHEN** a compact iOS end-date picker is opened with a persisted selected end in December 2026 and its first selectable date in January 2027
- **THEN** the same Material picker opens with the same presentation-only clamped bounds as on other platforms, and the administrator can select a valid replacement date

#### Scenario: Valid picker values remain unchanged
- **WHEN** a date picker is opened with a selected date already between its lower and upper bounds
- **THEN** the picker uses the existing selected date and selectable range without changing valid-range behavior

## ADDED Requirements

### Requirement: Date pickers offer a rolling multi-year range
The event date picker SHALL use Material on every platform and SHALL allow selection up to December 31 of the year five years after the later of the current calendar year in the event time zone and the picker's initial year. Opening it SHALL NOT change the stored value.

#### Scenario: Event spans December and January
- **WHEN** an end date is picked in January of the year after a December start
- **THEN** the selected January date is published unchanged

#### Scenario: Saved far-future date reopens
- **WHEN** a picker opens on a saved date beyond the ordinary five-year horizon
- **THEN** it opens on that exact date and confirming it publishes the same date

### Requirement: Time pickers preserve minute precision
The event time picker SHALL use Material on every platform, open on the exact stored hour and minute, and publish the exact confirmed hour and minute. Locale and the system 24-hour preference SHALL affect presentation only. Cancelling SHALL publish nothing.

#### Scenario: Arbitrary minute is kept
- **WHEN** a picker opens on 14:32 and is confirmed without changes
- **THEN** 14:32 is published

#### Scenario: Presentation format changes
- **WHEN** the same picker opens under English 12-hour, English 24-hour or Italian presentation
- **THEN** confirming publishes 14:32 in every case
