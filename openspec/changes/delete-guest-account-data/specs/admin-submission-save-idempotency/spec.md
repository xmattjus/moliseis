## ADDED Requirements

### Requirement: New staged associations require an existing remote image
When no exact replay match exists, a new staged association SHALL be inserted only if the referenced remote image still exists. A missing image SHALL be refused with a distinct outcome and no insertion. Exact replay of an existing association SHALL keep returning it without depending on the remote lookup.

#### Scenario: Remote image no longer exists
- **WHEN** a new association references an uploaded image that periodic cleanup has already destroyed
- **THEN** no association is inserted and the response identifies the image as missing

#### Scenario: Exact replay of an existing association
- **WHEN** an exact receipt that is already associated replays after its remote image was destroyed
- **THEN** the existing association is returned as before
