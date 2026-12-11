# Proposal

## Why

When a guest account is deleted, its published places and events stay in the catalog and may still carry the contributor's name, contact details or photos. `delete-guest-account-data` records a review entry with minimal evidence for each one; this change defines how operators resolve those entries and how a removed photo disappears from the app, the website and Cloudinary.

## What Changes

- Operators resolve each review entry within 30 days of the deletion request, removing the contributor's personal data from title, descriptions, credits and photos while keeping objective information and legitimate third-party data.
- Entries without a reference to a published entry are located through their title, locality and dates; an uncertain match is recorded and the catalog left intact.
- The contact name, email and asset IDs in a review entry are treated as unverified evidence. A name that does not match is not assumed to be a third party's; unresolved identifying material is checked before the entry closes.
- A photo is only removed; replacement is left to a later editorial change. The `media` row is removed logically and its public fields are redacted, so sync propagates the removal, public reads no longer expose the old URL, the removed row stops referencing the image for `clean-up-orphan-images`, and a restore cannot republish it.
- Resolution clears the evidence and records the outcome and reason. Corrections reach installations through sync and the website through a corrective deploy.
- The treatment of contributors' original photos is decided before implementation, in light of Apple's account deletion guidance.

## Capabilities

### New Capabilities

- `published-contribution-review`: resolution of review entries on published entries derived from deleted accounts, including photo removal compatible with sync.

### Modified Capabilities

None.

## Impact

- Supabase: a service-role resolution operation that clears evidence and records the outcome; a service-role photo removal operation that redacts the `media` row.
- Operator runbook and a website redeploy procedure.
- Depends on `delete-guest-account-data` for review entries and on `clean-up-orphan-images` for destroying removed photos.
