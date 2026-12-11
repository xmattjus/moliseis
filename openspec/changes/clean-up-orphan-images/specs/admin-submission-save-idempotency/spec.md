## ADDED Requirements

### Requirement: New Admin asset insertions refuse retired uploads
When no exact replay match exists, a new staged association or an «Aggiungi foto» insertion on an existing submission SHALL be refused, with a distinct outcome and no insertion, if its URL refers to an image retired by cleanup whose destruction is unconfirmed, or to an upload not newer than the destroyed one. Exact replay of an existing association SHALL keep returning it.

#### Scenario: Old receipt after cleanup retired the image
- **WHEN** a new association references an upload that cleanup has retired
- **THEN** no association is inserted and the response identifies the upload as retired

#### Scenario: Exact replay of an existing association
- **WHEN** an exact receipt that is already associated replays after cleanup retired another copy of its image
- **THEN** the existing association is returned as before

#### Scenario: Add photo races cleanup
- **WHEN** «Aggiungi foto» on a saved pending submission and image cleanup process the same image in either commit order
- **THEN** either the insertion commits and the image is kept, or the insertion is refused, and no stored row points to a destroyed upload
