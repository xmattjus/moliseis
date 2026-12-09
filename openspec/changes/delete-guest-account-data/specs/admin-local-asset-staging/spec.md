## MODIFIED Requirements

### Requirement: Confirmed asset progress is durable and exact-owner
Confirmed upload receipts and association IDs SHALL persist separately from local descriptor identity, bound to the exact account/session/digest/remote target. Legacy descriptors SHALL restore as local-only. Malformed progress SHALL not erase valid private bytes or authorize remote retry. An explicit server outcome that a receipt's remote image is missing SHALL retire only that upload receipt, keep the private bytes and allow a fresh upload before association.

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

#### Scenario: Receipt refers to a destroyed remote image
- **GIVEN** an old Admin draft holds a confirmed upload receipt whose image was removed by periodic cleanup
- **WHEN** Save attempts the association and the server reports the image as missing
- **THEN** the receipt is retired, the private bytes are uploaded again and the new receipt is associated, without reporting the earlier association as confirmed
