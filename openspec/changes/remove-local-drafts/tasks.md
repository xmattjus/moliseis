# Tasks

Tests listed under a task are written before its code.

## 1. Public form

- [ ] 1.1 Make `ContentSubmissionViewModel` hold fields, image references, the client submission identity and its bound account in memory only, with dirty state against the values at opening. Remove checkpoints, the draft repository and staging from it. Bind the identity to the account resolved for the admitted attempt before any upload preparation or final submit, including image-free submits; refuse the affected request when the current account differs. Tests: dirty after a field change or an image selection; clean after opening; a successful submit resets the form with a new identity; a retry after a lost response keeps the identity; a retry after a token refresh of the same account is allowed; an image-free first submit binds before dispatch; a retry after switching account is refused before any upload or submit; live and restored images share the five-image cap and content deduplication.
- [ ] 1.2 Replace the three-choice exit with «Esci senza salvare» and «Annulla» through the shared dialog, for AppBar back, system back, gestures and programmatic removal. Remove the checkpoint before external links and before submit. Reserve submit before deferred work, with one execution and one Progress route. Widget tests: the shared dialog has exactly two actions and updated copy; each exit path; clean exit; rapid repeated submit.

## 2. Admin editor

- [ ] 2.1 Make `AdminDraftSession` hold fields, images, the Create UUID, the captured Save intent, the Update version token and receipts in memory, with remote Save as the only persistence. Remove local hydration, Save and Exit, the incompatible-fields choice, durable Update recovery and local preservation on Auth loss. Tests: retry in the same editor skips confirmed uploads and associations; a rejection identifying an unusable upload receipt invalidates it and the next Save prepares the selected file again; an ambiguous association replays the still-usable receipt; a committed Create with a lost response followed by field edits replays the same UUID and then updates under the adopted target, without a second Create; read-back of matching fields at the same version leaves an ambiguous Update unresolved; read-back at another version keeps local fields and requires an explicit choice; a successful read does not overwrite later typing; a newer read or edit invalidates an older recovery choice; exit with unsaved work asks for a decision; logout closes the editor and discards work.
- [ ] 2.2 Remove the persisted picker request, its nonce and the Dashboard recovery card. Admin never calls `retrieveLostData`. Tests: the Dashboard shows no recovery offer; the Admin editor makes no lost-data call.

## 3. Android restoration of the public form

- [ ] 3.1 Make the public form route restorable with fields, image references, the client submission identity and its bound account. Before a recoverable pick record `pickerPending` with the current account or explicit signed-out owner, check the encoded snapshot against the 64 KiB budget and wait for the end of the frame; clear the marker on normal return. Above budget clear any earlier snapshot and marker, preserve the live editor and show the warning before launching. After restoration call `retrieveLostData` once: add the returned files only when the restored bucket carries `pickerPending` and the owner matches after Auth initialization, including the bound account when present. Otherwise discard them. When the bucket is missing or unreadable, show a warning through `showSnackBar` with `SnackBarType.warning`, as `content_submission_asset_list.dart` already does for oversized photos, asking to pick the images again. Never start upload or submit. Widget tests with a restoration harness for: restored with returned images added; returned files without `pickerPending` discarded; missing bucket with returned files discarded and the warning snack bar shown; different account discarding state and files; signed-out restoration without guest sign-in; sign-in since the picker opened rejects restoration; oversized state warns before launch and writes no stale snapshot.

## 4. Removal

- [ ] 4.1 Delete the four draft and staged-asset entities with their repositories, mappers and tests, and remove them from the ObjectBox model in this release. Write no code that deletes the legacy staging directories and no upgrade test.
- [ ] 4.2 Run `flutter analyze` and the full Flutter test suite.

## 5. Verification

Before canonical sync, confirm that only the four draft/staging capabilities are retired and that their surviving editor, navigation and server invariants are specified by this change.

- [ ] 5.1 On an Android device with «Non conservare attività», pick images from the public form: it returns with its work and the new images. Repeat with the process killed from `adb` while the picker is open. Install the build once over the previous version and check that the app opens. Then pick from the Admin editor with the same settings: the app returns to the Dashboard, and opening the public form afterwards imports no image. Record the evidence.
- [ ] 5.2 Update `delete-guest-account-data` and `clean-up-orphan-images` to drop the parts that depended on local drafts. In `clean-up-orphan-images`, keep the in-memory receipt invalidation and its test in the open editor as a condition for enabling destruction.
