# admin-submission-save-idempotency Specification

## Purpose

Provide server-authoritative replay for Admin Create and staged asset association without overwriting committed content or weakening existing authorization and capacity rules.

## Requirements

### Requirement: Admin Create replay is first write wins
Admin Create SHALL require a stable UUID-v4 scoped to the authenticated creating account. Concurrent or repeated requests with that key SHALL converge to the same committed submission. Replay SHALL return authoritative identity/current detail without changing fields, status, assets, timestamps or moderation effects.

#### Scenario: Concurrent same-key Create
- **GIVEN** two authorized requests carry the same account and UUID
- **WHEN** both attempt insertion concurrently
- **THEN** one row is committed and both successful outcomes identify that row

#### Scenario: Changed replay after moderation
- **GIVEN** a key already created a submission which was later accepted or rejected
- **WHEN** Create replays with different editable input
- **THEN** the original ID/current status is returned without rewriting or undoing moderation

#### Scenario: Create commits but response is lost
- **WHEN** the client explicitly retries the original key after an ambiguous response
- **THEN** the server resolves the already-created record instead of inserting a duplicate

### Requirement: Replay retains server-owned authorization
Every Admin request, including replay, SHALL authenticate and authorize current staff authority at the server boundary. Creator identity SHALL derive from the authenticated user. Privileged replay functions SHALL be unavailable to public, anonymous and ordinary authenticated direct callers. Public quota and submission semantics SHALL remain unchanged.

#### Scenario: Client supplies another creator
- **WHEN** a caller tries to select a different account through request data
- **THEN** it cannot redirect Create replay ownership or obtain authority over another account's key

#### Scenario: Staff authority is absent
- **WHEN** a revoked, anonymous or nonstaff caller requests replay
- **THEN** the server rejects the request without privileged write or replay data exposure

### Requirement: Staged association replay uses an exact uploaded receipt
For Admin staged Save, one parent plus the canonical upload identity of the receipt SHALL identify one association. New ones reference a server copy; legacy ones keep their own until replaced. A match with other dimensions, MIME or duration is a conflict. A replay found before copying SHALL make no copy. Under parent serialization, matching replay SHALL return the existing lowest-ID match before pending/capacity rejection. It SHALL NOT impose global URL uniqueness or alter Public batch behavior.

#### Scenario: Association response lost then parent moderated
- **GIVEN** the exact receipt was associated before its response was lost
- **WHEN** the same receipt replays after the parent became final
- **THEN** the existing association and its stored asset, a server copy or the upload of a legacy association, are returned without a new copy and without changing the final submission

#### Scenario: Concurrent same receipt at capacity
- **GIVEN** four associations exist and two requests carry the same new receipt
- **WHEN** they run concurrently
- **THEN** exactly one additional association is created and replay returns it rather than consuming a sixth slot

#### Scenario: Replay found after copying
- **GIVEN** two requests with the same new receipt both found no association and copied the image
- **WHEN** the second reaches the serialized operation after the first committed
- **THEN** replay returns the first association, and the second copy stays unreferenced for the cleanup of `submission-image-retention`

#### Scenario: Re-upload after a concurrent commit
- **GIVEN** request A committed the association while request B, with the same receipt, was refused as unavailable
- **WHEN** the editor uploads the same file again and associates the new receipt, whose URL has another version
- **THEN** replay returns A's association and no second row is created

#### Scenario: Conflicting metadata or legacy duplicates
- **WHEN** the upload identity exists with different metadata or multiple identical legacy rows exist
- **THEN** conflicting metadata causes no insert, and exact replay returns the lowest matching row without legacy cleanup

#### Scenario: Receipt associated before this change
- **GIVEN** a receipt was associated before receipts were recorded, so the row stores the receipt's URL
- **WHEN** the same receipt replays
- **THEN** the existing association is returned without a copy

### Requirement: New association and deletion preserve existing invariants
A missing replay match SHALL insert only for a pending parent with available capacity. Association and deletion SHALL serialize with other supported asset mutations. Intentional deletion SHALL not require a tombstone; later explicit association of the same receipt SHALL be evaluated as new work.

#### Scenario: Concurrent distinct fifth and sixth requests
- **WHEN** different replay and legacy association calls compete for the final slot
- **THEN** the database admits at most one new association and retains the maximum of five

#### Scenario: Replay after explicit deletion
- **WHEN** the old association was deliberately deleted and an authorized explicit request re-associates its receipt
- **THEN** pending and capacity checks apply before a new association is inserted

### Requirement: Upload and database confirmations remain separate
The client SHALL not treat a Cloudinary upload as a database association or claim an atomic transaction across the services. Ambiguous upload and association outcomes SHALL preserve distinct retry behavior and confirmed receipts.

