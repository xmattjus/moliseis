# content-submission-draft-persistence Specification

## Purpose

Provide deterministic local persistence, recovery, dirty-state, identity, and discard guarantees for one logical Content Submission draft session.

## Requirements

### Requirement: Draft mutations require an explicit checkpoint to persist
An effective Content Submission form mutation SHALL update and emit the in-memory draft without immediately or eventually writing local draft storage. The system SHALL provide one explicit, awaitable ordinary checkpoint operation that captures the current immutable draft snapshot, skips persistence when that snapshot equals the checkpoint baseline, awaits the existing local draft save boundary, and returns its `Result<void>` outcome. On success, the checkpoint baseline SHALL advance to the captured snapshot that was written; on failure, it SHALL remain unchanged.

#### Scenario: Form mutation does not persist implicitly
- **WHEN** a form setter makes an effective change and execution advances beyond the former three-second autosave interval
- **THEN** the emitted in-memory state contains the change, the session is dirty, and local draft save has not been called

#### Scenario: Explicit checkpoint persists the captured snapshot
- **WHEN** a dirty session explicitly awaits a checkpoint and local persistence succeeds
- **THEN** exactly one save contains the captured draft content and client submission identity, the successful result is returned, and that persisted snapshot becomes the checkpoint baseline

#### Scenario: Clean checkpoint is a no-op
- **WHEN** the current snapshot already equals the checkpoint baseline and a checkpoint is requested
- **THEN** the operation returns success without calling local draft save

#### Scenario: Failed checkpoint preserves the previous baseline
- **WHEN** a dirty snapshot is checkpointed and local persistence returns an error
- **THEN** the same error result is returned, no checkpoint baseline is advanced, and the current session remains dirty with the same client submission identity

#### Scenario: Mutation during checkpoint remains unsaved
- **WHEN** snapshot A starts checkpointing, the in-memory draft changes to snapshot B before A finishes, and persistence of A succeeds
- **THEN** A becomes the checkpoint baseline, B remains the current in-memory snapshot, and the session remains dirty

### Requirement: Dirty state is derived from structural draft snapshots
The system SHALL expose `hasUnsavedChanges` as structural inequality between the current immutable draft snapshot and its checkpoint baseline. The comparison SHALL include all persisted draft content and `clientSubmissionId`; individual setters SHALL NOT maintain a separate mutable dirty flag. A fresh session, a valid recovered session, and a newly created session after successful discard SHALL establish their current snapshot as the clean baseline.

#### Scenario: Fresh session starts clean without persistence
- **WHEN** a genuinely new Content Submission session is created
- **THEN** its current snapshot equals its checkpoint baseline, `hasUnsavedChanges` is false, and no local draft write occurs

#### Scenario: Effective mutation makes the session dirty
- **WHEN** a setter changes any structurally compared draft value
- **THEN** the current snapshot differs from its checkpoint baseline and `hasUnsavedChanges` is true

#### Scenario: Semantically unchanged setter preserves dirty state
- **WHEN** a setter produces a snapshot structurally equal to the current snapshot
- **THEN** `hasUnsavedChanges` retains the value implied by comparison with the existing checkpoint baseline and no persistence occurs

#### Scenario: Successful checkpoint makes only its matching snapshot clean
- **WHEN** a checkpoint succeeds and the current snapshot still equals the snapshot that was persisted
- **THEN** `hasUnsavedChanges` becomes false

### Requirement: Each logical local submission has a stable client identity
The local draft-session lifecycle SHALL give every fresh logical Content Submission session one secure-random, UUID-v4-compatible `clientSubmissionId` and SHALL persist it with the draft when that session is checkpointed. The submission repository SHALL propagate the supplied identity and SHALL NOT generate or replace it. The identifier SHALL remain distinct from the fixed ObjectBox entity ID and any backend row ID, and SHALL remain unchanged throughout edits, local checkpoints, checkpoint failures, Cloudinary failures, final-submission failures, local-finalization retries, process restart, and valid draft recovery. Creating a session solely to open an untouched form SHALL NOT persist the identifier. Every final public submission request SHALL carry that exact value as `client_submission_id`. The backend SHALL persist it as the authenticated user's idempotency key so retry after an ambiguous acknowledgement resolves to the first committed submission without creating a duplicate. The identifier SHALL rotate only after successful local retirement creates a fresh logical session.

