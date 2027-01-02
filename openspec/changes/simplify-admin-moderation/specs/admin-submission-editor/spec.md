# Spec Delta

## ADDED Requirements

### Requirement: Imported submissions show their origin

The editor SHALL mark a submission that comes from an external source. The mark SHALL be information only: it SHALL add no decision and no condition to Save, Publish or Reject.

#### Scenario: Imported submission is opened
- **WHEN** the operator opens an imported submission, pending or handled
- **THEN** the editor shows that it was imported, and offers the same decisions as for any other submission in that status

#### Scenario: Event type of an imported submission
- **WHEN** the operator edits a pending imported submission
- **THEN** the event type is locked and the start date is required

#### Scenario: Technical details are opened
- **WHEN** the operator opens the technical details
- **THEN** available identifiers and timestamps are readable under the same authorization and private-data access rules
- **AND** no contributor name or email is shown, because submissions no longer hold them

### Requirement: A blocked editor explains the block

When the state of the remote submission prevents saving, photo changes or moderation, the editor SHALL show why and SHALL offer the step that can end the block, or the return to the list when none can. The refusal, the explanation and the offered step SHALL always agree.

#### Scenario: Photo association is refused for good
- **WHEN** a Save ends because the server refuses a photo and says that the submission is missing, is no longer pending or has no room for it
- **THEN** changes stay blocked, the message explains that the remote state must be read again, and both the reload and the return to the list are offered

#### Scenario: Confirmation read fails after a Save
- **WHEN** fields and photos are saved but the final read of the submission fails
- **THEN** the editor says that the Save is partial and that the remote state must be read again, and offers the reload

#### Scenario: Block ends
- **WHEN** a new read or an explicit choice makes the submission editable again
- **THEN** the explanation disappears in the same update that allows the changes

### Requirement: A photo change without an answer is checked before moderation

A photo change whose request may have reached the server and whose answer is missing or unusable SHALL count as unknown, not as refused. Nothing that the operator does locally, including removing the selected photo, SHALL end the doubt. While it lasts, Publish and Reject SHALL be unavailable. A successful replay of the same association or a new read of the submission SHALL end it. A change that the server refused, or that was never sent, SHALL leave no doubt.

#### Scenario: Photo with a lost association is removed from the editor
- **WHEN** the association of a selected photo ends without an answer and the operator then removes that photo
- **THEN** changes are blocked, the message explains that a photo change may have been applied, and the reload and the return to the list are offered
- **AND** after the reload the photos that the server has are shown, and moderation follows the ordinary rules

#### Scenario: Lost association is retried
- **WHEN** the operator retries the Save while the photo is still selected
- **THEN** the association is replayed with the same upload, and its confirmation makes moderation available again
- **AND** a later refusal of the same photo does not prove that the earlier request had no effect

#### Scenario: Immediate photo change has no answer
- **WHEN** adding or deleting a photo of a saved submission ends without an answer, also because of an unexpected error
- **THEN** the same block applies at once, and the unexpected error is still reported as it is, once

#### Scenario: Photo change is refused or never sent
- **WHEN** the server refuses a photo change before writing, or the photo was never sent
- **THEN** no reload is required because of it, and a selected photo can be removed as usual

#### Scenario: Publication names the reviewed photos
- **WHEN** the operator asks to publish
- **THEN** the confirmation says how many photos will be published, and the request carries exactly the photos that the editor shows
- **AND** if the server answers that the photos changed, nothing is published, and the editor asks for a reload before another decision

### Requirement: Save Progress describes the last known outcome

After a Save that ended with an unexpected error, Save Progress SHALL show that error until a later read of the remote outcome ends. It SHALL then describe what the read found: saved, saved with work left in the editor, changed by somebody else, or still unknown. The record of the error SHALL stay, and it SHALL NOT be reported again.

#### Scenario: Read confirms a Save that ended with an unexpected error
- **WHEN** an Update ends with an unexpected error and reading back finds its fields saved
- **THEN** Save Progress says that the submission is saved, and mentions photos or later edits that are still to be saved

#### Scenario: Read does not settle the outcome
- **WHEN** reading back finds the earlier version or fails
- **THEN** Save Progress says that the remote outcome is still to be verified
- **AND** if the read itself ends with an unexpected error, Save Progress keeps showing an unexpected error

### Requirement: Field recovery cannot revive moderation confirmations

Accepting remote fields or preserving local fields against a new baseline SHALL invalidate every open moderation confirmation. No recovery action SHALL replay moderation.

#### Scenario: Recovery with an open confirmation
- **WHEN** recovery changes the accepted field baseline while an older moderation confirmation remains open
- **THEN** its captured callback cannot execute moderation or close the editor as a successful old operation

