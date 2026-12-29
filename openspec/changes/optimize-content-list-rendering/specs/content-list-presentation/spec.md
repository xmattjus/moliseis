# content-list-presentation Specification Delta

## Purpose

Define how favourite controls and event dates are presented on content lists, photographic cards and the Post page, so that they stay legible, consistent and accessible without filtering the content behind them.

## ADDED Requirements

### Requirement: Content overlays do not filter what is behind them

Favourite controls on content lists and photographic cards, and event dates on photographic cards, SHALL be painted with ordinary colour composition. They SHALL NOT blur or otherwise filter the content behind them. This requirement does not govern image filters used elsewhere.

#### Scenario: Content surfaces are shown

- **WHEN** a list row, grid card, Nearby card or carousel item is shown, with saved or unsaved content
- **THEN** its favourite control and its event date, if any, are rendered without a backdrop filter

### Requirement: List favourite controls have no resting background

On ordinary, non-photographic list surfaces an unsaved favourite control SHALL show an outlined heart without a visible background. A saved one SHALL show a filled heart on a persistent background.

#### Scenario: Unsaved content in a list

- **WHEN** a list row with unsaved content is at rest
- **THEN** its favourite control shows an outlined heart and no background

#### Scenario: Saved content in a list

- **WHEN** the content of a list row is saved
- **THEN** its favourite control shows a filled heart on the selected background, and keeps them while the content is saved

#### Scenario: Content is removed from favourites

- **WHEN** saved content is removed from favourites
- **THEN** the control returns to the outlined heart without a background

### Requirement: Photographic favourite controls stay legible on any image

On grid cards, Nearby cards and carousel items an unsaved favourite control SHALL show an outlined heart on a translucent scrim. While the control is usable, the heart SHALL reach at least 3:1 contrast whatever the image behind it, without analysing that image. The control SHALL NOT depend on the image having loaded.

#### Scenario: Bright photograph

- **WHEN** an unsaved control lies over a completely white area of a photograph
- **THEN** its heart still reaches at least 3:1 against the scrim

#### Scenario: Image is loading, failed or absent

- **WHEN** the image of a card is loading, has failed or does not exist
- **THEN** the favourite control has the same appearance and can be used

### Requirement: Saved content looks the same on every surface

Within one theme, list, photographic and Post favourite controls SHALL use the same opaque background and the same heart colour when content is saved. While the control is usable, the heart SHALL reach at least 3:1 contrast against that background in the light and dark themes. The colours SHALL NOT be the semantic error colours.

#### Scenario: Same content on two surfaces

- **WHEN** saved content is shown in a list row, on a photographic card and on its Post page in the same theme
- **THEN** all three controls have the same background and heart colour, and the photograph does not alter them

#### Scenario: Theme changes

- **WHEN** the theme changes between light and dark
- **THEN** every control takes the selected colours of the new theme

### Requirement: Selected appearance follows only the favourite state

Every favourite control, including the labelled Post action, SHALL look selected exactly when its content is a favourite, and SHALL expose the same selected state to assistive technology. A change SHALL be shown at once, before it is stored. Neither a press nor a pending write SHALL by itself make a control look selected.

#### Scenario: Press is cancelled

- **WHEN** the user presses an unsaved control and drags away before releasing
- **THEN** the press feedback ends and the control still looks unsaved

#### Scenario: Save is being stored

- **WHEN** the user saves content and storage has not finished
- **THEN** the control already has the selected appearance and state, and cannot be activated

#### Scenario: Removal is being stored

- **WHEN** the user removes content from favourites and storage has not finished
- **THEN** the control already has the unsaved appearance and state, and cannot be activated

#### Scenario: Save fails

- **WHEN** storing a save fails
- **THEN** the control returns to the unsaved appearance and state, can be activated again, and the existing error message is shown

#### Scenario: Removal fails

- **WHEN** storing a removal fails, including one requested through Undo
- **THEN** the control returns to the selected appearance and state, can be activated again, and the existing error message is shown

#### Scenario: Save is undone

- **WHEN** the user chooses to undo a save
- **THEN** the control takes the unsaved appearance and state of its surface at once, and keeps them when the removal is stored

### Requirement: Interaction states are visible on every surface

