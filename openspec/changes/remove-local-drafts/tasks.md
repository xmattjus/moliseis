# Tasks

Tests listed under a task are written before its code.

## 1. Public form

- [ ] 1.1 Make `ContentSubmissionViewModel` hold fields, image references, the client submission identity and its bound account in memory only, with dirty state against the values at opening. Remove checkpoints, the draft repository and staging from it. Bind the identity to the current account before the first upload; refuse upload and submit when the account differs. Tests: dirty after a field change or an image selection; clean after opening; a successful submit resets the form with a new identity; a retry after a lost response keeps the identity; a retry after a token refresh of the same account is allowed; a retry after switching account is refused before any upload or submit.
- [ ] 1.2 Replace the three-choice exit with «Esci senza salvare» and «Annulla» through the shared dialog, for AppBar back, system back, gestures and programmatic removal. Remove the checkpoint before external links and before submit. Widget tests for each exit path and for a clean exit without a dialog.

## 2. Admin editor

- [ ] 2.1 Make `AdminDraftSession` hold fields, images, the Create UUID, the captured Save intent, the Update version token and receipts in memory, with remote Save as the only persistence. Remove local hydration, Save and Exit, the incompatible-fields choice, durable Update recovery and local preservation on Auth loss. Tests: retry in the same editor skips confirmed uploads and associations; a definitive association rejection invalidates that receipt and the next Save uploads the selected file again; a committed Create with a lost response followed by field edits replays the same UUID and then updates under the adopted target, without a second Create; an ambiguous Update followed by read-back at another version keeps local fields and admits no Save until the operator chooses; exit with unsaved work asks for a decision; logout closes the editor and discards work.
- [ ] 2.2 Remove the persisted picker request, its nonce and the Dashboard recovery card. Admin never calls `retrieveLostData`. Tests: the Dashboard shows no recovery offer; the Admin editor makes no lost-data call.

## 3. Android restoration of the public form

- [ ] 3.1 Make the public form route restorable with fields, image references, the client submission identity and its bound account. Before launching the picker write `pickerPending` into the bucket and wait for the end of the frame; clear it on a normal return. After restoration call `retrieveLostData` once: add the returned files only when the restored bucket carries `pickerPending` and the identity matches, otherwise discard them. When the bucket is missing or unreadable, show a warning through `showSnackBar` with `SnackBarType.warning`, as `content_submission_asset_list.dart` already does for oversized photos, asking to pick the images again. Never start upload or submit. Widget tests with a restoration harness for: restored with returned images added; returned files without `pickerPending` discarded; missing bucket with returned files discarded and the warning snack bar shown; different account discarding state and files.

## 4. Removal

- [ ] 4.1 Delete the four draft and staged-asset entities with their repositories, mappers and tests, and remove them from the ObjectBox model in this release. Write no code that deletes the legacy staging directories and no upgrade test.
- [ ] 4.2 Run `flutter analyze` and the full Flutter test suite.

## 5. Verification

- [ ] 5.1 On an Android device with «Non conservare attività», pick images from the public form: it returns with its work and the new images. Repeat with the process killed from `adb` while the picker is open. Install the build once over the previous version and check that the app opens. Then pick from the Admin editor with the same settings: the app returns to the Dashboard, and opening the public form afterwards imports no image. Record the evidence.
- [ ] 5.2 Update `delete-guest-account-data` and `clean-up-orphan-images` to drop the parts that depended on local drafts. In `clean-up-orphan-images`, keep the in-memory receipt invalidation and its test in the open editor as a condition for enabling destruction.
