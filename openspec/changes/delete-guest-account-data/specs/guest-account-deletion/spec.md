# Guest Account Deletion

## Purpose

Let people delete the anonymous account Molise Is creates for them and its associated personal data, from the app or without it, while published places and events stay readable without identifying material.

## ADDED Requirements

### Requirement: Users can delete their anonymous account from the app

The privacy section of Settings on Android and iOS SHALL offer «Elimina i miei dati». It SHALL explain:
- what is deleted and what remains published;
- that the account is deleted immediately;
- that published content is reviewed within 30 days;
- that residual image copies are removed within 30 days.

It SHALL link to web assistance and SHALL require explicit confirmation. The backend SHALL derive the target only from the verified session and SHALL accept only anonymous accounts.

#### Scenario: Cancelled confirmation

- **WHEN** the user dismisses the confirmation
- **THEN** no request is sent and no local or remote data changes

#### Scenario: Confirmed deletion

- **WHEN** a guest with a valid session confirms
- **THEN** that account is deleted and the app reports completion

#### Scenario: Invalid target or authority

- **WHEN** a request carries another account identifier, comes from a permanent account or carries no valid session
- **THEN** no account is deleted and no other account's state is disclosed

### Requirement: Deletion removes the identity and its data atomically

Deleting the account SHALL, in one database transaction, remove the Auth user and these records it owns:
- its suggestions in every status, including contact details and message delivery fields;
- their asset rows;
- its quota record.

Its sessions and refresh tokens SHALL be revoked. Its previously issued access tokens SHALL no longer authorize submissions, upload preparation or deletion.

#### Scenario: Submission competes with deletion

- **WHEN** a submission from the same account runs concurrently with deletion
- **THEN** it either commits first and is deleted with the account, or fails without a partial write

#### Scenario: Promotion competes with deletion

- **WHEN** a staff promotion of one of the account's suggestions runs concurrently with deletion
- **THEN** the promotion either completes and its published entry is queued for review, or deletion completes first and the promotion finds no suggestion

#### Scenario: Old token after deletion

- **WHEN** a request presents an access token issued to the deleted account
- **THEN** it cannot create suggestions or upload authorizations

### Requirement: Outcomes are truthful and retriable

The app SHALL report completion only after the backend confirms deletion. When the response is lost, retrying with the original request's credentials SHALL report completion if the account no longer exists. When the outcome cannot be established, the app SHALL report it as unconfirmed and point to web assistance.

#### Scenario: Response lost after deletion

- **WHEN** the backend deleted the account but the app did not receive the response
- **THEN** a retry reports completion without affecting any other account

#### Scenario: Outcome cannot be established

- **WHEN** the original credentials have expired and no confirmation was received
- **THEN** the app shows the outcome as unconfirmed with the web assistance link and does not claim completion

### Requirement: Remote images are cleaned up without harming shared uses

After deletion, images that belonged to the account's suggestions and that no remaining suggestion or catalog entry references SHALL be destroyed with CDN invalidation. Images still referenced SHALL be preserved. App-uploaded images that remain unreferenced for 30 days SHALL be destroyed periodically, whatever their origin. This includes failed destroys and uploads that were never submitted.

#### Scenario: Image referenced elsewhere

- **WHEN** an image of the deleted account is also referenced by another suggestion or by the catalog
- **THEN** the image remains available to that reference

#### Scenario: Exclusive image

- **WHEN** an image was referenced only by the deleted account's suggestions
- **THEN** it is destroyed and its CDN copies are invalidated

#### Scenario: Destroy fails

- **WHEN** destroying an exclusive image fails after the account was deleted
- **THEN** account deletion is still reported as complete and the periodic cleanup removes the image within the declared window

### Requirement: Published entries are kept and reviewed

Deletion SHALL NOT remove published places or events. Each published entry derived from the account SHALL be queued for review without personal data and resolved within 30 days. Resolution SHALL redact identifying text, descriptions, author credits and metadata and replace or remove identifying photos. It SHALL keep factual content, the entry's identity and non-identifying contributed photos.

#### Scenario: Published entry with identifying material

- **WHEN** a reviewed entry contains the contributor's name in its description and a photo showing the person
- **THEN** the entry stays readable with the name redacted and that photo replaced or removed

#### Scenario: Review queue content

- **WHEN** an account with published entries is deleted
- **THEN** the queue holds only the entries' catalog identities and timestamps, with no contact details or account identifier

### Requirement: Reading does not depend on the deleted account

App and website SHALL render catalog entries and media without an author value and without any account record.

#### Scenario: Missing author

- **WHEN** a catalog entry or media item has no author value or originated from a deleted account
- **THEN** app and website render it without failure or placeholder errors

### Requirement: Corrections reach distributed copies

A correction made during review SHALL reach existing app installations through sync and the website through a corrective deploy. A replaced photo SHALL be served under a new identity, and the old one SHALL be destroyed with CDN invalidation.

#### Scenario: Distributed copies converge

- **WHEN** a reviewed entry has been corrected
- **THEN** an installation that cached the old entry shows the corrected one after its next successful sync, and the website shows it after the corrective deploy

### Requirement: The device retires account-bound state

After confirmed deletion, the app SHALL discard the public suggestion draft and its staged files through the existing explicit discard boundary. It SHALL end the local session and obtain a fresh anonymous identity. Favourites, general settings and the catalog SHALL remain available. If local cleanup fails, it SHALL resume at the next start before the contribution form can reuse the old draft or session.

#### Scenario: Local cleanup interrupted

- **WHEN** the app closes after confirmed deletion but before local cleanup finishes
- **THEN** the next start completes the cleanup before contribution is available and does not reuse the old session

#### Scenario: Preferences preserved

- **WHEN** deletion completes
- **THEN** favourites and general settings are unchanged and the catalog remains browsable

### Requirement: Web assistance works without the app

The public website SHALL provide a route, reachable signed out and linked from the legal pages and store listings, that explains how to request deletion without the app or credentials and states the 30-day handling time.

#### Scenario: Signed-out visitor

- **WHEN** a person without the app opens the route from the Privacy Policy or a store listing
- **THEN** they can read how to send a request and the handling time without signing in

### Requirement: Assisted deletion requires verified email and matching ownership

Assistance SHALL act only after a challenge proves control of the requester's email address. It SHALL delete suggestions whose contact email matches the verified address. It SHALL delete an anonymous account only when every suggestion it owns matches that address, and SHALL report the outcome without disclosing unrelated data.

#### Scenario: Verified email with a matching account

- **WHEN** the requester proves control of an address and an anonymous account owns only suggestions with that address
- **THEN** that account and its data are deleted as in the app

#### Scenario: Unverified or mixed ownership

- **WHEN** the requester does not complete the challenge, or an account also owns suggestions with other addresses
- **THEN** nothing is deleted without verification, mixed accounts keep their identity, and the reply explains the outcome without revealing other data

### Requirement: Disclosures match the released behaviour

Before release, the Privacy Policy, Terms and store declarations SHALL describe the released paths. They SHALL state the declared durations and the residual provider retention. The Terms SHALL state that the licence on submitted content survives deletion of the technical identity.

#### Scenario: Release check

- **WHEN** the app version with «Elimina i miei dati» is submitted to the stores
- **THEN** the signed-out public legal pages, the assistance route and the store declarations describe the same paths, durations and retention
