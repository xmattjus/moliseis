# Design

## Context

- **Public form.** The application-scoped `ContentSubmissionViewModel` (about 1,600 lines) serializes checkpoints, staged-asset mutations, Android lost-data recovery and submit attempts against one ObjectBox draft slot and a private staging directory under `getApplicationSupportDirectory`.
- **Admin editor.** `AdminDraftSession` (about 1,350 lines) persists account- and session-bound drafts, unresolved Save intents and upload/association receipts, and the Dashboard offers recovery of an interrupted picker request.
- **Picker.** `image_picker` 1.2 runs the Android picker in a separate activity. `retrieveLostData` returns the picked files after the activity is recreated, with paths and picker metadata only: nothing says which screen, account or editor launched the picker. Today only the public form calls it and imports the result whichever screen launched the picker; Admin never calls it.
- **Restoration.** The router and application already declare restoration scopes, and one screen uses `RestorationMixin`. The Admin Workspace runs its own `Navigator` without a restoration scope, rebuilt for every verified authority, and opens the editor with `Navigator.push`; after process death GoRouter restores `/admin` but not the editor.
- **Server.** The hardened `submit-content` deduplicates by `(user_id, client_submission_id)`; Admin association replay deduplicates by exact receipt. Neither changes.

## Goals / Non-Goals

**Goals.**
- No local persistence of editor work, in either editor.
- Restore the interrupted Public form with its fields and available images selected before opening the Android picker.
- Keep ordinary picker results scoped to the live form that launched the picker.
- Fewer states for the privacy changes to handle.

**Non-Goals.**
- Recovering work after the user closes the app.
- Restoration on iOS, where the picker does not recreate the app.
- Restoring the Admin editor after activity recreation or process death. Few operators use it, and doing so would mean making the Workspace Navigator restorable and deferring restoration until authority is verified again.
- Changing server idempotency or the Admin moderation workflow.

## Decisions

### In-memory editors

Each editor holds its fields, its selected images as picker file references and, for Admin, its receipts in the ViewModel. Dirty state compares fields and the image list with the values at opening or at the last successful Save. Exit uses the shared unsaved-changes dialog with two choices.

The Public form route owns one ViewModel for itself and its Progress child. A confirmed discard or clean departure releases that owner. Reopening ordinarily allocates a fresh owner and submission identity. Cancelling exit keeps the live owner. The root router’s `onExit` resolves that route’s exact owner even though its context sits above the page. The route creates its owner from a fresh initial state or from one eligible Android snapshot; Progress borrows that same owner and cannot start its own restoration.

*Alternative considered:* keeping a single in-progress draft only for the public form. It keeps most of the machinery for one case and still leaves drafts that outlive accounts.

The existing application layer owns Auth, picker, navigation and Save. The open Admin editor owns only its current editing state and operation authority. Server replay and conditional Update stay governed by `admin-submission-save-idempotency`.

### Android restoration of the public form only

Keep one bounded snapshot in the application's Flutter restoration bucket above the root Navigator. Before launching the picker, record the form identity, fields, accepted picker file references in order, and any bound account. Include `pickerPending` and the current account or explicit signed-out owner. Wait for the end of the frame before launching. The live form clears the snapshot when its picker completes or the form leaves. If the live request survives, its result follows normal owner-checked intake.

On startup, hold an eligible snapshot through the existing root Sync gate, including a blocking failure and `Riprova`. The current Public CTA uses `pushNamed` from Home. Cold restoration with a due Sync can enter `/sync?from=/home` and discard the pushed route. Keep ordinary navigation and the Sync redirect contract. When the same startup restoration passes through that gate with a validated Home return, the root navigation owner pushes Public once from settled Home, after Auth qualifies the snapshot owner. Reserve that return before pushing. If the matching Public form is already restored, give it the snapshot directly. Never push a duplicate.

Home alone gives no restoration authority. The return is limited to the snapshot for that startup restoration and its qualified Sync path. An invalid or missing `from` falling back to Home, other destinations, ordinary navigation superseding restoration, a different account, or departure before adoption expire the snapshot and any pending return. Recheck ownership and navigation before pushing and before adoption. Clear the snapshot when adopted or expired. A fresh form opens with its own identity and no restored fields.

