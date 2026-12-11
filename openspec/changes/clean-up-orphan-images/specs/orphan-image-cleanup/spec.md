# Orphan Image Cleanup

## Purpose

Destroy app-uploaded Cloudinary images that no stored row references, within declared deadlines and without ever breaking a live reference.

## ADDED Requirements

### Requirement: Image destruction never breaks a live reference

App-uploaded images SHALL be destroyed only through one path, which acts only on app-upload IDs of the project's cloud. That path SHALL retire the image before rechecking references, keep any image that is still referenced, destroy the others with CDN invalidation and record the outcome. No new suggestion or association SHALL reference an upload made before its retirement, and upload preparation SHALL NOT return an image being retired.

#### Scenario: Writer starts before cleanup marks the image

- **WHEN** a public submission or Admin association has read no tombstone and has not committed when cleanup checks the image's references
- **THEN** cleanup waits for it and keeps the image once the reference commits

#### Scenario: Cleanup marks the image before the writer

- **WHEN** cleanup has committed the tombstone before a writer checks it
- **THEN** the writer refuses the reference and no stored row points to a destroyed upload

#### Scenario: Future version presented before destruction is confirmed

- **WHEN** a writer presents a URL of the retired image with a version later than the tombstone while its destruction is unconfirmed
- **THEN** the writer refuses the reference

#### Scenario: Promotion and account deletion during a scan

- **WHEN** a promotion copies an image into `media` and an account deletion then removes its staging row while cleanup checks that image
- **THEN** cleanup sees at least one of the two references and keeps the image

#### Scenario: Preparation during an unconfirmed destruction

- **WHEN** upload preparation finds an existing image whose destruction is unconfirmed
- **THEN** it returns a distinct retryable error and no URL of that image

#### Scenario: Destroy retried after a lost response

- **WHEN** a destroy succeeded but its response was lost, identical bytes were then uploaded again, and the destroy is retried
- **THEN** the retry targets only the originally selected asset and the new upload stays available

#### Scenario: Re-upload after destruction

- **WHEN** identical bytes are uploaded again after the destruction was confirmed, even within the second of the marking
- **THEN** the new upload, or a newer deduplicated upload of the same bytes returned by preparation, can be referenced normally

### Requirement: Image cleanup meets the declared deadlines

One cleanup job SHALL destroy unreferenced app uploads within 30 days of upload or, if later, 30 days after their last reference is removed, including references removed by an account deletion. Images still referenced elsewhere SHALL be kept. An account deletion SHALL NOT need a per-request image queue. The job SHALL report failed destroys and incomplete scans.

#### Scenario: Recently uploaded image of a deleted account

- **WHEN** an account is deleted one day after uploading an exclusive image
- **THEN** that image is destroyed within 30 days of the deletion request, independently of its age

#### Scenario: Image shared with another account

- **WHEN** an image of a deleted account is still referenced by another guest's suggestion
- **THEN** the image is kept

#### Scenario: Upload never submitted

- **WHEN** an image was uploaded but never referenced
- **THEN** it is destroyed no later than 30 days after upload

#### Scenario: Reference removed after a long time

- **WHEN** staff removes the only reference to an image uploaded 40 days earlier
- **THEN** the image is destroyed within 30 days of the removal, normally at the next weekly run

### Requirement: Image cleanup leaves margin for a skipped run

The weekly job SHALL take unreferenced uploads older than 7 days, so that with one skipped run the first attempt still leaves at least 9 days before each declared deadline. Every run SHALL resolve all unconfirmed tombstones before taking new candidates.

#### Scenario: One weekly run is skipped

- **WHEN** an orphan becomes a candidate and the next weekly run does not happen
- **THEN** the operator is alerted, and the recovery run or the following run still destroys it within 30 days of its upload

### Requirement: Missed or incomplete cleanup runs are detected and recovered

Every run SHALL record a summary outcome; a failed destroy, an unconfirmed tombstone or a failed Auth deletion SHALL make it incomplete, and a report-only run SHALL NOT count as a successful cleanup. A Sentry cron monitor, independent of the job's schedule, SHALL alert the owner within 24 hours of the scheduled time when a run does not start, reports a failure or exceeds its maximum duration. A manual recovery run SHALL follow without waiting for the next scheduled run.

#### Scenario: Scan incomplete with a provider error

- **WHEN** a run's Cloudinary listing stops early or a destroy fails, in the same cycle as a skipped run
- **THEN** the run is recorded as incomplete, the operator is alerted, and a recovery run within the margin completes the scan and retries the destroy

#### Scenario: Process stops between destroy and confirmation

- **WHEN** the tool destroyed an orphan and stopped before confirming its tombstone
- **THEN** the next run resolves the unconfirmed tombstone from its recorded `asset_id`, and identical bytes can be uploaded and referenced again

### Requirement: The weekly run starts without manual intervention

A configured scheduler SHALL start the job weekly in the mode set for the environment, without manual intervention.

#### Scenario: Scheduled start observed

- **WHEN** the scheduled time arrives
- **THEN** the job starts automatically in the configured mode and checks in to the monitor of that mode

### Requirement: Monitoring carries no personal data

Monitor check-ins SHALL carry only the run outcome and reference, never user data or asset URLs.

#### Scenario: Failure check-in

- **WHEN** a run fails while processing an image of a deleted account
- **THEN** its check-in reports the failure and the run reference only
