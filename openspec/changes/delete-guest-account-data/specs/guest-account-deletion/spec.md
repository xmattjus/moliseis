# Guest Account Deletion

## Purpose

Let people delete their technical guest identity and associated personal data while preserving access to anonymized published places and events.

## ADDED Requirements

### Requirement: Users can start deletion for their own guest account

Android and iOS Settings SHALL provide «Elimina i miei dati» with confirmation, a description of its effects and a link to web assistance. The backend SHALL derive the target from a verified live guest session. A cancelled confirmation SHALL produce no deletion effects.

#### Scenario: Confirm with a valid guest session

- **WHEN** a signed-in guest confirms deletion
- **THEN** the backend accepts a request for that session's account only

#### Scenario: Invalid target or authority is rejected

- **WHEN** a caller supplies a different account identifier, an expired or retired session, or a permanent account
- **THEN** the attempt starts no guest-account deletion and discloses no other account's state

### Requirement: Accepted requests survive interruptions

Acceptance SHALL be durable and retriable for the same account. The initiating device SHALL be able to recover request status after a lost response or session retirement. Receipt authority SHALL be limited to the status of the original request. The app SHALL distinguish unconfirmed, pending, and completed states.

#### Scenario: Acceptance response is lost

- **WHEN** the server accepts the request and the app loses the response and restarts
- **THEN** the app recovers the existing request and its state without starting deletion for a different account

#### Scenario: Cleanup is interrupted

- **WHEN** a required cleanup step times out or the app closes after acceptance
- **THEN** backend work remains resumable without the app or the old session
- **AND** completion is reported only after all required steps are verified or documented retention applies

### Requirement: Account retirement isolates concurrent writes

Once deletion is accepted, the backend SHALL prevent new account-owned suggestions, upload authorizations and publication or moderation writes for affected submissions. It SHALL settle work that committed before acceptance. Retirement SHALL remove the guest identity, its sessions and refresh tokens and application quota records.

#### Scenario: Submission or publication competes with acceptance

- **WHEN** an in-flight write competes with deletion
- **THEN** it either commits before acceptance and is included in cleanup or is refused without partial writes
- **AND** subsequent requests using the retiring account cannot restore its data

### Requirement: Staging and remote asset cleanup are scoped

The backend SHALL erase account-linked staging and contact details after required review, subject to documented retention. It SHALL retain enough information to retry remote cleanup and SHALL protect assets still legitimately used by another contribution or the catalog.

#### Scenario: A photo has another legitimate reference

- **WHEN** a candidate Cloudinary asset has a legitimate surviving reference, including one created concurrently
- **THEN** cleanup preserves that reference and its usable asset
- **AND** the deleted account's obsolete association is removed

#### Scenario: An upload was authorized before deletion

- **WHEN** a known guest upload may finish after acceptance without a submission
- **THEN** cleanup accounts for that upload through the provider's finalization window before verifying the corresponding asset cleanup

### Requirement: Published entries remain accessible after anonymization

The system SHALL keep the published place or event readable and preserve factual content. It SHALL remove identifying attribution and redact or replace identifying text, images and metadata associated with the guest. Legitimate third-party and license credits SHALL be assessed separately.

#### Scenario: Publication contains identifying material

- **WHEN** a deletion request is linked to a published place or event containing identifying material
- **THEN** authorized review produces a readable version of the same entry with the identifying material redacted, anonymized or replaced
- **AND** the public entry remains accessible without the guest account

#### Scenario: Distributed copies converge on the corrected entry

- **WHEN** a catalog entry is corrected for account deletion
- **THEN** an existing app installation shows the corrected entry after successful sync and the website shows it after the corrective deploy
- **AND** controlled stale media or page copies are invalidated where applicable, with any provider propagation or retention treated explicitly in the request outcome

### Requirement: The initiating device retires account-bound state

After acceptance, the app SHALL prevent reuse of the retiring guest session and clear the public suggestion draft, its staged files and restorable state owned by that session. The catalog SHALL remain usable. A new guest identity SHALL be provisioned when next needed for a new contribution. Device-local favourites and general settings SHALL be preserved.

#### Scenario: Local cleanup fails or the app restarts

- **WHEN** the app cannot finish local cleanup after backend acceptance
- **THEN** it retains only the recovery state needed to resume cleanup and obtain request status
- **AND** it prevents the old draft or session from being reused for a new guest

### Requirement: Web assistance works without the app

The public website SHALL provide a discoverable way to request deletion without reinstalling the app or sharing credentials. Assistance SHALL verify authority appropriate to the data requested and communicate when available evidence is insufficient to identify or authorize deletion of the technical account.

#### Scenario: Requester has contact email but lacks the guest session

- **WHEN** assistance receives a request through a verified communication channel and can locate a contribution but cannot establish authority over its guest identity
- **THEN** assistance handles data within the verified scope and leaves account-wide deletion pending sufficient evidence
- **AND** it explains the outcome without disclosing unrelated accounts or personal data