On adoption, preserve the identity, fields, and available previously selected file references. Leave unavailable files out of the selection. Use the existing warning snack bar once on restoration. If all earlier photos are available, use copy such as «Se avevi scelto nuove foto, selezionale di nuovo». If an earlier photo is unavailable, use one message such as «Alcune foto già selezionate non sono più disponibili. Selezionale di nuovo insieme a eventuali nuove foto». If the Public route is restored with an interruption marker but its form payload is unreadable, open it empty and show the warning. An ordinary form open with no restoration context shows no recovery warning. Retire the Public `retrieveLostData` path. Cached results from an interrupted picker do not enter either editor, regardless of when they become available. An ordinary new pick uses the existing plugin callback.

The Android saved-state limit covers more than the form. Give the complete encoded Public snapshot a 64 KiB budget, including ownership, marker, fields and paths. If it exceeds the budget, clear any stale snapshot and picker marker, keep the current editor in memory and warn before opening the picker that an Android interruption can lose all unsaved form work, including current fields and already selected images. The picker may still be used.

The API 37 process-death probe restored the Flutter bucket and returned once after Sync retry. Its diagnostic read was initially empty, and the result appeared after `resumed`. The probe detected it through a private plugin cache key. The released flow uses the snapshot and a request to choose the new photos again.

### Admin is not restored

Admin never calls `retrieveLostData` and its routes are not restorable. If Android recreates the activity or ends the process while an Admin picker is open, the app comes back to `/admin`, verifies authority again and shows the Dashboard. Unsaved fields and the picked images are lost; the operator reopens the submission and repeats the work. The persisted picker request, its nonce and the Dashboard recovery card are removed.

*Alternative considered:* restoring the Admin editor through the Workspace Navigator. It needs a restorable private Navigator, a deferred restoration after asynchronous authority checks and an owner for the returned images, which is most of the machinery being removed.

### Picked images

Picked files stay where `image_picker` placed them, in the app cache, and are referenced by path while the editor is open. Uploads read them directly. A cache file removed by the system before preview or upload yields the existing unavailable-image or upload feedback, and the user can pick it again.

Public and Admin use `submission-image-upload` for eligibility, order, Cloudinary preparation and direct upload. They reuse the existing clients and keep separate final requests and recovery policies. Admin supplies the current remote association count to shared intake. An associated image is counted once. A new editor starts with zero remote associations from its own target identity. An existing editor needs the complete association count from its current qualified observation for the same account, activation and target. Missing or superseded capacity blocks further selection without truncating accepted work. The server still enforces the final capacity after concurrent changes. A Public remove callback qualifies its mounted consumer, editor, form identity, index and digest before admission. Deferred removal resolves the captured digest only in the captured form.

### Submission identity and retries

The public form creates a client submission identity when it opens and keeps it, including through restoration, until a successful submit resets the form. Before any upload preparation or final submit, including an image-free submit, it binds that identity in memory to the account resolved for the admitted attempt through the existing guest lifecycle. An explicit, otherwise-valid submission from the same form retains its key. Only the hardened server guarantees deduplication. An unknown final outcome still offers return to the same form from Progress without immediate retry or automatic replay. Returning keeps the same fields, images and key. If the account changed, upload and submit are refused. An ordinary reopen starts a new identity, so submitting again may create a duplicate. Process-restored idle Progress explains that the earlier send may have arrived and that sending again can duplicate it; it offers return without resending.

At accepted submit admission the form captures fields and reserves its position in the existing selection order synchronously. Finish image mutations already registered for the same form before freezing its ordered image list. Exclude later mutations. Only successfully accepted files enter the snapshot. The admitted attempt uses those captured fields and images without a checkpoint.

Admin keeps in memory, for the life of the editor, the Create UUID, the captured Save intent, the field version token of an Update and the upload and association receipts. A retry in the same editor replays the Create with the same UUID, skips confirmed uploads and associations, and resolves an ambiguous Update by read-back before any new write. A definitive rejection that identifies the receipt as unusable invalidates that receipt, so the next Save prepares the selected file again. A read-back confirms only the observed fields and token. Equality at the captured version leaves the old Update unresolved. Hydration preserves all unsaved fields, even when edited before a failed read and its retry. A fresh incompatible pending observation preserves local fields and displays the existing grouped comparison in memory. The operator can adopt the observed editable fields in memory or choose `Mantieni i miei campi` to accept only the qualifying observed version as the comparison baseline. Copy explains that a later Save can replace the shown remote fields. The choice performs no write; a separate Save captures the exact reviewed version and remains conditional. New edits, read admission or authority loss invalidate an unconsumed choice. An unresolved Update keeps its own recovery rules. A final observation blocks mutation while preserving its unresolved intent. Closing the editor drops everything; uploaded but unassociated images are left to orphan image cleanup.

