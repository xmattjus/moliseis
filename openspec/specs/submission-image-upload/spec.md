# submission-image-upload Specification

## Purpose

Define the common intake and Cloudinary upload contract for images attached through the Public form and Admin editor.

## Requirements

### Requirement: Submission image intake uses common eligibility and order

Both editors SHALL accept at most five images per submission, counting images already associated when applicable, and reject files larger than 10 MiB. Within the live local selection, they SHALL reject duplicates by content using the existing SHA-1 digest. Process eligible candidates in intake order, preserve the order of accepted images and keep other eligible candidates when one fails.

#### Scenario: Either editor picks more images than it can accept
- **WHEN** a Public form or new Admin submission receives a batch containing an oversized file, duplicates of selected content, and enough eligible files to reach capacity
- **THEN** it accepts only the first eligible unique files that fit, in intake order, and preserves earlier selections

#### Scenario: A new pick competes with restored photos for the last slot
- **GIVEN** a restored Public form with four accepted images
- **WHEN** a new live pick returns a duplicate and two eligible distinct files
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

### Requirement: Upload preparation strips personal metadata server-side
Every signed upload contract SHALL include the server-chosen transformation that removes personal metadata from the stored upload, and the content preset SHALL apply the same one. A client request SHALL NOT be able to remove or replace it. An upload SHALL NOT be taken for sanitized because of its date or of the signature it used: it is an intermediate image, and only its copy can be referenced.

#### Scenario: Client asks for no transformation
- **WHEN** a preparation request omits or nulls its size limits
- **THEN** the signed contract still includes the metadata-stripping transformation

#### Scenario: Signature from before a change of the transformation
- **WHEN** an animated GIF is uploaded with a signature issued before the transformation was corrected, and is then submitted
- **THEN** the upload may keep its metadata, and the submission references only its sanitized copy

### Requirement: Association copies the uploaded image server-side
When a new Public submission, Admin staged association or Admin addition to a saved submission names an uploaded image, the server SHALL copy it, from a source URL it builds from the validated upload `public_id` and its own cloud name, into a unique copy, and SHALL persist the copy's URL and dimensions instead of the client's. The server SHALL NOT fetch a URL chosen by the client.

#### Scenario: Admin adds a photo to a saved submission
- **WHEN** an Admin adds a photo to a submission that already exists
- **THEN** the stored row references a copy, and an upload destroyed meanwhile is refused with `ASSET_UNAVAILABLE`

#### Scenario: Client sends other dimensions
- **WHEN** a request reports dimensions that differ from the uploaded image
- **THEN** the stored row carries the copy's dimensions

#### Scenario: Receipt that is not an upload name
- **WHEN** a request names an image URL that is not an upload of this account under `content_submissions/`
- **THEN** it is refused as invalid and nothing is copied or written

### Requirement: Copies are stored as WebP
A copy SHALL be stored as WebP whatever its accepted source format, also when the WebP is larger than the source. An answer that shows another format or name SHALL be refused.

#### Scenario: Photo that is larger as WebP
- **WHEN** the uploaded image is a JPEG whose WebP is larger, or an animated GIF
- **THEN** the stored copy is a WebP, animated if its source is

#### Scenario: Copy stored in another format
- **WHEN** Cloudinary answers that it stored the copy in a format other than WebP
- **THEN** the server responds with `ASSET_COPY_UNAVAILABLE` and writes nothing

### Requirement: Failed copies are diagnosable
The server SHALL log why each copy failed as a bounded category, without provider text, URLs or exception messages. The category SHALL keep the first failure also when the source is then missing, although a missing source alone decides the response.

#### Scenario: Copy refused for its format
- **WHEN** a copy is refused because it was not stored as WebP
- **THEN** the log names the stored format, and the response is chosen as for any other copy failure

#### Scenario: Copy refused for its format, source then missing
- **WHEN** a copy is stored as JPEG and the lookup then finds that the upload no longer exists
- **THEN** the server responds with `ASSET_UNAVAILABLE`, and the log names both the stored format and the missing source

### Requirement: Unavailable images are refused recoverably
When the uploaded image of a new association no longer exists, the server SHALL refuse the association with the recoverable code `ASSET_UNAVAILABLE` (409). When the copy fails for any other reason, including a lookup that cannot tell whether the upload exists, it SHALL use the retryable `ASSET_COPY_UNAVAILABLE` (503). Either way it SHALL write nothing, and a new upload or attempt SHALL be able to succeed.

#### Scenario: Upload destroyed before submission
- **WHEN** a new Public submission names an upload that the cleanup already destroyed
- **THEN** the server responds with `ASSET_UNAVAILABLE`, commits no submission, asset or quota change, and the installed app keeps the form for a retry that uploads the image again

#### Scenario: Copy times out
- **WHEN** the copy of an image times out and the lookup of the upload also fails
- **THEN** the server responds with `ASSET_COPY_UNAVAILABLE`, writes nothing, and does not treat the timeout as proof of absence

### Requirement: Copies of submissions that are not created are limited
Before copying the images of a new Public submission, the server SHALL reserve them against two hourly limits, per user and shared by all users, enforced by the database also for concurrent requests. Creating the submission SHALL release its reservation. The shared limit and a cleanup run SHALL fit together in the hourly limit of the Cloudinary Admin API, which other callers also use. No replay or refusal SHALL consume daily quota. Those decided before copying SHALL reserve and copy nothing.

#### Scenario: Outcome known from the initial lookup
- **WHEN** the initial lookup finds a replay or an exhausted daily quota
- **THEN** the server answers without reserving or copying any image

#### Scenario: Outcome decided after the reservation
- **WHEN** a concurrent replay, a late refusal for the daily quota or a failure is decided after the images were reserved or copied
- **THEN** the reservation counts against the hourly limits until it expires, one hour after it was made, and any unreferenced copy is left to the cleanup of `submission-image-retention`

#### Scenario: Batch with a missing photo sent again and again
- **WHEN** a user keeps sending a submission with valid photos and one that no longer exists
- **THEN** after 25 images within an hour the server answers 429 and makes no further copy or lookup

#### Scenario: Many users fail together
- **WHEN** the reserved images of all users reach 150 within an hour
- **THEN** further new submissions with photos are refused with the retryable `ASSET_COPY_UNAVAILABLE`, without a copy

#### Scenario: Attempts after the shared limit
- **WHEN** users keep trying while the shared limit is reached
- **THEN** the refused attempts reserve nothing, and places are free again only as the reservations of others expire or their submissions are created

#### Scenario: Legitimate retry
- **WHEN** a submission succeeds after a refused attempt
- **THEN** it is created with the usual quota, and its own reservation is released

#### Scenario: Release fails
- **WHEN** the submission was created but its reservation cannot be released
- **THEN** the server still answers that it was created, and the reservation expires by itself
