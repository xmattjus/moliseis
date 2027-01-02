# Design

## Context

See proposal.md for the motivation. The facts that shape the approach:

- `AdminSubmissionEditorViewModel` mixes six responsibilities: the opening and its authority, the admission of operations, field editing, Save with its recovery, photos, and moderation. 5 of its 12 operations belong to the removed functions. They account for about 450 of its 3,081 lines, so the removal alone does not solve the size.
- One fact, "may the editor write to the remote submission, and if not why", is held in many places: `AdminEditorRecoveryState` (8 values), `remoteUnavailable`, `requiresFieldDecision`, `recoveryObservation`, `retryableUpdateAttempt`, `correctableCreateAttempt`, five of the ten values of `AdminSavePhase`, and `hydrationError` and `fieldWriteIntent` in the session. They are written separately and can disagree. After a photo is refused with `NOT_FOUND`, `remoteUnavailable` is true while `recoveryState` stays `none`: Save is blocked, but the editor body shows no message.
- The remote status, version token and photos are copied from the session baseline into the ViewModel. The photos are there twice (`assets` and `completeAssetObservation`), and their count once more in the session.
- `simplify-admin-editor-ownership` (archived 2026-12-23) listed the split as a non-goal and kept the editor application-owned. This change replaces the non-goal. It keeps that ownership and its reasons.
- Production on 2026-12-30, read-only: 331 source records and 313 imported submissions, at most one per record. No ignored record, no link target, no pending submission with a linked record. No snapshot differs from its record, and no watermark from the current state. 17 records link to an event that no submission links to, so `event_id` cannot be derived.
- Every imported submission has the source URL in its notes. 18 records have no source URL. They are the ones without a submission.

## Goals / Non-Goals

**Goals:**

- Each fact has one owner, and what the operator sees is derived from it.
- Each file of the editor can be read and changed on its own.
- The number of production lines falls. Moving code is not a result by itself.

**Non-Goals:**

- A different lifetime for the editor, a new state management library, or a shared framework for other features. The parts serve this editor only.
- Changing the Save protocol: the version token, the idempotent Create, the read-back after an unknown outcome, and the choice between local and remote fields stay.
- Splitting `admin_submission_editor_screen.dart` beyond what the removal and the new calls need.
- Editing the archived changes and the migrations already applied.

## Decisions

### 1. Two pull requests: first remove, then split

The first removes the functions from the app, the server and the database. The second changes only the app: it consolidates the state and splits the ViewModel. AGENTS.md normally asks for one pull request per change. Here deleted lines and moved lines in one diff could not be reviewed, and the second pull request must not need new server behavior.

The split comes second, so that no removed code has to be moved first.

The order is:

1. This plan is reviewed and merged in its own pull request, without code.
2. The first pull request is reviewed and merged. No workflow of the repository deploys to the server. Before the merge, the owner checks that the Supabase GitHub integration does not deploy `main` either, so the merge changes nothing in production.
3. The owner follows the Migration Plan.
4. When production has been checked, the second pull request starts from the updated `main`. A problem in production can then only come from the removal.

### 2. The importer proposes once, and the database enforces it

`ingest_external_event` receives the identity, the source URL, the event values, the notes and the technical user. It inserts the record with `on conflict do nothing`:

- new record: it checks the technical user and inserts the submission, in the same transaction;
- existing record: it returns the ID of the pending submission, if there is one, and writes nothing.

It returns `submission_id` and `created`. The importer still needs the pending ID for a known event, because a later observation can bring the first image. The image claim does not change.

A full unique index on `content_submissions.external_event_record_id` replaces the one limited to pending rows. The existing checks on dates stay the authority. The function keeps the refusal of a missing start, which a general check cannot express.

*Alternative:* update a pending submission that nobody has edited. Refused: it needs the snapshot to know whether someone edited it, and the source never changed an imported event in three months.

### 3. Remove the snapshots, not only the functions

The migration drops, from `external_event_records`: `normalized`, `normalization_version`, `moderation_hash`, the three `proposed_*` columns, `metadata`, `metadata_version` and `ignored_at`. From `content_submissions`: `external_normalized`, `external_normalization_version`, `external_moderation_hash` and `target_event_id`. What stays is the identity, `source_url`, `event_id`, the timestamps, the origin of the submission and the image claim.