Favourite controls SHALL show feedback when pressed, hovered and focused by keyboard, both on lists and on photographs. A control that cannot be used SHALL look unavailable while still showing whether its content is saved.

#### Scenario: Press on a photographic card

- **WHEN** the user presses an unsaved control on a photographic card
- **THEN** visible feedback appears over the scrim in light and dark themes

#### Scenario: Favourites are being updated

- **WHEN** another favourite change or the initial load is in progress
- **THEN** every favourite control has a dimmed heart, and label if any, rejects activation, and keeps the background and corners of its own favourite state

### Requirement: Keyboard focus is shown by a ring

Keyboard focus SHALL be shown by a ring that follows the shape of the favourite control, not only by a tint. The ring SHALL stay while the control is hovered or pressed, and SHALL be hidden while the user touches the screen. It SHALL NOT change the size, target or position of the control or its neighbours.

#### Scenario: Keyboard focus

- **WHEN** keyboard focus reaches a favourite control
- **THEN** a ring marks it, and it disappears when focus leaves

#### Scenario: Touch and keyboard alternate

- **WHEN** the user touches the screen while a favourite control has keyboard focus, and then presses a key that leaves focus there
- **THEN** the ring disappears on touch and returns with the key

#### Scenario: Focus on a saved control

- **WHEN** keyboard focus reaches the control of saved content on a list, a photographic card or the Post page
- **THEN** the ring marks it, and the saved background and the filled heart stay recognizable

### Requirement: Focus ring is inside the control and never cut

The focus ring SHALL lie entirely inside the control, in both themes, whether or not the content is saved. On photographs it SHALL be one stroke in the colour of the heart, with the control's background on both sides. On lists and the Post page it SHALL be a dark stroke along the edge and a light stroke within. It SHALL NOT touch the heart or label. It SHALL be whole wherever keyboard focus scrolls the control.

#### Scenario: Focus moves backwards through a list

- **WHEN** keyboard focus moves backwards and scrolls a list row to the edge of the screen
- **THEN** the ring of its favourite control is whole

#### Scenario: Focus reaches the Post action at the edge of the screen

- **WHEN** keyboard focus scrolls the Post action to the side or bottom edge of the screen, at normal or larger text
- **THEN** its ring is whole

#### Scenario: Focus on a photographic card

- **WHEN** keyboard focus reaches the control of a photographic card, also while cards scroll sideways
- **THEN** the ring is whole on the scrim or saved background of the control, and does not touch the image around it

### Requirement: Focus ring contrast

At every point, at rest, hovered or once a press has settled, the focus ring SHALL reach at least 3:1 contrast against the colours it touches. On photographs that is the control's background on both sides. On lists and the Post page it is what surrounds the control, for the outer stroke, or the control's background, for the inner one.

#### Scenario: Focus over a bright photograph

- **WHEN** an unsaved control on a photographic card has keyboard focus and is pressed over a white image
- **THEN** at every point the ring reaches at least 3:1 against the scrim on both sides

#### Scenario: Focus on a saved control over a dark photograph

- **WHEN** a saved control on a photographic card has keyboard focus in the light theme over a dark image
- **THEN** at every point the ring reaches at least 3:1 against the saved background on both sides

#### Scenario: Focus over a detailed photograph

- **WHEN** a control on a photographic card has keyboard focus and is hovered and pressed over an image of small white and black squares
- **THEN** no point of the ring falls below 3:1 against the control's background

### Requirement: Focus changes the control visibly

At every point of the focus ring, at rest, hovered or once a press has settled, one of its strokes SHALL reach at least 3:1 contrast against the same place in the same state without focus.

#### Scenario: Focus on a hovered and pressed control

- **WHEN** a hovered and pressed control receives the focus ring, on any surface
- **THEN** at every point one stroke reaches at least 3:1 against the same control without focus

### Requirement: Control shape follows its container

On a photographic card the corners of the favourite control SHALL be concentric with the card's corner: the control's radius equals the card's radius minus the visible inset between them. This shape SHALL be the same for saved and unsaved content. On list rows the selected background SHALL be a rounded square and SHALL tighten its corners while pressed.

#### Scenario: Cards with different corners

