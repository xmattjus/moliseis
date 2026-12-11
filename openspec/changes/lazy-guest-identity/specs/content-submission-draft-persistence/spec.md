## ADDED Requirements

### Requirement: A submit attempt stays bound to its starting identity
A public submit attempt SHALL record the authenticated identity it started with alongside the draft's client submission identity, and SHALL keep it across restarts. Its upload preparation and final submission SHALL carry the bound session's credentials. Retries SHALL proceed only under that identity, including after a normal token refresh. A different or unrecoverable identity SHALL stop the attempt with an expected failure before sending the affected request, preserving the draft.

#### Scenario: Signed image upload
- **WHEN** upload preparation authorizes an image transfer to Cloudinary
- **THEN** the transfer uses the signed upload fields and carries no session credentials

#### Scenario: Refresh of the same guest
- **WHEN** the guest's access token is refreshed between an ambiguous submit and its retry
- **THEN** the retry proceeds under the same account and client submission ID; if it reaches the backend after the first submit was recorded, the server returns that submission without creating a duplicate

#### Scenario: Identity changed after a lost response
- **WHEN** a submit response was lost and the current session now belongs to another account
- **THEN** no upload or submit is sent, a second submission cannot be created, and the draft is kept

### Requirement: The binding is durable before upload preparation or submission
A submit attempt SHALL read the draft's bound identity, obtain or recover a compatible session and, for an unbound draft, persist the binding through the existing draft checkpoint before sending upload preparation or submit. A failed persistence SHALL stop the attempt before either request. A bound draft SHALL be recovered only under its own identity and SHALL never cause a new anonymous identity. A transient refresh or network failure SHALL be a retryable failure, not a loss of the identity.

#### Scenario: Binding persistence fails
- **WHEN** persisting the binding of an unbound draft fails
- **THEN** no upload preparation or submit is sent, even if guest sign-in already succeeded, and the attempt reports an expected failure

#### Scenario: Stop after binding, before sending
- **WHEN** the app stops after the binding was persisted but before upload preparation or submit
- **THEN** the binding is restored with the draft after restart and the next attempt uses that identity

#### Scenario: Transient refresh failure
- **WHEN** the bound session cannot be refreshed because of a transient failure
- **THEN** the request that needed the refresh is not sent, images already uploaded by the attempt may remain uploaded, the draft and its binding are kept and a retry is possible

#### Scenario: Lost identity without a session
- **WHEN** a draft bound to a definitively lost guest is submitted with no session
- **THEN** no anonymous sign-in occurs, nothing is sent and the explicit discard action is offered

### Requirement: A draft bound to an unavailable identity can be explicitly abandoned
When a draft's bound identity is unavailable, because another identity is current or no session for it remains after SDK recovery settled, the form SHALL offer an explicit action to discard it and start anew, warning that the earlier submission may already have arrived. Abandoning such a draft SHALL be possible only through that action, using the existing explicit discard boundary. Ordinary discard-and-exit SHALL remain unchanged.

#### Scenario: Reopen under another session
- **WHEN** a draft bound to a lost guest is reopened while another session is current
- **THEN** submission is blocked and the explicit discard action is offered; a successful discard opens a new session with a new client submission ID

#### Scenario: New suggestion after abandonment
- **WHEN** the user chooses the explicit discard action and then submits a new suggestion with no session
- **THEN** the new draft has a new client submission ID, is unbound, and the attempt may create an anonymous identity for it

#### Scenario: Local finalization after losing the bound session
- **WHEN** a valid acknowledgement was received in the current form session, local retirement failed and the bound session is no longer available
- **THEN** a finalization-only retry may complete local retirement and create a new client submission ID without a remote request or the discard action

#### Scenario: Restart after failed draft deletion
- **WHEN** the app restarts after a valid acknowledgement whose persistent draft deletion failed
- **THEN** the acknowledgement is not persisted, so the restored draft keeps its binding and has no acknowledgement. A submit retry that reaches the backend with the same identity and client submission ID resolves the original submission. If that identity is unavailable, only the explicit discard action remains