### Requirement: Primary action follows the state of the submission
The decision area SHALL emphasize one appropriate next action while retaining applicable secondary actions and existing admission rules. Priority SHALL be running/recovery state, new or unsaved work, then publication. Workflow offering, interactive prerequisites and current command admission SHALL remain distinct. Backend acceptance remains authoritative.

#### Scenario: New submission
- **WHEN** a new submission is editable
- **THEN** Create is the primary action and publication/rejection are unavailable
- **AND** invalid input remains subject to existing Save validation

#### Scenario: Pending work is unsaved
- **WHEN** a pending submission has unconfirmed fields or selected image work
- **THEN** Save is primary when admitted, with an explanation that moderation requires saved work
- **AND** publication and rejection cannot bypass existing dirty guards

#### Scenario: Clean submission is ready to publish
- **WHEN** a clean pending submission is eligible for publication, imported or not
- **THEN** the appropriate event/place publication action is primary and Reject and Save remain secondary where applicable
- **AND** publication invokes the existing confirmation and readiness checks separately from Save

#### Scenario: Publication category is missing
- **WHEN** a clean pending submission that offers publication lacks a concrete publication category
- **THEN** publication stays disabled with guidance to select and save a category
- **AND** category editing is easy to locate and rejection retains its independent eligibility

#### Scenario: Save is invoked from either layout
- **WHEN** the user selects Save or Create and existing validation and admission succeed
- **THEN** the current Editor opens local Save Progress for the exact execution, subject to presentation retirement, and terminal dismissal retains the same Editor
- **AND** no automatic publication, remote auto-save or combined Save-and-Publish behavior is introduced

### Requirement: Workspace presentation follows the current editorial state

The workspace SHALL render the comparison of local and remote fields from existing authorized state, without changing command eligibility or validation ownership.

#### Scenario: Failed Save feedback is corrected
- **WHEN** a relevant field changes after ordinary Save fails validation
- **THEN** outdated summary feedback is retired while unrelated notifications preserve meaningful feedback
- **AND** ordinary retry revalidates all existing requirements and captured continuation retains its bypass

#### Scenario: Short decision viewport retains usable alternatives
- **WHEN** compact or expanded decisions coexist with keyboard insets and enlarged text
- **THEN** feasible layouts keep primary decisions and blocking messages visible while reserving an editing viewport, with complete 48-pixel alternatives and isolated secondary scrolling
- **AND** when height is genuinely insufficient, a visible accessible "Decisioni" control opens the complete independently scrollable decision surface; primary and secondary targets remain sequentially reachable without requiring simultaneous visibility
- **AND** returning to content preserves form state, typed drafts and focus intent; invalid-Save navigation reveals actual reachable fields after closing that surface
- **AND** keyboard disappearance/reappearance does not unexpectedly close or reopen a deliberately selected surface

#### Scenario: Staged thumbnail rebuilds or changes owner
- **WHEN** ordinary edits, notifications or upload receipts rebuild the same selected-photo thumbnail
- **THEN** the rebuild performs no repeated file integrity I/O and retains the decode target adjusted to the device pixel ratio
- **AND** live selection, validation and upload behavior remain unchanged
- **AND** replacing the file, changing the owner or activation, or removing the photo invalidates the pending preview. An obsolete completion cannot expose another owner's media, and existing verification and private-media access boundaries continue to apply
- **AND** if the selected file is unavailable, the editor shows the error state and lets the operator replace the photo by picking again, as specified by `image-presentation`

## MODIFIED Requirements

### Requirement: Editor readiness and operation evidence belong to one installed context

Editor readiness, private publication and work admission SHALL agree on the exact installed activation and its account, stable editing session and target. A failed, refused, superseded or retired attempt SHALL confer no readiness or operation authority. Reuse SHALL require a coherent installed context. Equal identifiers alone SHALL never revive obsolete runtime authority.

#### Scenario: An interrupted replacement is retried
- **GIVEN** A was installed and a selection for B started initialization
- **WHEN** B's source retires before installation and its physical initialization completes, even without a successor selection
- **THEN** that attempt cannot install or publish B or lend A's evidence to B
- **AND** reopening B must successfully establish its own context before exposing ready state, without consuming A's retained work or barriers on refusal or failure

#### Scenario: Evidence qualifies an operation
- **WHEN** rendering or admitting an operation depends on remote detail, status, exact version, contributor, metadata, assets or capacity, recovery observations or receipt qualification
- **THEN** the target and required evidence agree with the installed activation and editor identity, regardless of which presentation fields were reset
- **AND** delayed observations cannot affect a different activation and failed reads preserve eligible partial observations and previously accepted evidence under their existing rules
- **AND** a remote observation alone does not become an accepted remote baseline, and field-only local work or Create has no remote-detail prerequisite