#### Scenario: Fresh identity is valid and not persisted by creation
- **WHEN** a fresh session is created and no effective form mutation or explicit persistence action occurs
- **THEN** it has a UUID-v4-compatible client submission identity, starts clean, and performs no local or remote write

#### Scenario: Identity survives edits and repeated checkpoint attempts
- **WHEN** one logical session is edited and undergoes successful checkpoints, failed checkpoints, or retry checkpoints
- **THEN** every in-memory and persisted snapshot for that session carries exactly the identity generated when the session began

#### Scenario: Client identity is not an ObjectBox record key
- **WHEN** the logical session is saved repeatedly
- **THEN** the existing single-draft record is replaced using the fixed local entity strategy while `clientSubmissionId` remains persisted as draft data

#### Scenario: Remote submission remains unchanged
- **WHEN** the hardened remote submit flow constructs or sends a submission
- **THEN** its established content and asset fields and server-owned authenticated user identity remain unchanged while the request additionally carries the same local session identity as `client_submission_id`

#### Scenario: Final submission carries the stable identity
- **WHEN** the client sends the final public submission request for a prepared logical session
- **THEN** the repository propagates that session's exact `clientSubmissionId` as `client_submission_id` without generating a replacement or sending it as an authenticated user ID or backend row ID

#### Scenario: Retryable failures retain the identity
- **WHEN** checkpointing, Cloudinary upload, final submission, acknowledgement delivery, or local finalization fails retryably
- **THEN** every later remote attempt or finalization-only retry for that logical session retains the same client identity

#### Scenario: Successful retirement rotates the identity once
- **WHEN** the backend has created or replayed a valid acknowledgement and local session retirement later succeeds
- **THEN** the completed identity is retired and exactly one different valid identity represents the fresh session

#### Scenario: Client identity does not yet guarantee backend deduplication
- **WHEN** only the Subplan 4 compatibility-field behavior is deployed
- **THEN** the client does not infer that the field was persisted or that duplicate final submissions are prevented

#### Scenario: Client identity prevents duplicate backend submissions
- **WHEN** Subplan 5 is deployed and the same authenticated user retries a final request carrying an identity that has already committed
- **THEN** the backend returns the original submission identifier without creating another submission, asset set, or quota charge

### Requirement: Valid persisted draft state and identity recover together
Initialization SHALL use the existing local draft load boundary. When a valid persisted draft is returned, the system SHALL restore its content and exact `clientSubmissionId`, establish that recovered snapshot as the checkpoint baseline, expose a clean session, and perform no automatic persistence. A persisted row without a valid client submission identity is unsupported legacy data and SHALL fall back without crashing to a fresh clean session with a new identity; recovery SHALL NOT migrate, backfill, delete, or automatically rewrite that row.

#### Scenario: Valid draft recovery is clean and non-writing
- **WHEN** initialization loads a valid persisted draft with a known client submission identity
- **THEN** the exact content and identity are restored together, `hasUnsavedChanges` is false, and local draft save is not called

#### Scenario: Recovered identity continues across later checkpoints
- **WHEN** a recovered session is edited and explicitly checkpointed
- **THEN** the checkpoint writes the recovered client submission identity rather than generating a replacement

#### Scenario: Legacy row falls back safely
- **WHEN** initialization encounters an otherwise readable fixed-ID draft row whose client submission identity is absent or invalid
- **THEN** initialization completes without exposing the legacy content as a current session, creates a fresh clean session with a new valid identity, and performs no save, clear, migration, or backfill

#### Scenario: Next dirty checkpoint replaces unsupported legacy shape
- **WHEN** the fresh fallback session is effectively edited and explicitly checkpointed after unsupported legacy recovery
- **THEN** the normal fixed-ID save writes the current draft shape and its new identity without a special migration path

