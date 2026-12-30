# Proposal

## Why

Molise Is cannot yet withdraw a guest's original text or photo from the public catalog, keep the entry when it stands on its own, and prove that the image is gone. This is change 3 of [#69](https://github.com/xmattjus/moliseis/issues/69) (invariants 10, 11 and 12), and it must be operational before change 4 (account deletion) is released.

Hiding an entry is not a withdrawal: a hidden row, and the photos of a hidden entry, stay readable through the public API, and clearing `deleted_at` publishes them again.

## What Changes

- A private, operator-run tool finds what a submission may have contributed to the catalog, and withdraws or replaces the parts that a person chose. It is a dry run unless its execution is requested for a named project.
- A withdrawal removes the material from the rows themselves. Restoring the entry, a later promotion or a normal Sync cannot bring it back.
- The entry stays when it can stand on its own, and is hidden otherwise.
- Destroying an image is a second operation, with its own authorization. Images with managed names are left to the daily cleanup. Any other image is destroyed by the tool, only when no reference is left. Both are complete only when storage and every recorded delivery URL prove it.
- Editors record a contribution used outside promotion in the existing private notes of the submission, so that it can be found again.
- A runbook covers the session, its interruption and a database restored from an older backup.

No historical content is withdrawn. The owner attested the provenance of the content that existed on 30 December 2026. The attestation covers nothing added or changed later.

## Capabilities

### New Capabilities

- `published-content-withdrawal`: finding, withdrawing and replacing published contributions, and retiring their images.

### Modified Capabilities

None. The retention, metadata, promotion and Sync requirements stay as they are, and the new capability builds on them.

## Impact

- **Code:** one tool, its tests and its runbook in `supabase/tools/`, a database suite in `supabase/tests/`, and a few exports from the tool of change 2B. No migration, function deployment, dependency or app release.
- **Production data:** none in this change. Each later use needs its own authorization, and a destroyed image cannot be recovered.
- **Users:** a device shows withdrawn content until its next Sync, and an open screen or the image cache can hold it longer.
- **Not covered:** account deletion and its deadlines (change 4), ordinary retention (change 5), handling of rectification requests (change 6), the images that no row references, #91 and #92.
