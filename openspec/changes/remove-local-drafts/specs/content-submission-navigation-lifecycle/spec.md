## REMOVED Requirements

### Requirement: Removing a dirty form route requires one explicit exit decision
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Dirty state excludes durable staged assets
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: External form boundaries checkpoint current dirty data
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: A validated submission crosses one durable single-flight transition
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Confirmed remote success retires the local session before normal success
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Subplan 3 reuses earlier hardening without claiming release readiness
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Progress navigation reflects operation state without owning draft policy
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry.

### Requirement: Progress distinguishes neutral and both failure kinds
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry.

## MODIFIED Requirements

### Requirement: Dirty state is visible without changing AppBar geometry
The Public AppBar SHALL derive dirty state from edits and selected images in the open form. It SHALL show `Modifiche non salvate` below `Suggerimento` with the existing decorative dot when dirty, and hide it when clean. Preserve AppBar dimensions, Back semantics and content geometry.

#### Scenario: Dirty indicator follows checkpoint state
- **WHEN** the user changes a field or adds a selected image, then returns the form to its initial state
- **THEN** the indicator appears while dirty and disappears when clean without resizing the AppBar

### Requirement: Form-owned boundaries and form removal are mutually exclusive
Form removal, external launch and submit-to-Progress SHALL share the existing synchronous transition reservation. The first owner excludes competitors until its handoff, failure or cancellation. Competing Back SHALL start no second exit decision. An owning exit SHALL prevent submission, external launch and Progress navigation.

#### Scenario: Back is denied during a pre-submit checkpoint
- **WHEN** a submit transition is admitted and Back commits before the Progress handoff
- **THEN** Back does not remove the form or open an exit dialog, and one admitted execution opens one Progress route

#### Scenario: Back is denied during an external checkpoint
- **WHEN** a Terms or Privacy launch owns the form transition and Back commits before the handoff
- **THEN** Back does not remove the form or open an exit dialog, and the admitted destination launches at most once

#### Scenario: An owning exit prevents late submission
- **WHEN** an exit acquires ownership before a competing submit and removes the form
- **THEN** the competing request starts neither a submit execution nor a Progress route

#### Scenario: An owning exit prevents a late external launch
- **WHEN** an exit acquires ownership before a competing external launch and removes the form
- **THEN** the competing request does not launch a destination

#### Scenario: Boundary ownership releases for later Back
- **WHEN** a transition ends without removing the form
- **THEN** later Back evaluates the normal clean-or-dirty policy

### Requirement: Form presentation follows session identity without creating edits
On a logical submission identity change, the form SHALL rebuild its controls from its authoritative in-memory snapshot or authorized Android restoration. Presentation SHALL preserve exact values, including nullable and temporal fields, without replaying old edits. Dirty state SHALL reflect the open form's fields and selected images.

#### Scenario: Late empty persisted adoption preserves clean recovery
- **GIVEN** the screen is mounted while Android restoration is pending with an initial identity
- **WHEN** valid restoration adopts an empty form snapshot with absent nullable fields
- **THEN** the empty snapshot remains clean, absent values remain absent and Back exits without confirmation

#### Scenario: Mixed recovered values remain exact
- **WHEN** recovery adopts a different identity containing both populated and absent fields
- **THEN** the form presents those values exactly without synthesizing edits, replacing absent values, or persisting the recovered draft

#### Scenario: Retirement beneath progress preserves the fresh snapshot
- **GIVEN** the real form screen remains mounted beneath progress
- **WHEN** submit is acknowledged and the live form resets
- **THEN** the new identity's canonical fresh snapshot remains empty and clean before navigation, without values or edits replayed from the submitted session

#### Scenario: Successful Home uses the clean exit policy
- **WHEN** the user activates `Torna alla home` after the in-memory reset
- **THEN** Home is reached without an unsaved-changes dialog or another identity rotation

#### Scenario: Back and new suggestion reveal only the fresh session
- **WHEN** Back or `Nuovo suggerimento` removes progress after the in-memory reset
- **THEN** the revealed form presents the fresh session, including empty contact fields, unchecked terms and fresh temporal controls, without an unsaved-changes indicator or additional lifecycle work

#### Scenario: Recovered contact values cannot return after retirement
- **GIVEN** a recovered session originally has populated author and contact fields
- **WHEN** that session is submitted successfully and retired
- **THEN** neither the next draft nor its presentation reintroduces those original values

#### Scenario: Real same-session edits remain observable
- **WHEN** the user changes a field while the active identity is unchanged
- **THEN** the existing edit updates the draft and structural difference from its initial in-memory state continues to control dirty state and exit confirmation
