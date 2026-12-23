# Spec Delta

## Purpose

Bound the lifetime of app-uploaded Cloudinary images that no row references, without ever destroying an image that a committed or concurrently committing reference needs, and without coordinating the cleanup with associations.

## ADDED Requirements

### Requirement: New references point at server-owned copies
A new Public or Admin association SHALL reference a copy that the server made, in the same request, from the uploaded image under a unique `public_id` that is never reused. No new row SHALL reference an upload name under `content_submissions/`. A copy SHALL be accepted as a new reference only within one hour of its creation, as recorded by Cloudinary, and this SHALL be enforced by the database at insert time.

#### Scenario: Submission with an uploaded image
- **WHEN** a guest submits an image uploaded under `content_submissions/<sha256>`
- **THEN** the stored row references a new copy under `submissions/<uuid>`, not the uploaded name

#### Scenario: Stale copy offered for insertion
- **WHEN** an insertion names a copy created more than one hour earlier
- **THEN** the database refuses it and writes nothing

#### Scenario: Upload name offered for insertion
- **WHEN** any caller tries to insert a new reference to an upload name under `content_submissions/`
- **THEN** the database refuses it and writes nothing

### Requirement: The boundary between uploads and copies is permanent
Once a destructive cleanup run has started, the system SHALL never again accept a new reference to an upload name, including during a rollback or while the cleanup is unscheduled. Problems in the copy path SHALL be fixed forward or handled by suspending associations.

#### Scenario: Rollback after a destroy timed out
- **GIVEN** a destroy of an upload timed out and Cloudinary may still process it
- **WHEN** the operator unschedules the cleanup and rolls back other parts of the change
- **THEN** associations still refuse upload names, so the late destroy cannot reach a referenced object

### Requirement: References are counted by asset identity
An upload SHALL be identified by its `public_id` under `content_submissions/`, and a copy by its `public_id` under `submissions/`. Any `submissions_assets` or `media` row whose Cloudinary delivery URL path resolves to that `public_id`, whatever its cloud name, version, extension, transformation or status, SHALL count as a reference. This includes soft-deleted media and assets of rejected submissions. A URL whose path does not resolve SHALL NOT make another image unreferenced.

#### Scenario: Different URLs of the same image
- **GIVEN** two rows reference the same `public_id` with different versions or extensions
- **WHEN** the cleanup evaluates that image
- **THEN** it treats the image as referenced

#### Scenario: Only a soft-deleted media row remains
- **GIVEN** the only reference is a `media` row with `deleted_at` set
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept

#### Scenario: Historical reference to an upload name
- **GIVEN** a row created before this change references an upload name under `content_submissions/`
- **WHEN** the cleanup evaluates that upload
- **THEN** the upload is kept

### Requirement: Unreferenced images are destroyed within a month
An upload without references that was created more than 48 hours ago, and a copy without references that was created more than 24 hours ago, SHALL be destroyed, together with their CDN copy, by a daily cleanup. In normal operation this destroys an image within a month of its creation or of the removal of its last reference, whichever is later. Images outside these two prefixes SHALL be neither destroyed nor refused by this capability.

#### Scenario: Recent upload
- **WHEN** an unreferenced upload was created less than 48 hours ago
- **THEN** the cleanup keeps it

#### Scenario: Orphan copy from a replay
- **GIVEN** a request copied an image and then resolved as a replay, so its copy was never referenced
- **WHEN** the cleanup runs more than 24 hours later
- **THEN** it destroys the copy and invalidates its CDN copy

#### Scenario: Reference check fails
- **WHEN** the cleanup cannot establish the reference state of an image
- **THEN** it does not destroy that image

### Requirement: Destruction never reaches a referenced image
The cleanup SHALL destroy only images that no row references and that can never become referenced again, so that its safety does not depend on locks, on the order in which requests finish, or on when Cloudinary completes a destroy. A destroy with an unknown outcome SHALL be evaluated again by a later run.

#### Scenario: Upload destroyed while a submission copies it
- **GIVEN** an unreferenced upload older than 48 hours was returned to a guest by preparation
- **WHEN** the cleanup destroys it before the guest's submission copies it
- **THEN** the submission is refused with the recoverable `ASSET_UNAVAILABLE`, and no row references a destroyed image

#### Scenario: Late destroy after a re-upload
- **GIVEN** a destroy of an upload name is still being processed by Cloudinary
- **WHEN** the same bytes are uploaded again and the late destroy removes the new upload
- **THEN** no row references it, and its association is refused recoverably and uploaded again

#### Scenario: Destroy outcome unknown
- **WHEN** a destroy call times out or its response is lost
- **THEN** the run counts it as failed, and a later run destroys the object if it is still present and unreferenced

### Requirement: Only the operator's cron can run the cleanup
The cleanup SHALL require a dedicated operator secret, distinct from other cron secrets, and SHALL check it before any privileged access. A Public or Admin session SHALL NOT start a scan or a destruction.

#### Scenario: Missing or wrong secret
- **WHEN** the cleanup is invoked without the secret, with a wrong one, or with only a user session token
- **THEN** it responds unauthorized without reading or changing any state

### Requirement: The cleanup supports a dry run and reports its state
The cleanup SHALL offer a dry run that destroys nothing and reports what it would do. Every run SHALL record, per prefix, how many images it examined, kept, destroyed and failed, the number of consecutive failed runs and the time of the last complete scan. The operator SHALL check this status manually, independently of whether the job runs.

#### Scenario: Dry run
- **WHEN** the operator runs the cleanup in dry-run mode
- **THEN** no image is destroyed and the counts are reported

#### Scenario: Job stops running
- **WHEN** the cron is no longer invoked
- **THEN** the operator's periodic check finds the last complete scan older than three days

### Requirement: Scans do not systematically skip images
Pagination, time budgets and rate limits SHALL NOT keep any image from being evaluated on later runs, and neither prefix SHALL starve the other. A scan SHALL cover its whole prefix, whatever the listing order: an image within its grace period SHALL NOT end it. A run that stops mid-page SHALL repeat that page. A complete scan SHALL record the candidates it left undestroyed and the creation time of the oldest.

#### Scenario: Referenced images fill the budget
- **GIVEN** the images a run can reach within its budget are all referenced
- **WHEN** later runs execute
- **THEN** they reach the images beyond that point instead of restarting from the same ones

#### Scenario: A recent image is listed before an old one
- **GIVEN** an image within its grace period is listed before an unreferenced image past it
- **WHEN** the scan completes
- **THEN** the recent image is kept and the old one is destroyed

#### Scenario: Image added behind a scan in progress
- **GIVEN** a scan spans several runs and an image is added before the point it reached
- **WHEN** the image is unreferenced and its grace period has passed
- **THEN** a later scan evaluates it

#### Scenario: Run stops mid-page
- **WHEN** the budget ends before every candidate of a page was attempted
- **THEN** the next run processes that page again and no candidate is skipped

#### Scenario: Destroys keep failing
- **GIVEN** a candidate's destroy fails on every run
- **WHEN** the scans complete
- **THEN** each complete scan reports it as undestroyed with its creation time, so the operator's check sees it
