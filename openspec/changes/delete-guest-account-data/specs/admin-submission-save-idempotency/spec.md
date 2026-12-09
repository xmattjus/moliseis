## ADDED Requirements

### Requirement: New staged associations refuse retired uploads
When no exact replay match exists, a new staged association SHALL be refused, with a distinct outcome and no insertion, if its URL refers to an upload made before the image was retired by cleanup. Exact replay of an existing association SHALL keep returning it.

#### Scenario: Old receipt after cleanup retired the image
- **WHEN** a new association references an upload that cleanup has retired
- **THEN** no association is inserted and the response identifies the upload as retired

#### Scenario: Exact replay of an existing association
- **WHEN** an exact receipt that is already associated replays after cleanup retired another copy of its image
- **THEN** the existing association is returned as before
