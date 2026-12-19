# Spec Delta

## ADDED Requirements

### Requirement: An unavailable staged receipt is uploaded again once
When staged association fails with `ASSET_UNAVAILABLE`, the Admin editor SHALL invalidate, persistently, only that image's upload receipt. It SHALL keep the local file and the Admin session, upload the image again, and retry its association. It SHALL NOT repeat confirmed uploads or associations of other images. A second `ASSET_UNAVAILABLE` for the same image in the same Save SHALL stop the Save recoverably, without another upload.

#### Scenario: Receipt destroyed between attempts
- **GIVEN** a confirmed receipt was kept after an earlier association failure, and the cleanup has since destroyed its image
- **WHEN** the Admin retries the Save
- **THEN** the editor uploads that image again, associates the new receipt, and leaves the other images unchanged

#### Scenario: Refused again after the re-upload
- **WHEN** the association of the re-uploaded image is refused as unavailable again
- **THEN** the Save stops in a recoverable state with the file kept, and no further upload starts until the Admin saves again

#### Scenario: Verification unavailable
- **WHEN** staged association fails with `ASSET_VERIFICATION_UNAVAILABLE`
- **THEN** the editor keeps the receipt and stops recoverably, without a new upload

#### Scenario: Association committed before the destruction
- **GIVEN** an association committed but its response was lost
- **WHEN** the same receipt replays
- **THEN** exact replay returns the existing association, because a referenced image is never destroyed
