# Spec Delta

## ADDED Requirements

### Requirement: An existing submission opens with its own detail request

Opening an existing submission SHALL request that submission's detail exactly once for the opening. While work from an earlier editor still prevents the request, the editor SHALL show a waiting state with a usable Back and no editing or moderation controls. When the blocking work settles, the request SHALL start without operator action. Waiting SHALL neither release nor cancel the earlier work.

#### Scenario: Reopening after leaving with a pending read
- **WHEN** the operator leaves submission A while its candidate search or preview is pending and opens the same or another submission
- **THEN** the new editor shows the waiting state, then requests its own detail once after the pending read settles, whether that read succeeds or fails
- **AND** it shows only the detail of the submission that was opened

#### Scenario: Reopening after an authority change overtakes entered work
- **WHEN** authority is replaced while a mutation or detail read of submission A is already entered, and the new authority opens the same or another submission
- **THEN** the new editor waits for that work to settle before it requests its detail
- **AND** for the same submission, the detail is requested only after the earlier mutation has settled

#### Scenario: Earlier work never settles
- **WHEN** the earlier work stays pending indefinitely
- **THEN** the editor keeps showing the waiting state, does not repeat requests and lets the operator return to the Dashboard
- **AND** it does not report the earlier work as cancelled or completed

#### Scenario: The waiting editor is no longer current
- **WHEN** the waiting or loading editor is closed, loses authority or is replaced before the earlier work settles
- **THEN** the settlement starts no detail request for the closed editor
- **AND** it changes no field, state or feedback of a later editor

#### Scenario: The initial request fails
- **WHEN** the initial detail request fails after waiting
- **THEN** the existing load failure is shown with its explicit Retry and return, and nothing is retried automatically

## MODIFIED Requirements

### Requirement: Running operations and retained pages are not dirty exits

Admitted mutations and existing local operation barriers SHALL refuse ordinary Editor departure without prompting. Only work admitted by the current editor SHALL count as such a barrier. A detail read before the first detail is available SHALL NOT be a barrier when there is no unsaved work. Only the current successful moderation execution may close its Editor without another dirty decision. Save SHALL leave the Editor open.

#### Scenario: Mutation already admitted
- **WHEN** Back is requested during an admitted mutation
- **THEN** ordinary departure is refused without prompting

#### Scenario: Back during the first detail load
- **WHEN** Back or a supported native Back gesture is requested before the first detail is available, with no unsaved work and no other barrier
- **THEN** the Editor closes without prompting, and the late response changes no later editor
- **AND** opening a submission again follows `An existing submission opens with its own detail request`

#### Scenario: Back during a later detail reload
- **WHEN** Back is requested while a detail that was already available is being read again
- **THEN** ordinary departure is refused without prompting until the read settles

#### Scenario: Earlier editor's work is still pending
- **WHEN** Back is requested in a waiting or new editor while a mutation or read admitted by an earlier editor is still pending
- **THEN** that earlier work does not refuse the departure
- **AND** it keeps its reservation against new operations until it settles

#### Scenario: Progress return
- **WHEN** terminal Progress is dismissed
- **THEN** the same Editor remains without starting a dirty decision

#### Scenario: Moderation closure
- **WHEN** a qualifying moderation execution completes
- **THEN** only a current authorized effect can close its originating Editor
- **AND** covered, repeated or obsolete results cannot authorize another closure

### Requirement: Recovery and operation feedback remains actionable
The workspace SHALL visibly distinguish loading, running operations, recoverable errors, conflicts and uncertain remote-save outcomes. It SHALL prioritize the current allowed recovery step over moderation, retain progress/error information for photos and preserve access to existing recovery choices without implying remote success.

#### Scenario: Recovery or unknown save outcome blocks normal work
- **WHEN** the editor has a conflict, unavailable remote state or unresolved save outcome
- **THEN** a prominent summary explains the blocker and exposes the existing applicable read-back, reload, retry, field-settlement, comparison or return choices
- **AND** no new save/retry is inferred from displaying or expanding recovery information

#### Scenario: Operation runs or fails
- **WHEN** an operation is running or returns a failure
- **THEN** its action shows recognizable progress or actionable error feedback, competing operations retain their existing disabled states and repeated taps do not start duplicate work
- **AND** an error does not clear fields, selected images, confirmed progress or review evidence beyond existing invalidation rules

#### Scenario: Submission is no longer pending
- **WHEN** a moderation request is refused because the submission is no longer pending, including after an earlier moderation response was lost
- **THEN** the feedback says so and tells the operator to return to the list and reopen the submission
- **AND** it names no command that the current screen does not offer, and reopening shows the current remote status
