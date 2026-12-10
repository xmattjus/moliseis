# Guest Identity Lifecycle

## Purpose

Create the anonymous identity only when a contribution needs it, and keep session-changing operations from overlapping.

## ADDED Requirements

### Requirement: Anonymous identities exist only for contributions

The app SHALL NOT create an anonymous account at startup, after an Admin logout or from the shared upload and submit transport. A public submit attempt SHALL create one at its entry when no session exists and SHALL otherwise reuse the existing session, including a permanent one. A creation failure SHALL reach the attempt as an expected, retryable failure that preserves the draft. Catalog browsing and sync SHALL work without a session.

#### Scenario: Browsing without contributing

- **WHEN** a fresh installation starts, syncs and browses the catalog without contributing
- **THEN** no anonymous account is created

#### Scenario: First contribution

- **WHEN** the user submits a first contribution without a session
- **THEN** an anonymous account is created before upload preparation and the submission proceeds with it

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

Guest sign-in and the Admin operations that can install, replace or end the session SHALL share one admission on the shared client, so only one runs at a time. An Admin login SHALL hold its single reservation until its rejected-login cleanup completes. A refused guest sign-in SHALL be reported as an expected, retryable failure. Reads and token refreshes SHALL NOT require the admission.

#### Scenario: Overlapping sign-ins

- **WHEN** an Admin password sign-in is pending and the user starts a public submit from Explore, or the reverse
- **THEN** only one sign-in runs at a time, and no request of the public attempt is sent with an identity other than the one it started with
