## MODIFIED Requirements

## REMOVED Requirements

### Requirement: Anonymous identities exist only for contributions
**Reason**: Editor state now follows the live session. Replace the legacy scenario titles alongside the updated behavior.
**Migration**: See `Only Public submission can create a guest identity` in this capability.

## ADDED Requirements

### Requirement: Only Public submission can create a guest identity

The app SHALL NOT create an anonymous account at startup, after Admin logout or from the shared transport. Only a public submit for an unbound form, admitted without a session, SHALL create one, if no session is current at the checks just before guest sign-in. An unbound attempt admitted with a session SHALL use only that account, including a permanent one. A creation failure SHALL be expected and retryable, preserving the open form. Catalog browsing and sync SHALL work without a session.

#### Scenario: Browsing without contributing

- **WHEN** a fresh installation starts, syncs and browses the catalog without contributing
- **THEN** no anonymous account is created

#### Scenario: First contribution

- **WHEN** the user submits a first contribution without a session, no session is current at the checks before guest sign-in, and guest sign-in succeeds
- **THEN** an anonymous account is created and the attempt uses it for the binding before upload preparation or submit

#### Scenario: Session current before guest sign-in

- **WHEN** a first contribution was admitted without a session and another session is current at one of the checks before guest sign-in
- **THEN** no account is created, nothing is sent, an expected failure is reported and the open form is kept

#### Scenario: Bound form without a session

- **WHEN** a user submits from a still-open or authorized picker-restored form whose bound guest session is definitively lost
- **THEN** no anonymous sign-in occurs, nothing is sent and the open form is kept

#### Scenario: Creation fails

- **WHEN** anonymous sign-in fails at the start of a public attempt
- **THEN** no upload or submit starts, a retryable failure is reported and the open form is kept

#### Scenario: Staff session submits publicly

- **WHEN** a staff member who left the Workspace without logging out submits a public suggestion
- **THEN** the submission proceeds under that permanent session, as before

#### Scenario: Admin upload without a session

- **WHEN** Admin authority or its session is lost while an Admin upload is in progress
- **THEN** the upload does not create an anonymous session
