# Spec Delta

## ADDED Requirements

### Requirement: Replay is resolved before image availability
For an already committed client identity, the server SHALL return the original identifier before checking whether the request's images are still available. Neither an image destroyed after the commit nor a failed verification lookup SHALL turn a replay into an error.

#### Scenario: Retry names an image that is now unavailable
- **GIVEN** a submission committed but its response was lost
- **WHEN** the same user retries with the same client identity and an image URL that is now unavailable
- **THEN** the original identifier is returned and nothing is written

#### Scenario: Retry while the verification lookup fails
- **GIVEN** a submission committed but its response was lost
- **WHEN** the same user retries and the lookup of a destroyed image times out or returns a provider error
- **THEN** the original identifier is returned and nothing is written

#### Scenario: New submission with an unavailable image
- **WHEN** a request with a new client identity includes an unavailable image
- **THEN** the whole submission is refused as `ASSET_UNAVAILABLE` and no quota is consumed
