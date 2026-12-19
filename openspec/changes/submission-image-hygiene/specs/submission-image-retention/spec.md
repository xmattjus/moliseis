# Spec Delta

## Purpose

Bound the lifetime of app-uploaded Cloudinary images that no row references, without ever destroying an image that a committed or concurrently committing reference still needs.

## ADDED Requirements

### Requirement: References are counted by asset identity
An app-uploaded image SHALL be identified by its `public_id` under `content_submissions/`. Any `submissions_assets` or `media` row whose Cloudinary delivery URL path resolves to that `public_id`, whatever its cloud name, version, extension, transformation or status, SHALL count as a reference. This includes soft-deleted media and assets of rejected submissions. A URL whose path does not resolve SHALL NOT make another image unreferenced.

#### Scenario: Different URLs of the same image
- **GIVEN** two rows reference the same `public_id` with different versions or extensions
- **WHEN** the cleanup evaluates that image
- **THEN** it treats the image as referenced

#### Scenario: Only a soft-deleted media row remains
- **GIVEN** the only reference is a `media` row with `deleted_at` set
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept

#### Scenario: Image shared by two guests
- **GIVEN** two submissions from different guests reference the same image and one of them is deleted
- **WHEN** the cleanup evaluates that image
- **THEN** the image is kept because one reference remains

### Requirement: Unreferenced images are destroyed within a month
An app-uploaded image that has no references and was uploaded more than 48 hours ago SHALL be destroyed, together with its CDN copy, by a daily cleanup. In normal operation this destroys an image within a month of its upload or of the removal of its last reference, whichever is later. The 48-hour grace period is a cleanup policy, not a concurrency guarantee.

#### Scenario: Recent orphan
- **WHEN** an unreferenced image was uploaded less than 48 hours ago
- **THEN** the cleanup keeps it

#### Scenario: Old orphan
- **WHEN** an unreferenced image was uploaded more than 48 hours ago
- **THEN** the cleanup destroys it and invalidates its CDN copy

#### Scenario: Reference check fails
- **WHEN** the cleanup cannot establish the reference state of an image
- **THEN** it does not destroy that image

### Requirement: Destruction does not race new references
The system SHALL record a destruction before calling Cloudinary, after confirming under a per-image lock that no reference exists. While the destruction is recorded, no new reference to that image SHALL be committed. Images outside `content_submissions/` SHALL be neither destroyed nor refused by this capability.

#### Scenario: Duplicate lookup followed by cleanup
- **GIVEN** preparation returned an existing orphan older than the grace period to a guest
- **WHEN** the cleanup records its destruction before the guest's submission commits
- **THEN** the submission is refused as unavailable and no row references a destroyed image

#### Scenario: Association commits first
- **WHEN** a Public or Admin association of an image commits before the cleanup takes the image's lock
- **THEN** the cleanup sees the reference and does not record a destruction

### Requirement: Coordination transitions are fenced
Each coordination record SHALL carry a generation that changes with every new reservation. A reservation SHALL NOT replace a pending destruction. A confirmation or reopening SHALL take effect only when the current generation and object still match the ones the caller observed. Otherwise it SHALL change nothing.

#### Scenario: Stale reservation
- **GIVEN** a destruction of object B is pending
- **WHEN** a worker with an older observation of object A tries to reserve the same image
- **THEN** the pending destruction of B is unchanged

#### Scenario: Stale confirmation
- **GIVEN** a confirmation for object A is delayed while a newer reservation for object B is pending
- **WHEN** the confirmation for A arrives
- **THEN** the state of B is unchanged and new references stay refused

#### Scenario: Stale verification of a re-upload
- **GIVEN** a request verified object B against generation G, then paused
- **WHEN** B and later C were destroyed, and the request resumes against generation H
- **THEN** the association is refused as unavailable

### Requirement: Destruction targets the examined object
A destruction and its retries SHALL reach only the object the cleanup examined. While a destruction is pending, no upload of that `public_id` SHALL be authorized, and a destruction SHALL NOT be reserved while an upload authorized for a destroyed image can still be used. A later upload with the same `public_id` creates a different object that SHALL NOT be destroyed by an earlier destruction or its retry.

