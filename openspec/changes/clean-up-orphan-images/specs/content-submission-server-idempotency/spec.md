## ADDED Requirements

### Requirement: Submission persistence refuses retired uploads
Atomic submission persistence for a new idempotency key SHALL refuse the whole submission, without quota consumption, when any asset URL refers to an image retired by cleanup whose destruction is unconfirmed, or to an upload not newer than the destroyed one. The refusal SHALL use an established failure outcome that keeps the draft, so a later submit attempt prepares the photos again. Replay of an already committed submission SHALL be unaffected.

#### Scenario: Asset retired during submission
- **WHEN** a new submission references an upload that cleanup retired before the submission committed
- **THEN** no submission, asset row or quota consumption is committed and the draft is kept

#### Scenario: Retry after destruction
- **WHEN** the user submits again after the retired image was destroyed
- **THEN** upload preparation either uploads the bytes again or returns a newer deduplicated upload of the same bytes, and the submission can commit with it