- **WHEN** a standard card and a suggestions carousel item are shown
- **THEN** the control on each has the radius derived from its own card, so the carousel control is rounder

#### Scenario: Saving on a card

- **WHEN** content on a photographic card is saved
- **THEN** the control keeps its corners and only its colours and heart change

### Requirement: Event dates on photographs use a scrim

On photographic cards an event date SHALL be shown on the same scrim as the unsaved favourite control. Its text SHALL reach at least 4.5:1 contrast whatever the image behind it. The displayed dates, times, localization and wrapping SHALL NOT change.

#### Scenario: Event on a bright photograph

- **WHEN** an event date lies over a completely white area of a photograph
- **THEN** its text reaches at least 4.5:1 against the scrim

#### Scenario: Long date with enlarged text

- **WHEN** a date range across years is shown at 2× text
- **THEN** the whole date is readable inside the scrim, and the scrim stays inside the card and does not cover the favourite control

### Requirement: Favourite controls stay accessible

Every favourite control SHALL offer a target of at least 48 × 48 dp, even where its visible background is smaller. It SHALL expose its label, its button role and whether it is selected, and SHALL be activated independently from opening the content. While a control cannot be used, tapping it SHALL NOT open the content or start another change.

#### Scenario: List control without a background

- **WHEN** the user taps the edge of the 48 dp target outside the visible 40 dp background area
- **THEN** the favourite changes and the content is not opened

#### Scenario: Tap while favourites are being updated

- **WHEN** the user taps the favourite control of a list row, card or carousel item while a favourite change is being stored
- **THEN** the content is not opened, no other change starts, and the change in progress completes normally

#### Scenario: Post action target

- **WHEN** the labelled favourite action is shown on the Post page at 1× or 2× text
- **THEN** its target is at least 48 × 48 dp, and the height of the action row does not change

#### Scenario: Screen reader reads saved content

- **WHEN** assistive technology reaches the favourite control of saved content
- **THEN** it exposes the remove-from-favourites label, the button role and the selected state

### Requirement: Post favourite action is an Expressive toggle

The labelled favourite action on the Post page SHALL follow the Material 3 Expressive outlined toggle button, small size. Unsaved it SHALL have no background, a thin outline, an outlined heart and the save label. Saved it SHALL have the shared saved background, no outline, a filled heart and the remove label. While usable its label SHALL reach at least 4.5:1 contrast in both themes. Its label texts and position SHALL NOT change.

#### Scenario: Post is saved

- **WHEN** the user saves a Post with its labelled favourite action
- **THEN** the action takes the saved presentation, including while the save is being stored

#### Scenario: Post is removed from favourites

- **WHEN** the user removes a saved Post with the same action
- **THEN** the action takes the unsaved presentation, including while the removal is being stored

#### Scenario: Enlarged text

- **WHEN** the action is shown at 2× text
- **THEN** its label stays readable on one line inside the button

### Requirement: Post favourite action changes shape

The labelled Post action SHALL have fully rounded ends when unsaved and 12 dp corners when saved. Pressed, it SHALL have 8 dp corners in both cases, without changing its colours, heart or label. Hovered, focused or unavailable, it SHALL keep the corners of its favourite state. The keyboard focus ring SHALL cover the resting outline.

#### Scenario: Action is pressed

- **WHEN** the user presses the action of a saved or an unsaved Post
- **THEN** its corners tighten to the shared pressed shape, and return to those of the current favourite state when the press is cancelled

#### Scenario: Focused action is pressed

- **WHEN** the action has keyboard focus and is pressed
- **THEN** it shows both the focus ring and the pressed corners

#### Scenario: Unavailable action

- **WHEN** a save or a removal is being stored
- **THEN** the action has the corners and outline of the new favourite state, not of a pressed button

### Requirement: Empty Favourites uses the favourite colours

When there are no favourites, the heart on the Favourites screen SHALL use the shared saved background and heart colour. It SHALL stay an outlined, noninteractive illustration, and the message SHALL NOT change.

#### Scenario: No favourites

- **WHEN** Favourites is opened with nothing saved, in the light or dark theme
- **THEN** an outlined heart is shown in the shared colours above the existing message, and it is not a control
