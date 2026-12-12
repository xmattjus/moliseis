## Purpose

Define the common intake and Cloudinary upload contract for images attached through the Public form and Admin editor.

## ADDED Requirements

### Requirement: Submission image intake uses common eligibility and order

Both editors SHALL accept at most five images per submission, counting images already associated when applicable, and reject files larger than 10 MiB. Within the live local selection, they SHALL reject duplicates by content using the existing SHA-1 digest. Live and eligible recovered files SHALL use the same checks. Process eligible candidates in intake order, preserve the order of accepted images and keep other eligible candidates when one fails.

#### Scenario: Either editor picks more images than it can accept
- **WHEN** a Public form or new Admin submission receives a batch containing an oversized file, duplicates of selected content, and enough eligible files to reach capacity
- **THEN** it accepts only the first eligible unique files that fit, in intake order, and preserves earlier selections

#### Scenario: Recovered images compete for the last slot
- **GIVEN** a restored Public form with four accepted images
- **WHEN** ordered lost picker results include a duplicate and two eligible distinct files
- **THEN** the same live intake rules skip the duplicate and admit only the first eligible file

### Requirement: Submitters share the prepared Cloudinary upload contract

Both editors SHALL use the existing Cloudinary preparation and direct upload path. Preparation SHALL preserve caller authorization and content-addressed reuse. Direct upload uses the prepared signed fields and retains existing bounded internal retries, progress and cancellation. Preparation, direct upload and backend association SHALL remain separate results.

#### Scenario: Preparation reuses a stored image
- **WHEN** preparation confirms that the image content already exists
- **THEN** the editor uses the returned metadata without a direct upload, while requiring its own backend acknowledgement of the association

#### Scenario: Preparation requires a direct upload
- **WHEN** preparation returns a valid signed upload contract
- **THEN** the uploader sends the file to Cloudinary under that contract and retains the existing progress, cancellation and bounded internal retry behavior

#### Scenario: Preparation or upload has no usable result
- **WHEN** preparation fails or the direct upload terminates without usable metadata
- **THEN** the editor reports failure at that boundary and does not attempt to persist that image using unconfirmed upload metadata