### Requirement: Explicit discard retires a session only after persisted clear succeeds
An explicit discard SHALL await the existing local draft clear boundary before abandoning the current in-memory submission. Only a successful clear SHALL reset form state and selected in-memory assets, clear transient validation state, retire the old client submission identity, create a fresh identity, and establish the fresh empty snapshot as clean. A failed clear SHALL return the repository error and preserve the current form state, assets, checkpoint baseline, dirty state, and client submission identity.

#### Scenario: Successful discard clears before rotating identity
- **WHEN** discard is requested and local draft clear remains pending
- **THEN** the current form, assets, dirty state, and identity remain unchanged until clear succeeds

#### Scenario: Successful discard creates a fresh clean session
- **WHEN** local draft clear succeeds
- **THEN** the persisted fixed-ID draft is absent before the old identity is retired, the in-memory form and assets are empty, a different valid identity represents the new session, and `hasUnsavedChanges` is false

#### Scenario: Failed discard preserves the current session
- **WHEN** local draft clear returns an error
- **THEN** discard returns that error, the current form and assets remain available, the client submission identity does not rotate, and dirty state remains derived from the unchanged current snapshot and checkpoint baseline

#### Scenario: Clear removes draft content and identity together
- **WHEN** a persisted current-format draft is successfully discarded and local storage is loaded afterward
- **THEN** neither its draft content nor its client submission identity is returned

### Requirement: Supported draft recovery preserves temporal mode and civil dates
An otherwise-supported draft SHALL checkpoint and restore its temporal mode, initial civil date, and optional final civil date together with its existing content and client identity. Missing mode in a previously valid draft SHALL recover as false; missing/invalid identity and unsupported pre-schema shapes SHALL retain their existing fallback rules. A final civil date SHALL survive restore even when switching back to timed leaves the start unresolved and no final instant can yet be persisted. Dates derivable from persisted instants SHALL use Europe/Rome. Recovery SHALL remain non-writing and establish the restored structural snapshot as clean.

#### Scenario: Previously valid timed draft has no mode field
- **WHEN** a supported persisted draft with a valid client identity omits the new mode
- **THEN** recovery uses false, preserves its supported temporal values and identity, and performs no migration or automatic write

#### Scenario: All-day single-day and multi-day drafts restore
- **WHEN** either all-day shape is checkpointed and the session restarts
- **THEN** recovery preserves true, the exact civil dates and canonical bounds, and the same client identity as a clean baseline

#### Scenario: Unresolved timed transition retains a final civil date
- **WHEN** an all-day multi-day draft switches back to timed and is checkpointed before choosing a new start time
- **THEN** restore retains both civil dates, false mode, and unresolved start without inventing a time or losing the final date

#### Scenario: Unsupported legacy identity is still unsupported
- **WHEN** a persisted row lacks a valid client identity even if its new mode is absent
- **THEN** the existing fresh-clean-session fallback remains in force without recovering or rewriting that unsupported row

### Requirement: Temporal edits participate in structural checkpoint and captured submission
Mode and final-civil-date changes SHALL participate in immutable draft equality, dirty-state derivation, explicit checkpointing, and captured submission content. Editing SHALL NOT introduce implicit persistence or rotate the logical client identity. Submitting a restored all-day draft SHALL not require a start clock selection; a restored unresolved timed draft SHALL require a new time and reconstruct its retained final bound before submission.

#### Scenario: Toggle is dirty until explicit checkpoint
- **WHEN** a supported mode toggle changes the temporal snapshot
- **THEN** the session is dirty without a local write and the existing explicit checkpoint success/failure rules apply to the captured mode and dates

#### Scenario: Restored all-day draft submits without a time
- **WHEN** a restored otherwise-valid all-day draft crosses the established durable submission boundary
- **THEN** its captured request preserves true and its civil dates without synthesizing a user-selected start time

