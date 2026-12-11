# guest-identity-lifecycle Specification

## Purpose

Create the anonymous identity only when a contribution needs it, and keep session-changing operations from overlapping.

## Requirements

### Requirement: Anonymous identities exist only for contributions

The app SHALL NOT create an anonymous account at startup, after Admin logout or from the shared transport. Only a public submit for an unbound draft, admitted without a session, SHALL create one, if no session is current at the checks just before guest sign-in. An unbound attempt admitted with a session SHALL use only that account, including a permanent one. A creation failure SHALL be expected and retryable, preserving the draft. Catalog browsing and sync SHALL work without a session.

#### Scenario: Browsing without contributing

- **WHEN** a fresh installation starts, syncs and browses the catalog without contributing
- **THEN** no anonymous account is created

#### Scenario: First contribution

- **WHEN** the user submits a first contribution without a session, no session is current at the checks before guest sign-in, and guest sign-in succeeds
- **THEN** an anonymous account is created and the attempt uses it for the binding before upload preparation or submit

#### Scenario: Session current before guest sign-in

- **WHEN** a first contribution was admitted without a session and another session is current at one of the checks before guest sign-in
- **THEN** no account is created, nothing is sent, an expected failure is reported and the draft is kept

#### Scenario: Bound draft without a session

- **WHEN** a draft bound to a guest whose session is definitively lost is reopened with no session and the user submits
- **THEN** no anonymous sign-in occurs, nothing is sent and the draft is kept

#### Scenario: Creation fails

- **WHEN** anonymous sign-in fails at the start of a public attempt
- **THEN** no upload or submit starts, a retryable failure is reported and the draft is kept

#### Scenario: Staff session submits publicly

- **WHEN** a staff member who left the Workspace without logging out submits a public suggestion
- **THEN** the submission proceeds under that permanent session, as before

#### Scenario: Admin upload without a session

- **WHEN** Admin authority or its session is lost while an Admin upload is in progress
- **THEN** the upload does not create an anonymous session

### Requirement: Session-changing operations never overlap

Every operation that can install, replace or end the shared session, today Admin login with its cleanup, Admin logout and guest sign-in, SHALL use one application-scoped admission as its only one, reserved synchronously before deferred action entry and held through safe settlement. Conflicting intents SHALL be refused without queuing. Guest sign-in SHALL hold it until its sign-in settles; a refusal SHALL be an expected, retryable failure. Reads and token refreshes SHALL NOT require it.

#### Scenario: Admin login pending, then guest sign-in

- **WHEN** an Admin password sign-in is pending and the user starts a public submit that needs a guest
- **THEN** guest sign-in is refused as a retryable failure, and no request of the public attempt is sent with an identity other than the one it started with

#### Scenario: Guest sign-in pending, then Admin login

- **WHEN** a guest sign-in is pending and an Admin login is requested
- **THEN** the login is refused without retaining its credentials or queuing a sign-in

#### Scenario: Admin logout and guest sign-in

- **WHEN** Admin logout and guest sign-in are requested concurrently, in either order
- **THEN** only the first admitted runs and the other is refused without queuing

#### Scenario: Two intents before action entry

- **WHEN** two incompatible intents are requested before the first one's deferred action starts
- **THEN** only the first is admitted

#### Scenario: Rejected-login cleanup

- **WHEN** a correlated non-Admin login runs its cleanup
- **THEN** the cleanup runs under the login's reservation and no second reservation is requested

#### Scenario: Reentrant request during settlement

- **WHEN** a consumer requests a session-changing operation during terminal or running-state notification of an admitted one
- **THEN** admission does not reopen inside the old execution stack

#### Scenario: Auth event during an admitted operation

- **WHEN** an authentication event arrives while an operation holds the reservation
- **THEN** the reservation stays held until that operation settles

#### Scenario: Stale enabled control

- **WHEN** a callback from a control that was enabled earlier runs after another operation reserved admission
- **THEN** it is refused without starting any operation or feedback
