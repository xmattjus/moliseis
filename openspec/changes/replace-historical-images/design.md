# Design

## Context

See proposal.md for the motivation. #69 is the authority for the invariants, and the archived [2A design](../archive/2026-12-30-submission-image-hygiene/design.md) for the guarantees kept here, above all its section "Contract with changes 3, 4 and the historical-images change". The current code sets these constraints:

- **References are URL text**, in `media.url` and `submissions_assets.url`. The only runtime writer that puts an existing URL in a new row is `promote_content_submission`. It locks the submission, then copies the URLs of its assets into `media`.
- **No supported path can replace a historical row.** `add_submission_assets` and `delete_submission_asset` refuse a submission that is not pending, and nothing updates `media`.
- **Promotion is blocked by data, not by a switch.** It answers `asset_not_sanitized` while an asset of the submission has a `content_submissions/` name. A flagged image at the root of the account does not block it.
- **Admin replay reads `source_receipt`, or `url` when that is null.** Rows from before 2A have no receipt, so their old URL is the only key of their replay.
- **The scheduled cleanup destroys unreferenced uploads older than 48 hours**, every day at 03:20 (`20 3 * * *`). A historical upload becomes its candidate as soon as its last reference is replaced. Root names are outside both of its prefixes, so nothing ever removes them.
- **Sync carries a replacement by itself.** `private.set_media_modified_at` advances `modified_at` when `url`, `width` or `height` change, also on a deleted row. The client takes the newer row whole, and `deleted_at` stays what it was. The app requests `media.url` as stored, without a transformation.

### Dated observations

From the operator, 30 December 2026. They size the work and are never targets: the plan command measures everything again.

| | |
|---|---|
| References | 484, of which 27 hotlinks (out of scope) and 457 in scope, on 410 originals |
| Cloudinary images | 1,189 |
| Working set | 71 originals: all 35 uploads, 36 at the root |
| Affected rows | 70 `media`, 47 `submissions_assets` |
| Flagged files | 21: 5 with device or capture time, 16 with unclassified fields, of which 15 are ICC profiles |
| Not inspectable without a warning | 29. All were clean after the transformation chosen here |
| Pilot copies | 33, all clean with equal size and alpha, then removed. Largest mean difference per channel 3.75 of 255, for a camera profile |
| Rights | 14 originals carry an IPTC `SpecialInstructions` field with an `FBMD` string. It proves no right of use |

### Provider facts

