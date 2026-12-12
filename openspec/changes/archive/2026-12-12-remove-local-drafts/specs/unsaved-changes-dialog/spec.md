## MODIFIED Requirements

### Requirement: Shared dialog reports a typed decision only
The shared dialog SHALL offer exactly «Esci senza salvare» and «Annulla», returning `discardAndExit` or `cancel`. The presentation SHALL contain no persistence, navigation policy, ViewModel, Command or repository behavior. Dismissal SHALL grant no affirmative permission.

#### Scenario: Select each decision
- **WHEN** a user activates either choice
- **THEN** only its corresponding typed result returns to the caller
- **AND** the dialog starts no save, upload or database mutation

#### Scenario: Escape Back or barrier dismissal
- **WHEN** the dialog is dismissed without an affirmative choice
- **THEN** the caller treats it as Cancel and the editor stays open
- **AND** dismissal cannot pop the underlying editor

### Requirement: Supporting copy describes the caller's save boundary
The dialog SHALL accept supporting copy that explains that leaving discards unsaved changes and unsaved photo selections. Admin copy SHALL distinguish this from changes already saved remotely.

#### Scenario: Admin reviews the decision
- **WHEN** the Admin dirty-exit dialog opens
- **THEN** the copy explains the loss of unsaved work and the preservation of remotely saved changes

### Requirement: Dialog adapts to all supported window classes
The dialog SHALL use the app's Material 3 Expressive tokens across all supported window classes. Safe insets, bounded readable width, wrapping or stacked actions and scrolling SHALL keep both actions reachable in narrow landscape and with accessibility text scaling.

#### Scenario: Responsive theme and scaling matrix
- **WHEN** the dialog renders at 320, 390, 700, 1000, 1300 and 1700 dp, in light and dark themes, at default and large text scale
- **THEN** title, copy and both actions are readable and reachable without layout exceptions or overflow
- **AND** a 700 by 320 dp landscape viewport retains reachable actions and dismiss controls
