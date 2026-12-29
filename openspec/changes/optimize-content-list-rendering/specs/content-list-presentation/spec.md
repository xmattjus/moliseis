# content-list-presentation Specification Delta

## Purpose

Define how favourite controls and event dates are presented on content lists, photographic cards and the Post page, so that they stay legible, consistent and accessible without filtering the content behind them.

## ADDED Requirements

### Requirement: Content overlays do not filter what is behind them

Favourite controls and event dates SHALL be painted with ordinary colour composition. No application surface SHALL blur or otherwise filter the content behind a control, label or container.

#### Scenario: Content surfaces are shown

- **WHEN** a list row, grid card, Nearby card or carousel item is shown, with saved or unsaved content
- **THEN** it is rendered without any backdrop filter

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

A favourite control SHALL look selected exactly when its content is a favourite, including an optimistic change that is still being stored. A press SHALL NOT make it look selected.

#### Scenario: Press is cancelled

- **WHEN** the user presses an unsaved control and drags away before releasing
- **THEN** the press feedback ends and the control still looks unsaved

#### Scenario: Save is being stored

- **WHEN** the user saves content and storage has not finished
- **THEN** the control already shows the opaque selected background and the filled heart

#### Scenario: Storage fails

- **WHEN** storing a save or a removal fails
- **THEN** the control returns to its previous appearance and the existing error message is shown

#### Scenario: Save is undone

- **WHEN** the user chooses to undo a save
- **THEN** the control returns to the unsaved appearance of its surface

### Requirement: Interaction states are visible on every surface

Favourite controls SHALL show feedback when pressed, hovered and focused by keyboard, both on lists and on photographs. The focused state SHALL include an outline, not only a tint. A control that cannot be used SHALL look unavailable while still showing whether its content is saved.

#### Scenario: Press on a photographic card

- **WHEN** the user presses an unsaved control on a photographic card
- **THEN** visible feedback appears over the scrim in light and dark themes

#### Scenario: Keyboard focus

- **WHEN** keyboard focus reaches a favourite control
- **THEN** an outline marks it

#### Scenario: Favourites are being updated

- **WHEN** another favourite change or the initial load is in progress
- **THEN** every favourite control has a dimmed heart, rejects activation, and keeps its selected or unsaved background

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

Every favourite control SHALL offer a target of at least 48 × 48 dp, even where its visible background is smaller. It SHALL expose its label, its button role and whether it is selected, and SHALL be activated independently from opening the content.

#### Scenario: List control without a background

- **WHEN** the user taps the edge of the 48 dp target outside the visible 40 dp background area
- **THEN** the favourite changes and the content is not opened

#### Scenario: Screen reader reads saved content

- **WHEN** assistive technology reaches the favourite control of saved content
- **THEN** it exposes the remove-from-favourites label, the button role and the selected state

### Requirement: Post favourite action uses the saved colours

When content is saved, the labelled favourite action on the Post page SHALL show the shared saved background, with its icon, label and outline in the shared heart colour. The label SHALL reach at least 4.5:1 contrast while the action is usable. Its labels, icons, shapes, outline width, unsaved colours and behavior SHALL NOT change.

#### Scenario: Post is saved

- **WHEN** the user saves a Post with its labelled favourite action
- **THEN** the action shows the remove label and the filled heart in the saved colours, including while the save is being stored

#### Scenario: Post is removed from favourites

- **WHEN** the user removes a saved Post with the same action
- **THEN** the action returns to the save label, the outlined heart and its unsaved colours

#### Scenario: Saved action is pressed

- **WHEN** the user presses the action of a saved Post
- **THEN** its corners tighten as before and it keeps the saved colours until the favourite state changes

### Requirement: Empty Favourites uses the favourite colours

When there are no favourites, the heart on the Favourites screen SHALL use the shared saved background and heart colour. It SHALL stay an outlined, noninteractive illustration, and the message SHALL NOT change.

#### Scenario: No favourites

- **WHEN** Favourites is opened with nothing saved, in the light or dark theme
- **THEN** an outlined heart is shown in the shared colours above the existing message, and it is not a control