#### Scenario: Preparation during a pending destruction
- **GIVEN** a destruction of an image is pending
- **WHEN** a guest or Admin prepares an upload of the same content
- **THEN** preparation refuses it recoverably and signs nothing

#### Scenario: Reservation after a recent signature
- **GIVEN** preparation signed an upload for a destroyed image less than two hours ago
- **WHEN** the cleanup tries to reserve that image
- **THEN** it does not reserve it in this run

#### Scenario: Stale retry after a re-upload
- **GIVEN** object A was destroyed and the same image was uploaded again as object B
- **WHEN** a reconciliation of the destruction of A runs
- **THEN** it finds a different object, confirms without destroying, and B remains available

### Requirement: Uncertain destructions are reconciled
A destruction whose outcome is unknown, because of a timeout, a crash or a lost response, SHALL stay recorded and SHALL be reconciled by a later run. It SHALL be marked destroyed only when Cloudinary confirms that the examined object is absent. Overlapping runs SHALL NOT cause an improper destruction.

#### Scenario: Timeout after a successful destroy
- **WHEN** Cloudinary destroyed the object but the response was lost
- **THEN** a later run finds the object absent and marks the destruction complete

#### Scenario: Certain failure
- **WHEN** Cloudinary reports that the destroy failed
- **THEN** the destruction stays pending, new references stay refused, and a later run retries it

#### Scenario: Overlapping runs
- **WHEN** two cleanup runs process the same image
- **THEN** at most the examined object is destroyed and the recorded state stays consistent

### Requirement: Destroyed images are not referenced again without a new upload
After a destruction is recorded, a new reference to that `public_id` SHALL be accepted only when the current Cloudinary object is verified as a different object from the one destroyed, against the current generation, and the receipt's URL and dimensions match that object. A URL version alone SHALL NOT prove that a new upload exists.

#### Scenario: Stale URL with an edited version
- **GIVEN** an image was destroyed
- **WHEN** a request associates its URL with a different version number and no new object exists
- **THEN** the association is refused as unavailable

#### Scenario: Old receipt after a re-upload
- **GIVEN** object A was destroyed and the image was uploaded again as object B with different dimensions
- **WHEN** a request associates a receipt carrying A's URL and dimensions
- **THEN** the association is refused as unavailable, and the recovery uploads or prepares the image again

#### Scenario: Valid re-upload
- **GIVEN** an image was destroyed and later uploaded again
- **WHEN** a request associates it, and the current object differs from the destroyed one under an unchanged generation
- **THEN** the association is accepted

### Requirement: Only the operator's cron can run the cleanup
The cleanup SHALL require a dedicated operator secret, distinct from other cron secrets, and SHALL check it before any privileged access. A Public or Admin session SHALL NOT start a scan, a reservation or a destruction.

#### Scenario: Missing or wrong secret
- **WHEN** the cleanup is invoked without the secret, with a wrong one, or with only a user session token
- **THEN** it responds unauthorized without reading or changing any state

### Requirement: The cleanup supports a dry run and reports its state
The cleanup SHALL offer a dry run that makes no change to Cloudinary or to recorded destructions and reports what it would do. Every run SHALL record how many images it examined, kept, destroyed and failed, how many destructions remain to reconcile, the number of consecutive failed runs, and the time of the last complete scan. The operator SHALL check this status manually, independently of whether the job runs.

#### Scenario: Dry run
- **WHEN** the operator runs the cleanup in dry-run mode
- **THEN** no image is destroyed, no destruction is recorded, and the counts are reported

#### Scenario: Job stops running
- **WHEN** the cron is no longer invoked
- **THEN** the operator's periodic check finds the last complete scan older than three days

### Requirement: Scans do not systematically skip images
Pagination, time budgets and rate limits SHALL NOT keep any image from being evaluated on later runs. A run that stops before the end SHALL NOT be recorded as a complete scan. If a single run cannot scan every image, the cleanup SHALL resume from where the previous run stopped.

#### Scenario: Referenced images fill the budget
- **GIVEN** the images a run can reach within its budget are all referenced
- **WHEN** later runs execute
- **THEN** they reach the images beyond that point instead of restarting from the same ones
