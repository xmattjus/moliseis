# Spec Delta

## ADDED Requirements

### Requirement: An existing submission opens with its own detail request

Each opening of an existing submission SHALL admit at most one automatic detail request, and only for the current authorized editor. While earlier work prevents admission, the editor SHALL show a waiting state with a usable Back and no editing or moderation controls. Once nothing blocks it, admission SHALL need no operator action. Waiting SHALL neither release nor cancel earlier work. Explicit Retry and recovery requests SHALL keep their own admission rules.

#### Scenario: Reopening after leaving with a pending read
- **WHEN** the operator leaves submission A while its candidate search or preview is pending and opens the same or another submission
- **THEN** the new editor shows the waiting state, then requests its own detail once after the pending read settles, whether that read succeeds or fails
- **AND** it shows only the detail of the submission that was opened

#### Scenario: Reopening after an authority change overtakes entered work
- **WHEN** authority is replaced while a mutation or detail read of submission A is already entered, and the new authority opens the same or another submission
- **THEN** the new editor waits for that work to settle before it requests its detail
- **AND** for the same submission, the detail is requested only after the earlier mutation has settled

#### Scenario: Nothing is pending
- **WHEN** a current authorized editor opens an existing submission, no earlier work is pending and the execution owner has not stopped
- **THEN** its detail request is admitted at once without an operator action, and enters the repository once unless the editor is retired before entry

#### Scenario: Several earlier operations are pending
- **WHEN** more than one operation of an earlier editor is still pending and they settle in any order
- **THEN** the detail request is admitted only after the last of them settles, and only once

#### Scenario: Earlier work never settles
- **WHEN** the earlier work stays pending indefinitely
- **THEN** the editor keeps showing the waiting state, does not repeat requests and lets the operator return to the Dashboard
- **AND** it does not report the earlier work as cancelled or completed

#### Scenario: The editor is retired while waiting
- **WHEN** the waiting editor is closed, loses authority or is replaced before its request is admitted
- **THEN** no detail request is ever admitted for it
- **AND** the later settlement publishes no data, error or effect of the earlier work, but it can make a current successor's own request admissible

#### Scenario: The editor is retired after its request was admitted
- **WHEN** the editor is closed, loses authority or is replaced after its detail request was admitted
- **THEN** a request that has not entered the repository never enters it, and one that has entered settles privately without publishing data, errors or effects to a later editor
- **AND** a later editor waits for that settlement as for any other earlier work

#### Scenario: The execution owner has stopped
- **WHEN** an assertion has stopped the execution owner and an existing submission has no available detail, whether it is being opened or its first read ended that way
- **THEN** the editor states that editing has stopped and that the app must be restarted, and offers a usable Back
- **AND** it does not describe the ended execution as still running, promise an automatic start or attempt recovery

#### Scenario: The initial request fails
- **WHEN** the initial detail request fails after waiting
- **THEN** the existing load failure is shown with its explicit Retry and return, and nothing is retried automatically

## MODIFIED Requirements

### Requirement: Dashboard opens one local Editor

The app SHALL retain one active editing session. Dashboard alone SHALL admit one Editor selection at a time, including New and Edit. Another Editor SHALL open only after the previous one departs. Create adoption SHALL keep the same open editor.

#### Scenario: Competing Dashboard selections
- **WHEN** two Editor openings compete before the first route is installed
- **THEN** only one selection owns opening, and refusal, failure, return or retirement releases its reservation as applicable

#### Scenario: A subsequent selection
- **WHEN** an Editor departs and Dashboard admits a different selection
- **THEN** it opens at most one Editor for that selection subject to the existing unsettled-work and dirty-field barriers. Unsaved fields require an explicit successful exit decision before replacement
- **AND** unsettled work of the departed Editor delays the new Editor's operations, not its opening

#### Scenario: Ordinary reopen and initialization retry
- **WHEN** an authorized selection reopens a submission or retries failed initialization
- **THEN** the editor loads the server's current row and holds no state from an earlier editor
- **AND** installing or replacing the editing context starts no remote work by itself. Only the current authorized editor requests the detail, as defined in `An existing submission opens with its own detail request`

### Requirement: Running operations and retained pages are not dirty exits

Only the current editor's admitted mutations and existing local barriers SHALL refuse ordinary Editor departure, without prompting. A detail read SHALL be a barrier only until it ends. A read admitted before any detail was available SHALL be one only while there is unsaved work. Only the current successful moderation execution may close its Editor without another dirty decision. Save SHALL leave the Editor open.

#### Scenario: Mutation already admitted
- **WHEN** Back is requested during an admitted mutation
- **THEN** ordinary departure is refused without prompting

#### Scenario: Back during the first detail load
- **WHEN** Back or a supported native Back gesture is requested before the first detail is available, with no unsaved work and no other barrier
- **THEN** the Editor closes without prompting, and the late response changes no later editor
- **AND** opening a submission again follows `An existing submission opens with its own detail request`

#### Scenario: The first detail is published before its read settles
- **WHEN** the first detail is published while its read has not yet settled, including during a Back gesture
- **THEN** the read is still the first one and Back stays available without interruption while there is no unsaved work and no other barrier

#### Scenario: Back during a later detail reload
- **WHEN** Back is requested while a detail that was already available is being read again
- **THEN** ordinary departure is refused without prompting until the read settles

#### Scenario: A detail read ends unexpectedly
- **WHEN** a first or later detail read ends with an unexpected error or an assertion
- **THEN** the ended read no longer refuses departure, and the original error keeps its stack trace and existing single report or fail-loud behavior
- **AND** after an unexpected error the existing explicit Retry remains available

#### Scenario: Fields change during a later reload
- **WHEN** the operator edits a field while a later detail reload is pending and the reload then ends with any outcome
- **THEN** the edit is kept, and Back asks for the usual decision about unsaved work instead of being refused

#### Scenario: An obsolete read ends
- **WHEN** a detail read of a retired editor ends while a later editor has its own pending read
- **THEN** the later editor's read, barriers and state do not change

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