#### Scenario: Restored timed transition requires a new time
- **WHEN** the restored draft is false with unresolved start and a retained final civil date
- **THEN** timed submission remains invalid until a new start time is selected, after which the final bound is reconstructed and captured

### Requirement: A submit attempt stays bound to its starting identity
A public submit attempt SHALL record the authenticated identity it started with alongside the draft's client submission identity, and SHALL keep it across restarts. Its upload preparation and final submission SHALL carry the bound session's credentials. Retries SHALL proceed only under that identity, including after a normal token refresh. A different or unrecoverable identity SHALL stop the attempt with an expected failure before sending the affected request, preserving the draft.

#### Scenario: Signed image upload
- **WHEN** upload preparation authorizes an image transfer to Cloudinary
- **THEN** the transfer uses the signed upload fields and carries no session credentials

#### Scenario: Refresh of the same guest
- **WHEN** the guest's access token is refreshed between an ambiguous submit and its retry
- **THEN** the retry proceeds under the same account and client submission ID; if it reaches the backend after the first submit was recorded, the server returns that submission without creating a duplicate

#### Scenario: Identity changed after a lost response
- **WHEN** a submit response was lost and the current session now belongs to another account
- **THEN** no upload or submit is sent, a second submission cannot be created, and the draft is kept

### Requirement: The binding is durable before upload preparation or submission
A submit attempt SHALL read the draft's bound identity, obtain or recover a compatible session and, for an unbound draft, persist the binding through the existing draft checkpoint before sending upload preparation or submit. A failed persistence SHALL stop the attempt before either request. A bound draft SHALL be recovered only under its own identity and SHALL never cause a new anonymous identity. A transient refresh or network failure SHALL be a retryable failure, not a loss of the identity.

#### Scenario: Binding persistence fails
- **WHEN** persisting the binding of an unbound draft fails
- **THEN** no upload preparation or submit is sent, even if guest sign-in already succeeded, and the attempt reports an expected failure

#### Scenario: Stop after binding, before sending
- **WHEN** the app stops after the binding was persisted but before upload preparation or submit
- **THEN** the binding is restored with the draft after restart and the next attempt uses that identity

#### Scenario: Transient refresh failure
- **WHEN** the bound session cannot be refreshed because of a transient failure
- **THEN** the request that needed the refresh is not sent, images already uploaded by the attempt may remain uploaded, the draft and its binding are kept and a retry is possible

#### Scenario: Lost identity without a session
- **WHEN** a draft bound to a definitively lost guest is submitted with no session
- **THEN** no anonymous sign-in occurs, nothing is sent and the explicit discard action is offered

### Requirement: A draft bound to an unavailable identity can be explicitly abandoned
When a draft's bound identity is unavailable, because another identity is current or no session for it remains after SDK recovery settled, the form SHALL offer an explicit action to discard it and start anew, warning that the earlier submission may already have arrived. Abandoning such a draft SHALL be possible only through that action, using the existing explicit discard boundary. Ordinary discard-and-exit SHALL remain unchanged.

#### Scenario: Reopen under another session
- **WHEN** a draft bound to a lost guest is reopened while another session is current
- **THEN** submission is blocked and the explicit discard action is offered; a successful discard opens a new session with a new client submission ID

#### Scenario: New suggestion after abandonment
- **WHEN** the user chooses the explicit discard action and then submits a new suggestion with no session
- **THEN** the new draft has a new client submission ID, is unbound, and the attempt may create an anonymous identity for it

#### Scenario: Local finalization after losing the bound session
- **WHEN** a valid acknowledgement was received in the current form session, local retirement failed and the bound session is no longer available
- **THEN** a finalization-only retry may complete local retirement and create a new client submission ID without a remote request or the discard action

#### Scenario: Restart after failed draft deletion
- **WHEN** the app restarts after a valid acknowledgement whose persistent draft deletion failed
- **THEN** the acknowledgement is not persisted, so the restored draft keeps its binding and has no acknowledgement. A submit retry that reaches the backend with the same identity and client submission ID resolves the original submission. If that identity is unavailable, only the explicit discard action remains
