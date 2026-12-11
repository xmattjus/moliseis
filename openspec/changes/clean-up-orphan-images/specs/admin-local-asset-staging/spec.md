## MODIFIED Requirements

### Requirement: Confirmed asset progress is durable and exact-owner
Confirmed upload receipts and association IDs SHALL persist separately from local descriptor identity, bound to the exact account/session/digest/remote target. Legacy descriptors SHALL restore as local-only. Malformed progress SHALL not erase valid private bytes or authorize remote retry. A server outcome that an upload is retired SHALL invalidate only that upload receipt, keeping the private bytes for the normal Save retry.

#### Scenario: Restart after upload confirmation
- **GIVEN** a confirmed receipt was durably recorded before association
- **WHEN** the real local store reopens
- **THEN** Save reuses the receipt and private source rather than uploading that file again

#### Scenario: Ambiguous association response
- **WHEN** remote association may have committed without confirmation
- **THEN** the descriptor and upload receipt remain available for exact-receipt server replay

#### Scenario: Receipt persistence failed before process death
- **WHEN** upload success was received but its receipt did not commit locally
- **THEN** restart does not invent confirmation and can use existing deterministic upload lookup/retry without claiming cross-service atomicity

#### Scenario: Receipt refers to a retired upload
- **GIVEN** an Admin draft holds a confirmed upload receipt that cleanup has since retired and destroyed
- **WHEN** Save's association is refused as retired
- **THEN** only the receipt is invalidated and the next normal Save uploads the same private bytes, or reuses a newer deduplicated upload of them, and associates the new receipt, keeping the draft's other edits

#### Scenario: Destruction still unconfirmed
- **GIVEN** an Admin draft's receipt was refused as retired and the image's destruction is not yet confirmed
- **WHEN** the next Save prepares the upload again
- **THEN** preparation returns its retryable error, the draft and its private bytes are kept, and a Save after confirmation succeeds
