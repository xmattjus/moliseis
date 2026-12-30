# Spec Delta

## MODIFIED Requirements

### Requirement: Staged association replay uses an exact uploaded receipt
For Admin staged Save, one parent plus the canonical upload identity of the receipt SHALL identify one association. New ones reference a server copy; legacy ones keep their stored asset. A match with other dimensions, MIME or duration is a conflict. A replay found before copying SHALL make no copy. Under parent serialization, matching replay SHALL return the existing lowest-ID match before pending/capacity rejection. It SHALL NOT impose global URL uniqueness or alter Public batch behavior.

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

## ADDED Requirements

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
