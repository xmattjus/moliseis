## REMOVED Requirements

### Requirement: Form transition runtime failures stop their boundary
**Reason**: Checkpoint and draft restore are retired. Live transitions still need the same failure and reporting protections.
**Migration**: See `Unexpected failures stop the owning form transition` in this capability.

### Requirement: Replaced Content Submission consumers revoke old callbacks
**Reason**: The remaining transitions use live form state and still need revocation after an asynchronous wait.
**Migration**: See `Replaced Public form consumers revoke old callbacks` in this capability.

### Requirement: Form presentation follows session identity without creating edits
**Reason**: Editor state now follows the live session. Replace the legacy scenario titles alongside the updated behavior.
**Migration**: See `The Public form presents its authoritative session` in this capability.

### Requirement: Form-owned boundaries and form removal are mutually exclusive
**Reason**: Editor state now follows the live session. Replace the legacy scenario titles alongside the updated behavior.
**Migration**: See `The Public form reserves navigation transitions exclusively` in this capability.

### Requirement: Dirty state is visible without changing AppBar geometry
**Reason**: Editor state now follows the live session. Replace the legacy scenario titles alongside the updated behavior.
**Migration**: See `The Public AppBar indicates live unsaved changes` in this capability.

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

## ADDED Requirements

### Requirement: Unexpected failures stop the owning form transition
An unexpected failure in an awaited form transition before handoff SHALL stop further effects and release its reservation. The owning boundary SHALL report the original error and stack once. Obsolete consumers SHALL show no feedback. Assertion failures SHALL remain fail-loud.

#### Scenario: Unexpected failure before submit handoff
- **WHEN** preparation for submit throws before handing off to Progress
- **THEN** the transition starts neither further submission work nor Progress navigation, settles any admitted execution through its owner and releases its reservation without fabricated success

#### Scenario: Unexpected failure during exit or external launch
- **WHEN** the exit confirmation or external-link transition throws before its handoff
- **THEN** there is no further route removal or external launch, the owner reports the original error and stack once, and any obsolete consumer shows no feedback

### Requirement: Replaced Public form consumers revoke old callbacks
Retained form, asset-list and progress consumers SHALL detach the previous owner and observe the replacement. Pending callbacks SHALL require a mounted consumer, the captured owner and the captured current session or transition before feedback, external launch or navigation. Owner replacement SHALL reset owner-bound form presentation even for equal session identifiers without replaying old edits.

#### Scenario: Same State receives a replacement owner
- **WHEN** the form and list receive B while retaining their State objects from A
- **THEN** B notifications update the UI, A notifications do not, forms reflect B and no old listener remains attached at disposal

#### Scenario: Selection warning arrives from old owner
- **WHEN** an asset selection admitted by A finishes after the consumer rebinds to B
- **THEN** no warning, success feedback or asset mutation is attributed to B

#### Scenario: Deferred bootstrap is obsolete
- **WHEN** owner replacement or unmount precedes the form's recovery callback
- **THEN** the obsolete callback starts no recovery and the current owner receives at most one valid bootstrap request

#### Scenario: Transition resumes after owner replacement
- **WHEN** an exit decision or another awaited transition step completes after its captured owner or session becomes obsolete
- **THEN** it starts no further submit work, external launch, route removal or Progress navigation, and releases only its own transition token

### Requirement: The Public form presents its authoritative session
On a logical submission identity change, the form SHALL rebuild its controls from its authoritative in-memory snapshot or authorized Android restoration. Presentation SHALL preserve exact values, including nullable and temporal fields, without replaying old edits. Dirty state SHALL reflect the open form's fields and selected images.

#### Scenario: Late empty restoration leaves the form clean
- **GIVEN** the screen is mounted while Android restoration is pending with an initial identity
- **WHEN** valid restoration adopts an empty form snapshot with absent nullable fields
- **THEN** the empty snapshot remains clean, absent values remain absent and Back exits without confirmation

#### Scenario: Mixed recovered values remain exact
- **WHEN** recovery adopts a different identity containing both populated and absent fields
- **THEN** the form presents those values exactly without synthesizing edits, replacing absent values, or writing a durable copy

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
- **THEN** neither the next form nor its presentation reintroduces those original values

#### Scenario: Real same-session edits remain observable
- **WHEN** the user changes a field while the active identity is unchanged
- **THEN** the existing edit updates the live form and structural difference from its initial in-memory state continues to control dirty state and exit confirmation

### Requirement: The Public form reserves navigation transitions exclusively
Form removal, external launch and submit-to-Progress SHALL share the existing synchronous transition reservation. The first owner keeps user interaction blocked and excludes competitors until handoff, failure or cancellation. Competing Back SHALL start no second exit decision. An owning exit SHALL prevent submission, external launch and Progress navigation.

#### Scenario: Back is denied before handing off to Progress
- **WHEN** a submit transition is admitted and Back commits before the Progress handoff
- **THEN** Back does not remove the form or open an exit dialog, and one admitted execution opens one Progress route

#### Scenario: Back is denied before handing off to an external link
- **WHEN** a Terms or Privacy launch owns the form transition and Back commits before the handoff
- **THEN** Back does not remove the form or open an exit dialog, and the admitted destination launches at most once

#### Scenario: An owning exit prevents late submission
- **WHEN** an exit acquires ownership before a competing submit and removes the form
- **THEN** the competing request starts neither a submit execution nor a Progress route and cannot resume after form removal

#### Scenario: An owning exit prevents a late external launch
- **WHEN** an exit acquires ownership before a competing external launch and removes the form
- **THEN** the competing request does not launch a destination and cannot resume after form removal

#### Scenario: Boundary ownership releases for later Back
- **WHEN** a transition ends without removing the form
- **THEN** later Back evaluates the normal clean-or-dirty policy

### Requirement: The Public AppBar indicates live unsaved changes
The Public AppBar SHALL derive dirty state from edits and selected images in the open form. It SHALL show `Modifiche non salvate` below `Suggerimento` with the existing decorative dot when dirty, and hide it when clean. Preserve AppBar dimensions, Back semantics and content geometry.

#### Scenario: Dirty indicator follows live changes
- **WHEN** the user changes a field or adds a selected image, then returns the form to its initial state
- **THEN** the indicator appears while dirty and disappears when clean without resizing the AppBar
