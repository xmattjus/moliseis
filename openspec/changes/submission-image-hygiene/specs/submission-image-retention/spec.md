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
An upload SHALL be identified by its `public_id` under `content_submissions/`, and a copy by its `public_id` under `submissions/`. Any `submissions_assets` or `media` row whose Cloudinary delivery URL path resolves to that `public_id`, whatever its explicit port, cloud name, version, extension, transformation or status, SHALL count as a reference. This includes soft-deleted media and assets of rejected submissions. A URL whose path does not resolve SHALL NOT make another image unreferenced.

#### Scenario: Different URLs of the same image
- **GIVEN** two rows reference the same `public_id` with different versions or extensions
- **WHEN** the cleanup evaluates that image
- **THEN** it treats the image as referenced

#### Scenario: Historical URL with an explicit port
- **GIVEN** the only reference to an upload is a URL on `res.cloudinary.com:443`
- **WHEN** the cleanup evaluates that upload
- **THEN** it treats the upload as referenced

#### Scenario: Only a soft-deleted media row remains
- **GIVEN** the only reference is a `media` row with `deleted_at` set
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept

#### Scenario: Historical reference to an upload name
- **GIVEN** a row created before this change references an upload name under `content_submissions/`
- **WHEN** the cleanup evaluates that upload
- **THEN** the upload is kept

### Requirement: Ambiguous references stop destruction
A URL that seems to name an upload or a copy but does not resolve to its `public_id` SHALL be ambiguous. While any `submissions_assets` or `media` row holds an ambiguous URL, the cleanup SHALL destroy nothing. No new row SHALL store such a URL.

#### Scenario: Reference that cannot be resolved
- **GIVEN** a row names an upload in a form that does not resolve, such as an escaped path
- **WHEN** the cleanup checks references
- **THEN** the check fails, nothing is destroyed, the run is incomplete, and the operator's preflight lists the row

#### Scenario: Unrelated image
- **WHEN** a row holds a third-party URL that names no Cloudinary host, even with the word in its path, or a Cloudinary URL that names neither an upload nor a copy
- **THEN** it is not ambiguous and the cleanup goes on

#### Scenario: Cloudinary image inside another URL
- **WHEN** a row holds the URL of another site that carries the delivery URL of an upload, escaped or not
- **THEN** it is ambiguous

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
The cleanup SHALL offer a dry run that destroys nothing and reports what it would do. Every run SHALL record when it started and ended, whether it was complete, and per prefix how many images it listed, kept, destroyed and left undestroyed. The operator SHALL check these records manually, independently of whether the job runs.

#### Scenario: Dry run
- **WHEN** the operator runs the cleanup in dry-run mode
- **THEN** no image is destroyed and the counts are reported

#### Scenario: Job stops running
- **WHEN** the cron is no longer invoked
- **THEN** the operator's periodic check finds no complete run in the last three days

### Requirement: Destruction is proved before it is scheduled
Before the first destructive run, the operator SHALL establish that no reference is ambiguous and that no invocation or transaction of the earlier write contract is still running. The operator SHALL schedule the daily cleanup only after confirming that a destructive run removed a known unreferenced image, which existed just before the run, and that the CDN no longer delivers it. A complete run, or a count that includes images Cloudinary did not find, SHALL NOT be taken as that proof.

#### Scenario: No eligible image
- **WHEN** a complete dry run finds no unreferenced image past its grace period
- **THEN** no destructive run is sent and nothing is scheduled until one exists, and no grace period is lowered

#### Scenario: Sample removed
- **GIVEN** an eligible upload that Cloudinary returned just before the run
- **WHEN** the first destructive run ends, complete and with nothing undestroyed
- **THEN** the activation is verified only if Cloudinary no longer has that upload and its versioned, unversioned and transformed delivery URLs all answer 404

#### Scenario: Incomplete check of the sample
- **WHEN** a delivery form of the sample is missing from the check, or answers anything else than 404
- **THEN** the activation is not verified and nothing is scheduled

### Requirement: No image is skipped silently
Every run SHALL evaluate both prefixes from their beginning, whatever the listing order. A run that does not list them to the end, or cannot check a reference, SHALL be recorded as incomplete. Destroys that keep failing SHALL NOT keep the same other images from being attempted on later runs. The record SHALL show when the number of listed images exceeds half of what a run can list.

#### Scenario: A recent image is listed before an old one
- **GIVEN** an image within its grace period is listed before an unreferenced image past it
- **WHEN** the run completes
- **THEN** the recent image is kept and the old one is destroyed

#### Scenario: Time ends before every candidate was attempted
- **WHEN** the budget ends with candidates not attempted
- **THEN** the run records them as undestroyed, and later runs evaluate them again

#### Scenario: Destroys keep failing
- **GIVEN** enough failing destroys to use up the budget of a run
- **WHEN** later runs execute
- **THEN** the other candidates of both prefixes are attempted too, and the failing ones stay recorded as undestroyed

#### Scenario: More images than a run can list
- **WHEN** a run reaches its listing limit
- **THEN** it is recorded as incomplete, and the operator's periodic check finds it
