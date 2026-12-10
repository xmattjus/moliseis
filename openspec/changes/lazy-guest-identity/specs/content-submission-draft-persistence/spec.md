## ADDED Requirements

### Requirement: A submit attempt stays bound to its starting identity
A public submit attempt SHALL record the authenticated identity it started with alongside the draft's client submission identity, and SHALL keep it across restarts. Every remote request SHALL carry the bound session's credentials, and retries SHALL proceed only under that identity, including after a normal token refresh. A different or unrecoverable identity SHALL stop the attempt with an expected failure before any upload or submit, preserving the draft.

#### Scenario: Refresh of the same guest
- **WHEN** the guest's access token is refreshed between an ambiguous submit and its retry
- **THEN** the retry proceeds and the server resolves the original submission

#### Scenario: Identity changed after a lost response
- **WHEN** a submit response was lost and the current session now belongs to another account
- **THEN** no upload or submit is sent, a second submission cannot be created, and the draft is kept

### Requirement: A draft bound to an unavailable identity can be explicitly abandoned
When a draft's bound identity is no longer available, the form SHALL offer an explicit action to discard it and start a new suggestion, warning that the earlier submission may already have arrived. Only that action SHALL create a new client submission identity, through the existing explicit discard boundary. Ordinary discard-and-exit behaviour SHALL remain unchanged.

#### Scenario: Reopen under another session
- **WHEN** a draft bound to a lost guest is reopened while another session is current
- **THEN** submission is blocked, the explicit discard action is offered, and a new client submission ID exists only after the user chooses it
