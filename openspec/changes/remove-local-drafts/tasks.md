# Tasks

Tests listed under a task are written before its code.

## 1. Public form

- [ ] 1.1 Make `ContentSubmissionViewModel` hold fields, image references and the client submission identity in memory only, with dirty state against the values at opening. Remove checkpoints, the draft repository and staging from it. Tests: dirty after a field change or an image selection; clean after opening; a successful submit resets the form with a new identity; a retry after a lost response keeps the identity.
- [ ] 1.2 Replace the three-choice exit with «Esci senza salvare» and «Annulla» through the shared dialog, for AppBar back, system back, gestures and programmatic removal. Remove the checkpoint before external links and before submit. Widget tests for each exit path and for a clean exit without a dialog.

## 2. Admin editor

- [ ] 2.1 Make `AdminDraftSession` hold fields, images and receipts in memory, with remote Save as the only persistence. Remove local hydration, Save and Exit, the incompatible-fields choice and local preservation on Auth loss. Tests: retry in the same editor skips confirmed uploads and associations; exit with unsaved work asks for a decision; logout closes the editor and discards work.
- [ ] 2.2 Remove the persisted picker request and the Dashboard recovery card. Test that the Dashboard shows no recovery offer.

## 3. Android restoration

- [ ] 3.1 Make both editor routes restorable with fields, image references, account and session identifiers and the submission identity. After restoration, call `retrieveLostData` once and add the returned files. Discard state and files when account or session differ; never start remote work. Show a notice when state cannot be restored. Widget tests with a restoration harness for: public and Admin restored with returned images added; a different session discarding state; a restoration failure with notice.

## 4. Removal and upgrade

- [ ] 4.1 Delete the four draft and staged-asset entities with their repositories, mappers and tests. At the first start of the new version, delete their rows and both staging directories, then drop the entities from the ObjectBox model. Test the upgrade from a store holding a public draft, an Admin draft and staged files: all removed, nothing submitted.
- [ ] 4.2 Run `flutter analyze` and the full Flutter test suite.

## 5. Verification

- [ ] 5.1 On an Android device with «Non conservare attività», pick images from the public form and from the Admin editor; both return with their work and the new images. Repeat with the process killed from `adb` while the picker is open. Record the evidence.
- [ ] 5.2 Update `delete-guest-account-data` and `clean-up-orphan-images` to drop the parts that depended on local drafts.
