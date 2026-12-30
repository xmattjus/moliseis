# Design

## Context

See proposal.md for the motivation and #69 for the invariants. Facts that shape the approach, checked on `416c094` and, for aggregates only, in production on 30 December 2026:

- `places`, `events` and `media` are readable by anyone with `using (true)`, deleted rows included. Hiding an entry does not touch its media rows.
- `name`, coordinates and `events.start_date` are `NOT NULL`, and so are the URL, width and height of a photo. Installed apps cannot decode them as null, and one bad row stops their whole Sync.
- The app prefers `description_delta` over `description`.
- Any semantic change advances `modified_at`, so a changed or deleted row reaches the devices through the existing Sync. The local merge replaces the whole row and keeps saved items.
- `promote_content_submission` copies the URLs of the assets to `media` under the lock of the submission only. A guest submission can also be associated with an existing event (`target_event_id`), which copies nothing.
- The cleanup destroys managed names (`content_submissions/`, `submissions/`) that no `media.url` or `submissions_assets.url` holds. It does not look at text. Nothing destroys other names.
- No supported operation clears `deleted_at` or attaches a photo to an existing entry. Both are done by hand, in SQL.
- Change 2B is merged and has done its work in production. Its deltas are not archived yet.

## Goals / Non-Goals

**Goals:**

- Operations that changes 4 and 6 can use as they are, for one submission, one entry or one photo.
- No false success: every result that is not proved has its own name.

**Non-Goals:**

- Deciding provenance automatically, or reviewing historical content again.
- Deadlines, account state and refusal of new writes for an account in deletion (change 4).
- A replacement photo in the same operation. The withdrawal is complete without one. A new photo is a separate editorial action, with a new row and a new image name.
- The images that no row references, and any change of the cleanup, the importer, Sync or the Admin app.

## Decisions

### An operator tool, not an RPC or an Admin screen

`supabase/tools/withdraw_published_content.ts` has four commands: `inspect`, `withdraw`, `retire` and `check`. It connects directly to the database, like the tool of 2B. The decision needs a person, the volume is small (22 promoted submissions without an import record), and the image step must wait for minutes. An RPC would add a public surface and still need the tool for the images. Change 4 can add one later if its volume asks for it.

Reused as they are: `resolveReferences`, `isNamedInText`, `belongsToProject` and `safeCode` from 2B, the workspace and durable writes of the repair tool, `checkRetiredUrlEverywhere` of the audit, the Cloudinary calls in `_shared/cloudinary.ts`, and `parseQuillDelta` of `submit-content`. The bounded lookup wait of 2B is exported if it can be used without changing it. Not reused: the snapshot of 2B as a source of provenance, because it omits `target_event_id`, and its two private folders, because no original is saved here.

### Private notes are the record of direct use

`content_submissions.internal_notes` is private, already holds notes on 18 submissions without an import record, and is not written by the Admin app or by any public path. An editor appends one line in the transaction that changes the catalog:

```
[catalog-use] <place|event> <id>: <name, description, photo <media id>>
```

A new table or column would hold the same fact with more to maintain. Its weakness is a person who forgets it, so `inspect` also compares texts and images, and reports those matches as uncertain. Change 4 must run `inspect` and settle its results before it deletes private rows. Change 5 must keep the line while the published material remains.

### What a withdrawal writes

| Row | Change |
|---|---|
| Entry that stays | `description` and `description_delta` to null, or to a replacement validated together. A guest name needs a real replacement. |
| Entry that is hidden | As above, `deleted_at` set if it was not, and the name `Contenuto rimosso`. Verified facts can stay. |
| Photo | `deleted_at` set if it was not, URL `https://image-removed.invalid/`, credit and description to null. Identity, parent and dimensions stay. |
| Asset of a pending submission | Row deleted. |
| Asset of a final submission | URL `https://image-removed.invalid/`. `source_receipt` stays: it is the replay key, not a reference that delivers the image. |

- The neutral URL is the one that the 2B runbook already uses. If `deleted_at` is cleared by mistake, the app shows a missing photo and nothing of the original. The runbook excludes these rows from a restoration.
- A pending asset cannot take the neutral URL: promotion would accept it and publish a placeholder.
- If another mandatory value must go, it takes a fixed neutral value, and only in a hidden row: coordinates `0, 0`, or a timed start at `1970-01-01T00:00:00Z` without an end. Making columns nullable would break the Sync of installed apps.
- The link of an imported event stays, so that the importer does not propose it again.

Alternative: deleting the rows. Rejected, because devices learn of a removal only from a row with `deleted_at`, and promotions refer to entries with `on delete restrict`.

### One transaction, against the reviewed state

