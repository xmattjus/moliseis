# compact-content-accessibility Specification Delta

## ADDED Requirements

### Requirement: Enlarged text keeps essential card information

With text enlarged up to 2×, content cards and the suggestions carousel SHALL show the whole city. Content cards SHALL show the whole event date at every text size from 1× to 2×. At ordinary text size, names SHALL keep one line and cards SHALL keep their ordinary height. With enlarged text, names SHALL be able to take a second line before truncation. Text, date and favourite control SHALL stay inside the card and SHALL NOT cover each other.

#### Scenario: Long event at double text size

- **WHEN** an event with a long name, a long city and a date range across years is shown in a card at 2× text
- **THEN** its city and both dates are fully readable, and its name, city, date and favourite control do not overlap or leave the card

#### Scenario: Grid in a narrow pane

- **WHEN** the grid is shown in a 360 dp pane of an expanded window with enlarged text
- **THEN** its columns are wide enough that name, city, date and favourite control do not overlap

#### Scenario: Ordinary text size

- **WHEN** a card is shown at 1× text
- **THEN** its height is unchanged and its name takes one line

#### Scenario: Short carousel

- **WHEN** the carousel viewport cannot fit two lines each of name and city below the favourite control, as on a phone in landscape
- **THEN** each keeps one line without overflowing or covering the favourite control

#### Scenario: Text size changes while a card is shown

- **WHEN** the text size changes
- **THEN** the card adapts and keeps the focused control

### Requirement: Nearby events are visible

Event cards in the Nearby list SHALL have the same width as place cards and SHALL offer the same open and favourite actions.

#### Scenario: Nearby list contains events

- **WHEN** a Nearby list contains events
- **THEN** each event card has the ordinary card width and can be opened and saved

#### Scenario: Load error with partial results

- **WHEN** the Nearby list shows items together with a load error
- **THEN** the cards keep their height and the error with its retry action is shown below them

### Requirement: Card actions announce their own purpose

The action that opens content SHALL be exposed with the content's name and city. The favourite action SHALL be exposed as a separate button with its own label. Both SHALL meet the minimum touch target.

#### Scenario: Screen reader explores a card

- **WHEN** assistive technology reads a grid card, list row, Nearby card or carousel card
- **THEN** the open action carries the name and city and not the favourite label, and the favourite button carries the favourite label

### Requirement: Content without an image stays readable

Cards and carousel items without an image SHALL show their text with at least 4.5:1 contrast and their favourite icon with at least 3:1, in light and dark themes.

#### Scenario: Content has no image

- **WHEN** content without an image is shown in a card or in the carousel
- **THEN** its text and favourite icon meet those contrast ratios

### Requirement: Icons stay with their wrapped label

An icon and its label SHALL stay side by side and vertically centred when the label wraps. The label SHALL follow the ambient text size exactly once. An event date SHALL wrap rather than be cut wherever it is shown.

#### Scenario: City and dates wrap in the post header

- **WHEN** the city or the event dates of a post need more than one line
- **THEN** every line is readable and starts to the right of the icon

### Requirement: Bottom sheet titles are fully readable

A bottom sheet title SHALL show its whole text, wrapping when needed, and SHALL keep its action reachable.

#### Scenario: Selected date at double text size

- **WHEN** the events sheet is shown at 320 dp and 2× text
- **THEN** its title shows the whole selected date