### Legacy cleanup

Remove the four draft/staging entity declarations and regenerate the ObjectBox model with the repository's `build_runner` workflow. Verify the intended retired UIDs and stable IDs for surviving entities in the generated diff. ObjectBox applies entity removals when it opens the existing store with the generated model. See [ObjectBox Data Model Updates](https://docs.objectbox.io/advanced/data-model-updates) and [Meta Model, IDs, and UIDs](https://docs.objectbox.io/advanced/meta-model-ids-and-uids).

At startup remove only `content_submission/staged` and `admin_submission/staged` under the application support directory. Check each segment without following links and keep deletion inside the two owned roots. Missing roots count as clean. A failure is locally diagnosable without private paths, leaves normal startup usable and is retried on a later startup. Use an upgrade fixture containing the previous ObjectBox model and both staging trees; verify that drafts and files go away, other data survive and no content is uploaded or submitted.

## Risks / Trade-offs

- **Lost work when the app is closed.** → Exit decision inside the app.
- **Lost Admin work when Android kills the app during picking.** → Accepted for a few operators; the operator repeats the edit. Saving before adding images avoids it.
- **Marker not saved before the picker covers the app.** → The form waits for the end of the frame before launching; device verification covers it. Without the marker the form starts with fresh state.
- **Duplicate after a lost response.** → The same key protects an otherwise-valid attempt only on the hardened server. Progress keeps the existing fail-closed policy. Restarting outside picker restoration starts a new key.
- **Restoration size limit.** → Check the encoded snapshot against the form's budget and warn before launching an unrecoverable selection.
- **Interrupted legacy file cleanup.** → Remaining work is retried on a subsequent startup; the editors never load legacy files.
- **Cache files evicted before upload.** → Existing per-image upload error and a new pick.
- **Large removal.** → Done in its own release, before the privacy changes, with device verification of the public picker path and of Admin images never reaching the public form.

## Migration Plan

1. Implement and verify the Public Android and upgrade paths. Release the in-memory editors and legacy cleanup. Operator communication is handled outside this change.
2. Close #67 with the OpenSpec v2 reconciliation, canonical sync and archive after implementation acceptance. Use `/opsx:sync` for the canonical reconciliation. Its retirement guard protects prose outside Purpose and Requirements, so reconcile the obsolete `Delivery Boundary` in the same closure before applying the retirement. Confirm that editor ownership, attribution and server replay remain specified before removing that prose and running `openspec archive remove-local-drafts`. Keep the published canonical spec intact during planning.
3. `lazy-guest-identity` was synced by #62. Once its remaining website prerequisite has been verified, its archival is metadata-only using `openspec archive lazy-guest-identity --skip-specs`. Do not reapply its historical deltas before or after #67.
4. Only after #67 is closed, rebase and update #59, #64, #65 and #66 against the reconciled canonical specs, then implement them. #64 keeps the open-editor retired-receipt retry; #59 keeps Auth deletion and recovery.

During canonical reconciliation in step 2, replace these existing Purpose paragraphs with the text below. OpenSpec v2 applies delta requirements but retains existing canonical Purpose text, so apply these three replacements directly as part of the accepted implementation's closure.

| Capability | Replacement Purpose |
| --- | --- |
| `admin-submission-editor` | Define the account-owned Admin editor, remote Save and conflict recovery within its open in-memory session, and navigation around admitted work. |
| `content-submission-navigation-lifecycle` | Define single-flight exit, external navigation and submission progress for the route-owned Public form. |
| `content-submission-submit-orchestration` | Define how a Public submit uses an immutable snapshot captured from the open form, uploads its images in order, and validates the server acknowledgement. |

Rollback is a corrective release; drafts dropped at upgrade cannot be recovered.