Nothing reads these columns after the removal. Categories, organizers and warnings are already in the submission notes. Without hashes, `external_event_normalization.ts` has no use: `import_logic.ts` keeps the limits and trimming of name and city, normalizes them to NFC itself, and uses `validateSubmissionDates` as today.

What is lost: the original values of a submission that the operator edited afterwards. The operator exports the columns before the migration. Production has no managed backup and no point-in-time recovery, as the archive of `replace-historical-images` records, so do not count on another copy.

*Alternative:* keep the columns without writing them. Refused: columns that nobody writes are the next thing that nobody understands.

### 4. Imported submissions are rejected like the others

`reject_external_event_submission` and the guard on `app.external_resolution` existed to advance the watermark. Both go away, and `changeStatus` uses its pending-only update for every submission. A trigger still keeps `external_event_record_id` immutable.

`promote_content_submission` keeps its three business parameters. For an imported submission it links the record with `event_id is null` as a condition, and raises an error if no row matches. The new function is written from the latest definition, in `20261227100000_add_submission_image_copies.sql`.

### 5. One migration and a short window

One migration replaces the functions and drops the old functions and columns. Between the migration and the deploy of the two Edge Functions, the Admin and the importer fail. Only the operator uses the Admin, the importer runs at 22:00 and 23:00 UTC, and a missed run is recovered by the next one. The public submission does not use these objects.

*Alternative:* a compatible migration, then a second one that drops. It avoids a window of minutes that no user can see, and costs a third pull request and temporary overloads.

The migration stops, changing nothing, if a record is ignored, a submission has a link target, a record has two submissions, or a pending submission has a linked record.

It also stops if a database with source records has no receipt of a current export. The receipt is the SHA-256 of the saved file, which the operator leaves as a comment on a column that goes away. With both tables locked, the migration makes the same export again and compares. One check therefore refuses a wrong database, a damaged file, and any write after the export, also of a call that was already running.

*Alternative:* compare counts or export twice before the migration. Refused: the old importer can change a value without changing a count, and a gap always remains between the last reading and the lock.

### 6. The editor: one ViewModel, five parts

`AdminSubmissionEditorViewModel` stays the only `ChangeNotifier` and the only entry in `dependencies.dart`. It exposes the parts, and the widgets call them directly, for example `editor.photos.requestAdd(...)`. There are no forwarding methods.

| File in `view_models/` | Class | Owns |
| --- | --- | --- |
| `admin_submission_editor_view_model.dart` | `AdminSubmissionEditorViewModel` | Opening, authority, leaving, reading the detail, choosing between local and remote fields |
| `admin_editor_operations.dart` | `AdminEditorOperations` | The seven operations: admission, reservation, last result, release, stop after an assertion |
| `admin_editor_fields.dart` | `AdminEditorFields` | Field changes, event time rules, coordinates, validation, conversion to the request |
| `admin_editor_save.dart` | `AdminEditorSave` | Save, its continuation, the read-back and the progress |
| `admin_editor_photos.dart` | `AdminEditorPhotos` | Picking, adding and removing photos, capacity |
| `admin_editor_moderation.dart` | `AdminEditorModeration` | Publish and Reject |

The parts are plain classes. They share the session, the operations and one notification callback. A part does not call another part, with one exception: Save asks the fields for the captured request. Only the operations class knows about reservations. Only the ViewModel knows how authority begins and ends, and it gives the parts one check, "is this work still current".

Three details were decided during the work:

- Save and a photo added directly share `AdminEditorUpload`, which holds the last upload so that revocation can cancel it. Publish needs the event time check of the fields and gets it from the ViewModel, like the "still current" check.
- The operations class publishes what an operation changed before its reservation ends, and keeps whether the editor may close during a load. Both were repeated in every operation before.
- The step that a Save reached decides how it ends: an error while the fields are written is failed, a later one is partial. Therefore an unexpected error while a photo is sent is now partial, since the fields are saved.

*Alternative:* several ViewModels, each with its own listeners. It is the usual answer, and it would be right if the parts were independent. Here Save, photos and moderation exclude each other, lose authority together, and the decision area needs all of them in the same frame. Separate notifiers would need a fourth object to keep them consistent. The parts give the same division of the code with one notification.