#### Scenario: Create adopts its remote target during Save
- **WHEN** a confirmed Create adopts a remote target
- **THEN** the same account and open editor retain current fields, newer typing, selected images and in-memory receipts
- **AND** old target-bound callbacks and incompatible evidence become obsolete. Only the legitimate admitted Save continuation and newly qualified context can act on the adopted target
- **AND** Progress retains the same admitted execution and a later Update obtains its own qualifying target evidence

### Requirement: An existing submission opens with its own detail request

Each opening of an existing submission SHALL admit at most one automatic detail request, only for the current authorized editor. While earlier work blocks admission and the execution owner has not stopped, the editor SHALL show a waiting state with usable Back and no editing or moderation controls. Admission SHALL proceed automatically once unblocked. Waiting SHALL neither release nor cancel earlier work. Explicit Retry and recovery requests SHALL retain their admission rules.

#### Scenario: Reopening after leaving with a pending read
- **WHEN** the operator leaves submission A while its detail read is pending and opens the same or another submission with an execution owner that has not stopped
- **THEN** the new editor shows the waiting state while work blocks admission, then requests its own detail once after all earlier work settles, regardless of earlier success or failure, if it remains current and the execution owner has not stopped
- **AND** it shows only the detail of the submission that was opened

#### Scenario: Reopening after an authority change overtakes entered work
- **WHEN** authority is replaced while a mutation or detail read of submission A is already entered, and the new authority opens the same or another submission with an execution owner that has not stopped
- **THEN** the new editor waits for all earlier work to settle before it requests its detail, provided it remains current and the execution owner has not stopped
- **AND** for the same submission, the detail is requested only after the earlier mutation has settled

#### Scenario: Nothing is pending
- **WHEN** a current authorized editor opens an existing submission, no earlier work is pending and the execution owner has not stopped
- **THEN** its detail request is admitted at once without an operator action, and enters the repository once unless the editor is retired before entry

#### Scenario: Several earlier operations are pending
- **WHEN** several editors were opened one after another before the operation admitted by the first one settled, and the last editor remains current and the execution owner has not stopped
- **THEN** only that operation is pending, because one operation is admitted at a time, also across openings
- **AND** the last editor's detail request is admitted after it settles, and only once. The editors in between never request theirs

#### Scenario: Earlier work never settles
- **WHEN** the earlier work stays pending indefinitely while the editor remains current and the execution owner has not stopped
- **THEN** the editor keeps showing the waiting state, does not repeat requests and lets the operator return to the Dashboard
- **AND** it does not report the earlier work as cancelled or completed

#### Scenario: The editor is retired while waiting
- **WHEN** the waiting editor is closed, loses authority or is replaced before its request is admitted
- **THEN** no detail request is ever admitted for it
- **AND** the later settlement publishes no data, error or effect of the earlier work, but it can make a current successor's own request admissible

#### Scenario: The editor is retired after its request was admitted
- **WHEN** the editor is closed, loses authority or is replaced after its detail request was admitted
- **THEN** a request that has not entered the repository never enters it, and one that has entered settles privately without publishing data, errors or effects to a later editor
- **AND** a later editor waits for that settlement if the earlier work is still pending when it opens and the execution owner has not stopped

#### Scenario: The execution owner has stopped
- **WHEN** an assertion has stopped the execution owner and an existing submission has no available detail, whether it is being opened or its first read ended that way
- **THEN** the editor states that editing has stopped and that the app must be restarted, and offers a usable Back
- **AND** it does not describe the ended execution as still running, promise an automatic start or attempt recovery

#### Scenario: The initial request fails
- **WHEN** the initial detail request ends with an expected failure or a handled runtime error after waiting, while the editor remains current and the execution owner has not stopped
- **THEN** the existing load failure is shown with its explicit Retry and return, and nothing is retried automatically

## REMOVED Requirements

### Requirement: Field recovery cannot revive moderation evidence
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Field recovery cannot revive moderation confirmations" replaces it.

### Requirement: Primary action reflects current editorial work
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Primary action follows the state of the submission" replaces it.

### Requirement: Remediated presentation reflects current editorial meaning
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Workspace presentation follows the current editorial state" replaces it.

### Requirement: Verification emphasizes consequential source information
**Reason**: Source versions, comparison and acknowledgement are removed.
**Migration**: "Imported submissions show their origin" keeps the origin mark and the technical details.
