# content-submission-navigation-lifecycle Specification

## Purpose

Define single-flight exit, external navigation and submission progress for the route-owned Public form.

## Requirements

### Requirement: Asset feedback belongs to an accepted execution
Asset selection warnings SHALL be emitted at most once for the caller's own accepted successful terminal outcome while owner and session remain current. Ignored requests, retained values, joined waiters and disposal SHALL NOT imply success. Existing generic oversized and capacity wording SHALL remain free of file names.

#### Scenario: Duplicate tap has no duplicate warning
- **WHEN** selection is already pending and another add tap is ignored
- **THEN** at most the original accepted execution can produce one warning and no second picker opens

#### Scenario: Retired session warning is stale
- **WHEN** a picker request completes after its session was retired
- **THEN** it creates neither assets nor warning feedback for the fresh session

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
