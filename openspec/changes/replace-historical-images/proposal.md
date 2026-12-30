# Proposal

## Why

Photos referenced before change 2A of [#69](https://github.com/xmattjus/moliseis/issues/69) can still expose personal metadata on the public CDN, so invariant 19 does not hold for them yet. #69 allows change 4 only after these images are fixed and audited.

## What Changes

- A private, operator-run tool replaces every historical Cloudinary reference that is not proven clean, and every reference to a reusable upload name, with a sanitized copy. It covers hidden parents, deleted media and submissions of any status.
- Each replacement is atomic, checks the values it expects under the lock that promotion takes, and keeps row identity, parents, status, credits, deletion state and Admin replay.
- The tool destroys each old original only behind its own gate. Its removal is proved for storage and for every recorded delivery URL.
- The retired-URL check gains one narrow alternative to HTTP 404, for an upload name that was used again by a different, clean image. The default stays 404 only.
- A runbook covers one operator session, its interruption and its recovery. A fresh audit of every reference closes the change.

Nothing changes for users, installed apps, the upload preset, the deployed functions, the database schema or the scheduled cleanup.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `published-image-metadata`: adds the inventory, replacement, retirement and closure of historical images. Changes the check of retired URLs to admit a proven reuse of an upload name.
- `submission-image-retention`: applies the copy window to a historical replacement, and gives each submission its own copy.
- `admin-submission-save-idempotency`: keeps replay working after a historical upload is replaced.

## Impact

- **Code:** a new tool, its tests and its runbook in `supabase/tools/`; small extensions of `supabase/functions/_shared/cloudinary.ts`, `audit_image_metadata.ts` and `repair_submission_images.ts`. No migration and no deployment.
- **Production data:** `media` and `submissions_assets` rows, and Cloudinary originals. Destroying an original cannot be undone.
- **Users:** an installed app that has not synchronized shows a missing photo until its next Sync, if it does not hold that photo in its cache.
- **Not covered:** publication rights and withdrawal (change 3), the shared Admin API limiter (#91), backend observability (#92), and Cloudinary images that no row references.