#### Scenario: Upload succeeds but association fails
- **WHEN** the client has a confirmed upload receipt but database insertion fails or is ambiguous
- **THEN** the receipt remains reusable and remote association is not reported as confirmed until server replay or response establishes it

### Requirement: Conditional Update fences outstanding old writes
Admin Save Update SHALL require the exact DB-owned field-version token captured with its remote context, retain pending/provenance guards and reject a changed token without overwrite. Real field changes SHALL advance the token. Token precision SHALL survive transport and persistence. Read-back equality alone SHALL not be treated as proof that an old request settled.

#### Scenario: Old Update remains pending after restart
- **GIVEN** old Update A expects V and a process restart lost its HTTP completion
- **WHEN** explicit conditional Save B changes fields before A executes
- **THEN** B advances the field token and A cannot overwrite B with its old V

#### Scenario: No-op old Update races a new field Save
- **GIVEN** old A equals current remote fields at V
- **WHEN** guarded A and guarded changed B race in either order
- **THEN** no-op A cannot overwrite B after B changes the token and a blocked request settles as a typed conflict

#### Scenario: Changed token or incomplete legacy baseline
- **WHEN** input carries a stale token or restored history has no exact token
- **THEN** the stale write is rejected or fresh detail is required, without manufacturing a token from display time

### Requirement: The editor acknowledges the server copy
The Admin editor SHALL accept, as the confirmed association of a staged receipt, the server copy that the response returns, whose URL and dimensions may differ from the receipt. It SHALL keep the confirmed copy with the receipt in the memory of the open editor session, and SHALL recognize the association in later asset lists of that session by its identifier and confirmed values.

#### Scenario: Association returns a copy
- **WHEN** staged association succeeds and returns a copy with a different URL from the receipt
- **THEN** the editor records the association as confirmed and does not upload or associate the image again

#### Scenario: Retry after a confirmed copy
- **GIVEN** an image's association is confirmed with a copy that differs from its receipt, and a later step of the Save failed
- **WHEN** the same open editor observes the current asset list and the Admin retries
- **THEN** it recognizes the association and starts no other upload or association for that image

### Requirement: An unavailable staged receipt is uploaded again once
When staged association fails with `ASSET_UNAVAILABLE`, the Admin editor SHALL discard only that image's unassociated upload receipt. It SHALL keep the selected file and the open editor session, upload the image again, and retry its association. It SHALL NOT repeat confirmed uploads or associations of other images. A second `ASSET_UNAVAILABLE` for the same image in the same Save SHALL stop the Save recoverably, without another upload.

#### Scenario: Upload destroyed between attempts
- **GIVEN** a confirmed receipt was kept after an earlier association failure, and the cleanup has since destroyed its upload
- **WHEN** the Admin retries the Save
- **THEN** the editor uploads that image again, associates the new receipt, and leaves the other images unchanged

#### Scenario: Refused again after the re-upload
- **WHEN** the association of the re-uploaded image is refused as unavailable again
- **THEN** the Save stops in a recoverable state with the file kept, and no further upload starts until the Admin saves again

#### Scenario: Authority lost during recovery
- **GIVEN** an association was refused with `ASSET_UNAVAILABLE`
- **WHEN** the editor's authority is revoked or its activation becomes obsolete before the image is uploaded or associated again
- **THEN** the authority checks of the admitted Save still apply: no further upload or association starts, and a late result is not recorded

#### Scenario: Copy unavailable
- **WHEN** staged association fails with `ASSET_COPY_UNAVAILABLE`
- **THEN** the editor keeps the receipt and stops recoverably, without a new upload

#### Scenario: Association committed before the upload was destroyed
- **GIVEN** an association committed but its response was lost
- **WHEN** the same receipt replays after the cleanup destroyed the upload
- **THEN** exact replay returns the existing association, because replay is resolved before any copy

### Requirement: Replay survives the replacement of a historical upload
When a historical upload is replaced and its row has no receipt, because its URL was the receipt, the replacement SHALL record the old URL, dimensions, type and duration as the receipt in the same transaction. A receipt that already exists SHALL NOT change.

#### Scenario: Old receipt retried after the replacement
- **GIVEN** a photo associated before change 2A was replaced by a copy
- **WHEN** the Admin repeats the association with its original receipt
- **THEN** the answer is a replay of the same row with the copy, and no photo is added

#### Scenario: Row that already has a receipt
- **WHEN** a row with a receipt is replaced
- **THEN** its receipt stays the same, and its replay still works

#### Scenario: Image that was never a receipt
- **WHEN** the replaced image is not under an upload name
- **THEN** no receipt is recorded, because no Admin receipt can name it

#### Scenario: Same file uploaded again after the original was destroyed
- **GIVEN** the replaced row was a JPEG, and the preset now stores the same file as WebP under the same name
- **WHEN** the Admin associates the new receipt
- **THEN** it is a metadata conflict, and no photo is added or changed