*Alternative:* Dart `part` files or mixins. Refused: they divide the file and leave one class with all the private state.

### 7. One owner for each fact

The session (`AdminEditorSession`) already owns the account, the fields, the baseline and the write in progress. It becomes the only owner of what is known about the remote submission:

| Fact | Today | After |
| --- | --- | --- |
| Why remote changes are blocked | The places listed in Context | One sealed value, `AdminEditorBlock`, or nothing |
| Status, version token and dates | Session baseline and ViewModel | The last detail read, in the session |
| Remote photos | Two lists and one count | One list in the session, absent when it is not verified |
| Progress of Save | `AdminSavePhase`, 10 values | Not started, running at a step, or ended as completed, partial or failed |
| Whether the submission is imported | `AdminExternalEvent`, 8 fields | One boolean of `AdminSubmission` |

`AdminEditorBlock` has these cases: reading or read failed; comparison required, with the comparison when it is current; remote submission final; missing; access denied; detail not usable; outcome of a write unknown, with whether a retry is allowed. Each case carries its own data, so a retry permission without an unknown write cannot exist.

Two facts stay separate on purpose. A comparison that was required must survive a failed read, so the session keeps "a choice is still due" until the operator chooses. The write in progress stays as it is, because the read-back needs its exact fields and token.

The message of the Save progress comes from the block first and from the progress second. "Conflict" and "unknown outcome" are therefore no longer stored twice.

`confirmedFields` covered a remote confirmation that the session refuses to record. The test of task 5.3 reaches it only with a Create reply that has a sixth photo, which the database refuses to store, or no valid ID. The field is removed: such a reply is an unknown outcome, and the retry sends the same client UUID, so it cannot create a second submission.

What the implementation decided:

- The comparison is part of the block and has no other copy. An edit or a new read ends it. The block stays and asks for a reload instead of a comparison that is not there.
- The editor message comes from the block alone. Only the failed read after a Save needs the progress, so that case carries "the fields are saved" itself.
- Publish, Reject, Add and Delete photo are not offered while their request would be refused.
- A new submission has nothing to read, so it never offers a reload that does nothing.
- The reply to an Update does not prove which photos the submission has. If a photo then fails, the count stays unverified. The editor says so, and the next Save reads it.
- A Save can now be retried in that state. Before, it required a verified photo count that only a completed Save could give, so the retry was refused forever.
- One message changes outside the table: an imported submission whose unknown Update had no start date, read back at the same version, now says that the detail is not usable. The editor cannot send such an Update.
- The decision area repeats the message of the block, unless a captured Save can be resumed. Before, it asked for a reload also during a comparison, where a reload only brings the same choice back.
- The explanation and the block end in one update. The buttons follow in the next one, when the operation that ended the block gives up its reservation.
- Accepting the remote fields also forgets the time error of the fields that they replace.
- If the last read of a Save returns an unreadable detail, the editor says so instead of reporting a failed read.
- After a denied Create, Add photo is refused, like Save. An unexpected error while an unknown Save is read back no longer withdraws a retry that an earlier read allowed: the Update still goes through only on the same version.
- A resumed Save sends the captured fields only while their write is pending. Otherwise it sends only photos. Before, also in the code of group 3, it compared the captured fields with the newly accepted version and could write back what the operator had just discarded. Local fields that the operator keeps need a normal Save, and Save Progress says when a finished Save leaves changes to save.
- An unexpected error in the last read of a Save blocks like a failed read, and is still reported as it is. Before, the editor allowed moderation on a version that nobody had confirmed. If the fields are already saved, Save Progress now also says that the Save is partial.
- The final review found that a photo change without an answer left no trace once its photo was removed from the editor: Publish and Reject were then available on photos that nobody had read. Such a change is now a case of `AdminEditorBlock`. For a selected photo, the session remembers the doubt until the association is confirmed, and blocks only when the photo is removed, because a retry needs no reload.
- A reload is not enough for a photo that the server is still copying: it can be stored after the read, and it does not change `modified_at`. So Publish names the photos that the editor shows, and the database compares them under the lock that photo changes take. This is a small function in front of `promote_content_submission`, which does not change. *Alternatives:* a check in the Edge Function leaves a gap between the check and the publication; a version on photo changes would also make every open Save conflict.
- Save Progress shows an unexpected error only until a later read ends. It compares the order of the two operations, so it needs no state of its own.