`inspect` writes a private decision file with the rows, their exact `modified_at` as text, and the linkage. The person fills it in. `withdraw` then, in one transaction:

1. locks every submission that holds an affected image or is linked to an affected entry, by ascending ID, then the entries, the assets and the media, each by ID;
2. reads rows and linkage again in a new statement, and writes nothing if anything differs, or if a photo of an entry to hide has no decision;
3. writes;
4. refuses, and so rolls back, if a withdrawn image is no longer in any row but a text still names it.

The first lock is the one that promotion takes, and in the same order, so a promotion either is visible at step 2 or finds the asset already changed. A second run finds every row in its final state and writes nothing.

Withdrawn text that stays in a pending submission can still be promoted. The tool cannot decide the moderation, so it reports the withdrawal as open until that submission is rejected or deleted.

### Images: record first, then two paths

Before the commit, the tool saves in the private folder the identity of each affected image and every URL known for it: those in the rows, versioned and unversioned, and the derived ones that Cloudinary lists. The cleanup may destroy the image soon after the commit, and then nobody could list them. A withdrawal of text alone needs no Cloudinary call.

| Image | Path |
|---|---|
| Still referenced | Retained, with the confirmation of a person for each remaining use, or unresolved. |
| Managed name | The daily cleanup (03:20 UTC) destroys it, once it is old enough. The tool never does. The authorization to withdraw says so. |
| Other Cloudinary name | `retire`, with its own authorization. |
| Another site | Reference only. |

`retire` handles one image at a time. Its gate, right before the destroy, needs: a fresh snapshot where no row and no text names the image; an import that is absent or `associated`, whose claim can never be used again, because `started` and `refused` belong to the recovery of the importer; and the recorded `asset_id` and version still under that name. It writes its intention, sends one destroy with CDN invalidation, and looks the image up after 30 seconds, 2 and 5 minutes. After a lost answer the lookup decides. It never sends a second destroy without a new gate.

After the commit no supported writer can add a reference to such a name: promotion copies only from existing assets, new associations point only at new copies, and the importer uses only a name it just created. A person who writes SQL is the exception, so the runbook allows no manual catalog change between the gate and the lookup.

`check` closes an image only when it is absent by lookup and every recorded URL answers 404 on the three delivery networks. It does the same for managed images, one by one, because the counts of the cleanup prove nothing about a single image. Its URLs are not requested before the destroy, so that the check itself does not fill the CDN caches.

### Historical content

The attestation of the owner settles the rows of 30 December 2026, so this change withdraws nothing and assigns no origin to old rows. It also settles what #69 left to change 3 about the 71 originals of 2B. Their private extract is then kept only for a restore from a backup older than the closure of 2B, and is deleted when none is left, by 31 March 2027 at the latest.

For later content the tool compares `modified_at` with the date of the attestation, and the creation of the image in Cloudinary, since assets have no date. A later date means only that a person must decide. A correction to a date also advances `modified_at`, so it is not proof of new material.

### Restored backups

The project has no automatic backup today, but private dumps can exist. For each withdrawal the operator keeps the table, row ID, creation date, action, time and any replacement text, and nothing withdrawn. The step for a restored database in the 2B runbook repairs only images that are gone. The new step applies every later withdrawal again before the database is opened to clients, also for text and for retained images. The record is deleted when no backup from before the withdrawal is left. Change 4 sets the lifetime of the backups for deletion requests.

### One new capability

All requirements are new and in one capability. A delta to the retention or metadata capability would touch text that 2B has not archived yet.

## Risks / Trade-offs

- [An editor forgets the note] → `inspect` compares texts and images. A rewritten text cannot be found, and the runbook says it.
- [An Admin replay adds a deleted photo again to a pending submission, while its upload still exists, about 48 hours] → The photo stays private until a promotion. `check` reads the references again, and a pending submission keeps the withdrawal open.
- [A photo stays on a device that has not synchronized, in an open screen or in the image cache] → Accepted and stated. Sync runs at most every three days, when the app starts, or on request.
- [Copies that others made, search engines] → Outside the control of Molise Is.
- [An ambiguous reference blocks the cleanup, and the month passes] → Existing incident of the 2A runbook. `check` reports the image after two missed runs.
- [A wrong withdrawal] → Text can be written again. An image cannot, once destroyed. Hence the dry run and the separate authorization.

## Migration Plan

Merging deploys nothing. The capability is operational when the runbook is merged and the acceptance of the tasks has passed. There is no rollback to plan: without the tool, everything works as before.

Order with 2B: its last check, on the cleanup of 31 December, and its archive do not block the implementation. This change is archived after 2B.
