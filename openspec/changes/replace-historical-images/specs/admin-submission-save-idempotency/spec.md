# Spec Delta

## ADDED Requirements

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

## MODIFIED Requirements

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