| Fact | Source |
|---|---|
| The Admin API allows 500 calls per hour on the free plan and answers 420 above it. Every request counts as one. Headers give the calls left and the renewal | [Usage limits](https://cloudinary.com/documentation/admin_api#usage_limits). The account showed 500 on 2026-12-29 |
| The Upload API, destroy included, is not rate limited | [Upload API reference](https://cloudinary.com/documentation/image_upload_api_reference) |
| Listing returns up to 500 images per page with `next_cursor`; `public_ids` returns up to 100 named images in one call. Both give `asset_id`, version, format, size in bytes and dimensions | [List resources](https://cloudinary.com/documentation/admin_api#get_resources) |
| The details of one image add its derived images, up to 100 per page, and its `etag`, but the `etag` only with `media_metadata=true` | [Get details by public ID](https://cloudinary.com/documentation/admin_api#get_details_of_a_single_resource_by_public_id) |
| Free plan: 10 MB and 25 megapixels per image, 50 megapixels over all frames | [Plans](https://cloudinary.com/pricing/compare-plans) |
| `fl_strip_profile` converts to sRGB, then removes the ICC profile. `fl_force_strip` removes EXIF, IPTC and XMP except `DigitalSourceType` | [strip_profile](https://cloudinary.com/documentation/transformation_reference#fl_strip_profile), [force_strip](https://cloudinary.com/documentation/transformation_reference#fl_force_strip) |
| `invalidate` on destroy covers the image and its transformed versions, usually within seconds to minutes. Otherwise a copy can stay on the CDN for up to 30 days | [destroy](https://cloudinary.com/documentation/image_upload_api_reference#destroy), [Invalidate](https://cloudinary.com/documentation/invalidate_cached_media_assets_on_the_cdn) |
| Some legacy accounts invalidate only some URL forms, depending on the version and on slashes in the name. Signed URLs are not invalidated by default | [Invalidate](https://cloudinary.com/documentation/invalidate_cached_media_assets_on_the_cdn) |

**Observed on this account in 2A:** a destroy by `asset_id` is refused. A destroy by `public_id` with `invalidate=true` cleared the versioned, unversioned and transformed URLs of a name **with** a slash in about 15 seconds. **Not observed:** the same for a root name, which has no slash. The first retirement is therefore a pilot (see Retirement).

**Assumed:**

- A check from the operator's machine stands for every location of each delivery network. It sees one, and nothing here can see the others. It must see every **network**, though, and `res.cloudinary.com` does not show them all. On 30 December 2026 its DNS gave Cloudflare and Fastly in Europe, and also Akamai in Australia, South Africa, Japan, India and China. Each has its own cache, and each answers at its own host name: `resc`, `resf` and `resa.cloudinary.com`. In eight trials out of eight, an answer cached through `resc` or `resf` was a hit through `res` on the same network, or the reverse. For Akamai this could not be tried from Europe, so task 5.1 does it.
- `etag` is the MD5 of the **stored** file. The documentation gives the field without a definition. Verified on the production account on 30 December 2026, with read-only calls: it was the MD5 of the delivered original for two root images, two uploads and two `submissions/` copies. The details hold it **only when they are requested with `media_metadata=true`**; without it the field is absent. That answer also holds the personal metadata of the image, so the tool takes from it only the fields it names, and never writes or prints the rest. An original for which the equality does not hold is blocked, not guessed.

## Goals / Non-Goals

**Goals:**

- Invariant 19 holds for every Cloudinary image that a row references, proved by a fresh audit.
- No committed reference ever points at a destroyed image.
- An operator can finish in one session, and an interruption at any point loses nothing.

**Non-Goals:**

- Deciding rights, legitimate uses or withdrawal (change 3), or removing references of rejected submissions (change 5).
- Images that no row references. The census implies several hundred at the root (1,189 images, less 410 referenced and the unreferenced uploads that the cleanup already handles). Some can hold metadata. #69 limits 2B to referenced images, so the owner decides on them separately.
- Clean root originals that are already referenced. They stay as they are.
- A recurring job, a new upload contract, a rename stage, a reservation of names, or an account-wide freeze.

## Decisions

### A local tool with direct SQL, not a new RPC

`supabase/tools/replace_historical_images.ts` runs on the operator's machine. Its database step is one parametrized transaction over a direct connection, as in `backfill_external_events.ts`, the existing precedent for privileged one-shot tooling. Its private manifest, workspace lock, download and audit come from `repair_submission_images.ts` and `audit_image_metadata.ts`, by exporting what is private there today.

2A is safe because the writers of image references are few and known. A direct transaction adds a writer for one session and leaves none behind.

*Rejected: a `service_role` RPC.* It needs a migration to add it and another to remove it, or stays as a permanent way to rewrite published media. *Rejected: the 2A repair tool as it is.* It works through Admin endpoints that accept only pending submissions, and it changes the row and its position.

Commands: `plan`, `replace`, `accept`, `retire`, `check`. All but `plan`, `accept` and `check` only report what they would do unless `--execute` is given with the named project. Output is counts and codes only.

### Inventory

`plan` changes nothing remote. It stops as a whole, without a manifest, when one of these fails:

1. **Rows.** One SQL statement reads every row of `media` and `submissions_assets`, with parents, status, promotion links, `deleted_at` and dimensions, and the totals counted in the same snapshot. There is no filter on status or deletion.
2. **Objects.** One complete listing of `image/upload`, three calls at the current size. A page that fails or a cursor that does not end is an incomplete enumeration.
3. **Identity.** Each URL is resolved with `originalUrl` of the audit tool, not with a new parser. It must name this cloud and a listed image, and its version must be the listed one. A hotlink is out of scope, counted and listed privately. Any other unresolved form, `is_ambiguous_managed_image_url`, or another version stops the plan.
4. **Classification.** Each original is downloaded once and audited as in 2A. The working set is every referenced upload under `content_submissions/`, clean or not, and every other original that is not `clean`. A `submissions/` copy that is not clean stops the plan: that is a 2A defect, not a historical image.
5. **Counts.** References, distinct URLs, originals and rows add up, and the hotlinks are the difference.
6. **Limits.** A format outside the verified list, more than the size or pixel limits, a signed URL, a row in `external_event_image_uploads` for a planned root name, or a Cloudinary URL inside other text (see the gate) that names it marks that original as blocked before anything changes. The importer could handle the same image, and the scheduled cleanup does not see a reference in other text: it is the row that protects such an upload, so the row must not change.

For each planned original the tool then asks for its details, one call each. The listing does not give the two facts that only this answer has: the derived URLs that were really delivered, and the `etag`. The MD5 of the saved file must equal the `etag`, so the saved file is the stored original and not something from a cache.

**An original used only by a rejected submission** is replaced like any other. It is public by URL, its row stays until change 5, and a second procedure for one image would cost more than one copy.

### Holders, so that no copy is shared between submissions

An original can serve several submissions, from different guests. 2A lets change 4 destroy the copies of a deleted account at once, because no copy belongs to two submissions. One new copy per original would break that: deleting guest A would destroy the photo of guest B.

So the unit of replacement is a **holder** of an original:

- **a submission**, with all of its asset rows for that original and the `media` rows of the place or event it was promoted to that use the same original. They share one copy, as after a promotion today;
- **the catalogue**, for the `media` rows of that original that no submission explains. They share one copy.

With 117 affected rows on 71 originals there are between 71 and 117 copies.

### The copy step

Every copy is made from the **saved file whose `etag` was verified**, never from a URL. Nothing remote is fetched on the word of a row, the CDN cannot supply stale bytes, root and upload originals need no separate rule, and the same step still works after the original is destroyed.

The extension of `_shared/cloudinary.ts` is small:

- the internal upload accepts a file as well as a URL;
- the checks of a stored copy (WebP, exact name and URL form, `created_at`) move into one function, used by `copyCloudinaryUpload` and by a new `copyVerifiedOriginal`;
- `copyVerifiedOriginal` signs `fl_force_strip.awebp.strip_profile,f_webp,q_80`, a fresh `submissions/<uuid>` name, `overwrite=false` and the verified formats.

`parseCloudinaryUploadSource` still accepts only upload names, and the requests of the deployed functions stay byte for byte the same, so no function is deployed.

*Rejected: accepting root names in `copyCloudinaryUpload`.* It would widen what a deployed function can fetch, for the sake of one tool.

**Before the replacement**, each copy must:

- be `clean` in the audit of its stored original;
- have the size of the original after its orientation is applied, and for an animation the same number of frames;
- show the same picture. ImageMagick renders both in sRGB. The mean difference per channel, over white and over black, must be at most 4 of 255; the pilots reached 3.75. The transparency is compared on its own and must be equal, because a small transparent area that is lost hardly moves a mean. A difference rejects nothing: it asks for a person.

**A person compares** the pair, before the replacement, for a camera or unrecognized colour profile, an animation, a HEIC file, a comparison that could not run, any difference in transparency, and a difference in colour above the limit. What to look at: skin, sky and saturated colours, clipped highlights, orientation, transparency, and that it is the same picture. `accept` records the pairs of the list that the person used. The rest needs no eye, because source and copy are tied by the `etag`.

**The one-hour window.** The replacement repeats the check of `add_submission_assets` as its last step: a `created_at` less than one hour old, and at most five minutes ahead. So a copy is still referenced within an hour or never. A holder is copied, checked and replaced before the next copy is made. Holders that need a person go last, in groups of at most five. A copy that gets too old is abandoned, and a new one with a new name is made and compared again.

**Orphans.** A copy whose answer was lost, that failed a check or that expired is never referenced. It is clean, and the scheduled cleanup destroys it after 24 hours. The tool destroys none, and the closure does not wait for them.

### Replacement of one holder

One transaction, with short lock and statement timeouts:

1. For a submission, lock its `content_submissions` row `for update`, the lock of promotion and of every asset RPC. For the catalogue there is no parent that promotion locks, so lock the `media` rows.
2. In a new statement, read and lock the current rows of the holder that name the expected image, by its name and not by the planned URL. The expected image is the original or, for a correction, the copy that the manifest records. The place or event comes from the promotion link read under the lock.
3. Compare them with the plan: same IDs, URLs and parents. Any difference, or a new reference in other text, ends the transaction without a write, as `references_changed`.
4. Check that the copy has a `submissions/` name that no row uses, and check its window.
5. Update `url`, `width` and `height` everywhere, and `mime_type` on assets. Where the old asset URL is an upload name and `source_receipt` is null, store there the old URL, dimensions, MIME and duration.

Nothing else is written, so IDs, order, parents, status, credits, licence and `deleted_at` stay.

| Concurrent event | Outcome |
|---|---|
| Promotion commits first | Step 2 finds the new `media` rows: `references_changed`. The holder is planned again with them |
| Promotion waits for the lock | It reads the assets after the commit and publishes the copy |
| An Admin deletes the photo | `references_changed`; planned again, or closed as removed if no row is left |
| `media` moved to another parent | `references_changed`; the row moves to its new holder |
| The status changes | No conflict: the status is neither compared nor written |
| The answer to the commit is lost | The rows are read again. All at the copy: done, and the extract is completed. All at the old URL: repeat |

A holder is never half replaced. An original can be, between two holders, and that is a valid state: the untouched holder still uses an original that exists.

**New rows are found by reading, not by listening.** A refresh of the plan keeps the plan ID, can add rows, holders and originals, and never drops an original. It also finds rows that hold a recorded copy, such as the media of a promotion made after the replacement, so that a correction reaches them. After 2A no writer can add a reference to an upload name. For a root name the only one is a promotion, which the lock covers.

**The promotion block clears itself** once no asset of the submission has an upload name. The refusals in `promote_content_submission` and `add_submission_assets` do not change.

**Restoration.** A deleted `media` row holds the new URL too. Clearing `deleted_at` publishes the copy, never the retired URL. A restore of the **database** from a backup taken before the session is different: it brings back URLs of destroyed images, and leaves the copies without a reference, so the next cleanup would destroy them too. `plan` cannot help, because the old names no longer exist. The runbook has a step for it:

1. **Stop the cleanup at its function**, before any restore: change its secret `CLEANUP_SUBMISSION_IMAGES_CRON_SECRET`, wait 400 seconds and verify that no run is open. To unschedule the job is not enough, because a restore brings the job back, and [a restore to a new project starts it there at once](https://supabase.com/docs/guides/platform/clone-project), with the address and the old secret of production. Stop the importer in the same way;
2. **Isolate.** Restore to a separate database, repair the rows there, and bring only repaired rows to production. The separate database never replaces production, because the installed apps have the address of production built in. If production itself has to be restored in place, take the read permission on `media` from the client roles as the first action, and do no Admin work until step 5;
3. **Find** every row that names an image that is gone: any upload name, which after the closure is always retired, and any other name of this account that a complete listing does not hold. The second rule finds root originals that the mapping lacks. Before the closure, an original is left out only if the complete listing still holds its planned `asset_id` under its name and no destroy was ever requested for it: only then does its old URL still work, and the session goes on from it. One that is gone, reused or perhaps about to go is repaired, even if its entry is open. Look up the copy of each row in the mapping of the provenance extract, by row ID and by old URL, since a restore can give the same row ID to another photo;
4. **Repair**, in one transaction under the locks of a replacement. If the copy exists, write what the replacement wrote: URL, dimensions and type from the lookup, and the receipt from the old row. **If it does not exist or is not in the mapping**, take the old URL out of the row, because a reused upload name could show there the photo of another person, and would count as a reference for the cleanup. The row gets `https://image-removed.invalid/`, a name that can never exist, names no Cloudinary image and passes every constraint. A `media` row is also hidden with `deleted_at`, so that Sync removes it. The asset row of a pending submission is deleted instead, like a photo that an Admin removes: **the submission stays promotable, without that photo**, as any submission without photos. The asset row of a final submission stays, with the safe URL;
5. **Verify** with the rule of step 3 that no `media` or `submissions_assets` URL is left, then open the database again. The private report keeps the row, the old URL and the reason of each photo not recovered;
6. **Resume the cleanup**, with the new secret in Vault, after the jobs of the separate database are removed, and only when no photo is missing from the mapping, or when the owner has decided on each one, because its copy could still exist without a reference.

Clearing `deleted_at` on such a row later shows a missing image, never the retired URL or another photo. The runbook forbids it: a photo comes back only as a new one. In a restore in place, rows with old URLs can be read between the start of the database and step 2. That gap is reported, not denied, and is why the separate database comes first. This is the only exception to the one-hour rule for a copy, and it is safe only because no cleanup can run during it. No photo is kept longer to make a restore complete.

### Retirement of one original

Retirement starts when the replacement phase has ended. An original whose holders are not all replaced stays out, and does not hold back the others. The gate, checked for each original right before its destroy (an upload that the scheduled cleanup already destroyed fails only point 4, and goes on to its URL checks):

1. every holder is replaced, every copy is clean, and every requested comparison is accepted;
2. in one fresh snapshot, no `media` or `submissions_assets` URL names the original, none is ambiguous, and no Cloudinary URL inside other text of `places`, `events`, `cities`, `content_submissions` or `external_event_records` names it. `source_receipt` is excluded: it is a replay key and serves nothing;
3. the saved original is read again and has its recorded digest, in both private folders;
4. Cloudinary returns the planned `asset_id` and version for the name. One `public_ids` call covers a batch;
5. the list of its retired URLs is recorded;
6. the cleanup window is open (see The session).

**A committed reference cannot be destroyed.** After the snapshot no row names the original, and none can again: new upload names are refused, and a promotion copies only URLs that its assets already hold.

**Retired URLs** of an original are the exact text of every stored URL, the versioned and unversioned URL each with and without the extension, and every derived URL of its details. The form without extension belongs there because the audit itself requests it. The stored and derived URLs are requested once before the destroy, to record that they were served: a 404 afterwards proves little for a URL that never worked. The others are requested only afterwards, so that the check does not put into the CDN a form that nobody used.

**The destroy** is `attemptCloudinaryDestroy`, by `public_id` with `invalidate=true`. The intention is written durably before the request. Then the name is looked up:

| Cloudinary now has | Meaning | Next |
|---|---|---|
| nothing under the name | gone, whatever the answer was | check the URLs |
| the planned `asset_id`, after a definite refusal | not destroyed | find the cause, then the whole gate again |
| the planned `asset_id`, after an unknown answer | it may still take effect | look again after 30 seconds, 2 and 5 minutes. Only then the whole gate again and one new destroy |
| another `asset_id` | the upload name was used again | **never destroy**. Check the URLs with the exception |

A second destroy of an upload name keeps the risk that 2A accepted: it can remove an upload made a moment earlier, which costs a new upload and never a reference. A root name is never used again, so it has no such risk. `not found` in the answer proves nothing by itself; the lookup does.

**The pilot.** The first batch is one root original and one upload. Every URL of both must close before another destroy is sent. It measures what 2A did not: versioned URLs of a name without a slash.

**The point of no return** is the first destroy sent for an original. Before it the original still exists, but an old URL is never written back: a wrong copy is fixed with another copy. After it the only source is the saved file, and the way forward is the same: `replace --correct <entry>` marks the copy of one holder as refused and makes a new one from the saved file, with the current copy as the expected image. The new pair always needs a person. A plain `replace` never does this.

**A superseded copy is retired like an original.** Rows, and so the CDN, have already served it. Before the correction commits, the manifest gets an entry for it, with its identity and every retired URL, its derived ones included. It then goes through the same gate, destroy, lookup and URL checks, with the saved original as the saved file, and only when it is more than one hour old, as 2A asks of whoever destroys a copy. Its name is never used again, so only a 404 closes its URLs. The same holds if the final audit finds metadata in a copy that passed before. A copy that no row ever held stays with the cleanup.

### Retired URLs and reused upload names

The rule for each URL is HTTP 404 on the exact URL. `checkRetiredUrls` and `--retired` do not change, so 2A keeps its strict check.

**One answer is not enough**, because another network can still hold the old image, also one that never serves the operator's country. A URL closes only when the exact URL and the same URL at the host name of **each** network, `resa`, `resc` and `resf`, all give the closing answer, and the `server-timing` header names the expected network. This holds for the 404 and for the exception below, where the two renditions are compared network by network. The set is checked before the session (task 5.1): the DNS of `res.cloudinary.com` for several countries must name only these three, and each host name must share its cache with `res`. If a check fails, or any answer names another network, no URL closes until the tool can ask that network too. A network that neither DNS nor an answer ever shows cannot be excluded, and that is a stated limit.

An upload name is the hash of a file, so a user can bring it back after the destroy, and the old versioned URL then answers 200 with the new image. Only for a `content_submissions/` name, a new function of the audit tool can answer `reused`, when all of this holds:

1. the Admin API returns, for the name, an `asset_id` other than the recorded one, and every other point of the gate held for the original. The new image is then a later upload, whether the tool or the scheduled cleanup destroyed the old one;
2. the stored original of the new image, requested with the **new** version, has the MD5 of its `etag` and is `clean`;
3. the retired URL returns exactly the bytes of the new image. For a URL of the stored original, without a transformation or a conversion, they are the bytes audited in point 2. For any other they are the bytes of the **equivalent rendition**: the same URL, with the same transformation and extension, and as version a number that the tool draws for this check with a cryptographic generator, between 1,000,000,000 and the current time;
4. a second lookup, after the last of these answers, still returns the `asset_id` and version of the first.

The URL stays **unresolved** if any point is missing, if the transformation depends on the request (`f_auto`, `q_auto`, `dpr_auto`, `w_auto`), or if an equivalent cannot be built. A 200, a new version, a timeout or a redirect is never enough. The random version keeps old answers out: a CDN could hold that URL only if somebody had guessed one number in several hundred million, for the same name and rendition. The real new version would not do, because it is public. A version does not select an image, though: Cloudinary answers with the one that has the name at that moment. Point 4 ties the answers to the audited image, because a late destroy and another upload in between give another `asset_id`. The URL then stays open and its proof starts again. Cloudinary serves the current image under any version: on 30 December 2026, two random versions of its public `sample` image returned the bytes of the known version, for the original, a conversion and a transformation, each as a cache miss.

An unresolved reuse usually ends by itself: nothing can reference the new upload, so the scheduled cleanup removes it after its own 48 hours, and the URL answers 404. That is an open entry, not a reason to wait or to shorten a grace period.

**Propagation.** URLs that do not close are requested again after about 15 seconds, 30 seconds, 1, 2 and 5 minutes, then once more in a last pass at the end of the session, while the tool goes on with other originals. After that each stays open on its own, with its last status. No second destroy is sent for a URL: once the image is gone there is nothing to destroy, so the next step is a request to Cloudinary's support.

### Records, interruption and recovery

Every durable write goes to two private folders on different volumes, outside every repository, with the atomic write, digest and lock of the repair tool. The manifest carries a counter that every write advances. A difference of one is a crash between the two writes, and the newer file is copied over the older. `replace` and `retire` refuse to run on any other difference, and while a folder is missing.

The manifest holds, before any mutation: a random plan ID, the identity of each original (`asset_id`, name, version, `etag`, digest), its rows with old values and parents, its holders, and its retired URLs. It then records each new copy, old-to-new mapping, comparison, intention to destroy and URL result.

A restart trusts the server first. The state of a holder is what its rows say, and the state of an original is what the lookup says.

| Interrupted | On restart |
|---|---|
| after a copy, before its replacement | used if it is still in its window and passes the checks again, else abandoned |
| during the replacement | the rows are read again |
| after the intention to destroy | the name is looked up, as after a lost answer. Never a blind repeat |
| one folder lost | restored from the other |
| an entry missing from the manifest | it authorizes nothing. No destroy without the entry, its saved original and its retired URLs |
| both folders lost | an incident, see below |

**Losing both folders is an incident that a new plan cannot close.** The rows then show only clean copies, while an original can still be public, and nothing tells it from other root images. So the ID and the counts of the first plan are recorded in #69 before the first mutation, and `check` accepts only the manifest with that ID. A new plan can still replace the references that are left, but not certify the others. The way out is to rebuild the lost entries from an independent source, such as a database backup from before the session: old URLs, row IDs and originals, compared with the recorded counts. Each rebuilt entry then has to pass the URL checks. Rights evidence and derived URLs that cannot be rebuilt are recorded as lost. What cannot be rebuilt keeps the change open, and no root image is destroyed only because nothing references it.

### Rights evidence and disposal

Stripping removes credits and conditions of use from the file. Database credits are never touched, but the evidence inside the file would be lost. Before the first mutation of an original, the tool saves the file and writes a **provenance extract**: affected row IDs, old name, holder, author, credit, copyright and usage fields, Cloudinary context and tags, and whether an `FBMD` string was present. It contains no picture, position, device or capture time. After each replacement it also gets the new URL of each row, which is what a restore of the database needs. An extract without fields is not a permission.

- **The originals, copies and manifest** are deleted from both folders when the closure is accepted, on the same day. If entries stay open, only their files are kept.
- **The extract** is for change 3. The owner keeps it privately and deletes it when change 3 has decided on those rows and no database backup from before the closure is left, and by 31 March 2027 at the latest, unless a recorded review sets a new date. Until then a deletion request covers it too (invariants 14 and 15).

### The session

**Window.** The session starts after the cleanup of the day has ended, and sends no replacement or destroy in the 30 minutes before its next start. That leaves about 22 hours. The tool reads from the database that the job is active, that its last scheduled run is complete and ended, that no other run started in the last 10 minutes, and when the job starts next. The cron is neither suspended nor changed, and nobody sends a manual cleanup.

If a session runs into the cleanup anyway, nothing is lost. The cleanup can only destroy an upload whose holders are all replaced, and each of those was saved, copied and checked first. Its lookup then finds it gone, and its URLs are checked as usual. This also holds while the pilot is open or after an interruption, and no protection from the cleanup is needed: the pilot measures root names, which the cleanup never touches, and 2A already measured upload names. So the authorization to replace the last reference of an upload is also the consent to its destruction, and the runbook says so.

**Budget**, for the census of 30 December:

| Admin API | Calls |
|---|---|
| Allowance and plan usage | 2 |
| Listing, at the plan and at the closure | 6 |
| Details of 71 originals, one page of derived images each | 71 |
| Lookups before and after about 4 destroy batches | 8 |
| Rechecks, reused names, one refresh of the plan | about 30 |
| **Total** | **about 120** |

The Upload API takes at most 117 copies and 71 destroys, plus retries. The CDN serves about 1,600 requests, and each check of a retired URL takes four, one of them for each network: originals, copies, URLs before and after, and the final audit of about 460 images. Those two do not use the Admin allowance, but they use the plan's bandwidth and transformations, which `plan` reads from the usage call.

**Pause rule.** The allowance is shared with uploads of the app, failed copies and any other caller, and #91 does not limit them yet. Before each phase the tool reads the calls left and goes on only with what that phase needs plus 200 for the others. Otherwise, or after a 420, it stops at the last checkpoint and prints the renewal time, at most an hour away. Every retry counts as a call. Running the command again resumes. No copy is made just before a pause, because its window would run out.

Downloads run at most four at a time; copies, database transactions and destroys one at a time. 2A measured under two seconds for a copy, so even one by one the machine work is well inside the window. The time of a session depends mostly on the human comparisons and on the CDN.

### Closure

`check` reads everything again and accepts only when:

- every planned row holds its copy, or is recorded as removed by someone else;
- the manifest has the plan ID recorded in #69;
- every planned original and every superseded copy is gone from Cloudinary, and every retired URL is 404 or, for an upload name, `reused`;
- a **new** inventory finds no reference to an upload name and no ambiguous URL;
- a new audit of every referenced URL is verified, with `total` equal to the count of the database and the hotlinks reviewed;
- both folders hold every saved original, the extract covers every planned original and has the current URL of every replaced row, and no copy is marked as refused.

An exception is listed with its reason, and keeps the change open. A merged plan or tool proves nothing about production: invariant 19 is satisfied only when `check` accepts, and #69 is updated then.

**What would prevent closing on the same day:** the plan stops on an identity, a count or a blocked original; a copy fails the audit or a person refuses it; the pilot shows that a URL form of root names is not invalidated; a URL is still served after the last pass; a reused name cannot be proved; or the allowance or the window runs out.

## Risks / Trade-offs

- **[An app that has not synchronized shows a missing photo]** Sync runs at most every three days unless it is forced, and the old URL stops working on the day of the session. → Accepted: waiting would keep the metadata public. Replacements are committed for all rows before the first destroy, and the runbook reports the number of affected `media`.
- **[Device caches keep old files]** → Outside the control of Molise Is, as for any delivered image.
- **[A late destroy removes a new upload with the same name]** → Accepted in 2A. It costs a new upload, never a reference.
- **[Copies are lossy and in sRGB]** → Accepted by the owner. Checked on every pair, and by a person where it matters.
- **[The tool writes with a privileged connection]** → One reviewed transaction, a named project, a dry run by default, and tests on a real database.
- **[The CDN is seen from one place]** → Every form is checked on every known network, and the pilot comes first. An unexplained answer stays open.
- **[Private files hold personal data during the session]** → Two private folders, deleted at the closure.

## Migration Plan

1. Merge the implementation, with its tests. Nothing is deployed and nothing in production changes.
2. The operator runs the session of the runbook: `plan`, `replace`, retirement pilot, `retire`, `check`, disposal. Each `--execute` needs its own authorization.
3. Record counts and outcomes only, update #69, and archive the change.

There is no rollback to old URLs. Before the first destroy the session can stop at any point, and every reference works. After it the only direction is forward.