What the table of task 5.1 proves: it describes the wanted behavior, not the old one. When it was added it had 56 rows. On the code of group 3, 14 pass and 42 fail:

- 22 fail only because the photo or moderation buttons looked available while the request was already refused. The refusal did not change.
- 19 fail because the message or the offered step did not agree with the block: a comparison that did not exist, a missing reload or return, an old explanation that stayed, or a reload that a new submission cannot use. In one of them, the denied Create, Add photo is now also refused.
- 1 fails because a correct retry was refused forever, as described above. That is a corrected defect, not a case of `A blocked editor explains the block`.

So the condition of task 5.1 holds for 40 of the 42 failures. The other two, the denied Create and the retry, are the intended changes listed above. Only the 14 rows show that the old behavior is preserved. For the rest, the evidence is the suites that existed before the split.

### 8. The tests move with their part

The split does not change the behavior, so the assertions do not change, except for the differences listed in decision 7. Suites that cover several parts together, such as recovery and live Save, keep their files. The admission matrix keeps only the rows of the seven operations. Tests that cover only a removed function are deleted. Tests that use a removed function as an example of a pending read or mutation use the detail read, Reject or a photo instead.

### 9. Remove the cut-over tools

`supabase/tools/external_event_*`, `audit_external_events.ts`, `backfill_external_events.ts`, `migrate_external_events*`, `normalization_version_migration*` and `export_external_event_history.sql` use the dropped columns and served a cut-over that ended in October 2026. They go away with their tests, their part of `supabase/tools/README.md`, and the runbook that CI may read. Two parts of the runbook are still useful, the activation and the stop of the daily import. They move to the README.

## Risks / Trade-offs

- [EventiMolise corrects an event that was already imported, and nobody notices] → Accepted by the owner. It never happened in three months. The notes keep the source address.
- [An event rejected by mistake is never proposed again] → The operator can create it by hand from the source address in the rejected submission.
- [The dropped columns cannot be recovered from the database] → Export them first. The migration refuses to run without the receipt of that export.
- [A race or a recovery path breaks during the split] → The split starts from green tests, moves one part per commit, and leaves the assertions unchanged. The admission matrix, reopening, authority and recovery suites run after each part. The native test runs at the end.
- [The parts become a second layer of indirection] → No interfaces, no forwarding and no base class. If a part does not make the code simpler, it stays in the ViewModel and this file says why.
- [The tool of `replace-historical-images` (archived 2026-12-31) still reads the source records] → It reads whole rows, so it keeps working. Its session is closed. If it runs again, do not apply the migration between its plan and its final check.
- [A database restored from before the migration has the old schema, and the new functions fail on it] → The image recovery of `historical_image_replacement_runbook.md` comes first. Before the Admin and the importer resume, apply this migration to the restored database.
- [PR #97 mentions the link target] → It is on hold and will be rewritten after this change.

## Migration Plan

1. After the merge of the first pull request, the operator installs an app build that contains it. It works with the old server, because it reads less and sends no removed option.
2. Choose a moment outside 22:00–23:59 UTC, stop using the Admin and wait for any import already sent. Export the columns of decision 3, with the row IDs and the counts, in one query to a private file. Exclude all other columns of the submissions.
3. Leave the receipt of the file in the database, apply the migration to the same target and count again: the numbers must not change. Then deploy `admin-content-submissions` and `import-external-events`.
4. Check: the Admin list opens, one imported submission can be opened and saved, and a manual import with a small limit creates nothing for known events. After the night, check the scheduled run: new events are expected, and the increase must equal the creations in its report.
5. The second pull request has one server step, in this order: apply `20270102100000_promote_reviewed_photos.sql`, deploy `admin-content-submissions`, then release the app build. The Admin works after each step: the migration only adds a function, and an older app sends no photo list and publishes as before. In the wrong order Publish fails without changing anything: the earlier function refuses the new app with `VALIDATION_ERROR`, and the new function needs the migration. To go back, install the earlier app, then deploy the earlier function. The added function can stay.

Rollback: before step 3, install the earlier app. After step 3, fix forward. The old server code needs columns that no longer exist, so a return means a new migration that adds them and fills them from the export.

The owner keeps the export privately and deletes it when this change is archived. After that, the values are gone.
