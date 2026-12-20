# Spec Delta

## ADDED Requirements

### Requirement: Replay is resolved before any copy
For an already committed client identity, the server SHALL return the original identifier before copying any image or checking whether the request's uploads still exist. Neither an upload destroyed after the commit nor a failed copy SHALL turn a replay into an error.

#### Scenario: Retry names an upload that is now destroyed
- **GIVEN** a submission committed but its response was lost
- **WHEN** the same user retries with the same client identity and an upload that the cleanup has since destroyed
- **THEN** the original identifier is returned, nothing is copied and nothing is written

#### Scenario: Concurrent duplicate request
- **WHEN** two requests with the same new client identity both copy their images and reach the database
- **THEN** one submission is committed, the other request receives its identifier as a replay, and the extra copies stay unreferenced for the cleanup

#### Scenario: New submission with an unavailable image
- **WHEN** a request with a new client identity includes an upload that no longer exists
- **THEN** the whole submission is refused as `ASSET_UNAVAILABLE` and no quota is consumed
