## ADDED Requirements

### Requirement: A submit attempt stays bound to its starting identity
A public submit attempt SHALL record the authenticated identity it started with alongside the draft's client submission identity, and SHALL keep it across restarts. Every retry SHALL proceed only under that identity, including after a normal token refresh. A different identity SHALL stop the attempt with an expected failure before any upload or submit, preserving the draft.

#### Scenario: Refresh of the same guest
- **WHEN** the guest's access token is refreshed between an ambiguous submit and its retry
- **THEN** the retry proceeds and the server resolves the original submission

#### Scenario: Identity changed after a lost response
- **WHEN** a submit response was lost and the current session now belongs to another account
- **THEN** no upload or submit is sent, a second submission cannot be created, and the draft is kept
