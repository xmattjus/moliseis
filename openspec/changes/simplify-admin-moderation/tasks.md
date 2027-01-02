# Tasks

This plan is merged first, in its own pull request. Groups 1 to 4 are the first implementation pull request, groups 5 to 7 the second. Tasks 4.3 and 4.4 run after the merge of the first one, and the second starts when they are done. Run the Flutter tests with `TZ=Europe/Rome`, as CI does. The migration runs only on a local database until group 4.

## 1. Server: propose once

- [x] 1.1 Write the migration of design decisions 2 to 5: the checks that stop it, the new `ingest_external_event`, the new `promote_content_submission` from its latest definition, the immutable origin, the unique index, and the removal of the old functions, trigger, constraints and columns. Verify that it applies to a database with the earlier migrations, that it changes nothing when each check fails, and that no function in `public` or `private` still names a dropped column.
- [x] 1.2 Rewrite the ingest, provenance and assets database tests for the new contract, and cover each scenario of `An external event is proposed once`, `Imported submissions keep their origin` and `Imported event promotion links its source record`, with two concurrent first observations and an ingest that overlaps a publication. Keep the cases on image claims, version tokens and closed access. Verify that the runners pass.
- [x] 1.3 Delete the resolution database tests and the parts of the moderation tests that cover only removed functions. Verify that publication, rejection and lock order of imported submissions are still covered by a named test.
- [x] 1.4 Change the importer to the new function, move the needed checks on name and city into `import_logic.ts`, and remove the hash, the normalized shape and the unused `dedupKey`. Verify with its tests that an invalid event is reported without stopping the run, and that a known pending event can still receive its first image once.

## 2. Server: Admin API and shared code

- [x] 2.1 Remove `link`, `apply`, `mergePreview`, `eventCandidates`, `listIgnoredSources` and `unIgnoreSource`, the ignore and acknowledgement options, the source fields of the response and the error codes that cannot happen any more. Verify that each removed operation and option is refused as invalid, and that Reject uses the same path for imported and other submissions.
- [x] 2.2 Delete `external_event_merge.ts`, `external_event_normalization.ts` and their tests, reduce `external_event_candidates.ts` to what the importer uses, and regenerate `database.types.ts`. Verify that `deno check` passes for every function and that no file imports a deleted module.
- [x] 2.3 Remove the cut-over tools of design decision 9 with their tests, the migration and rollout database tests, and the permission in `pull-request.yml` for the deleted runbook. Move the activation and the stop of the daily import to `supabase/tools/README.md`. In `guida-backup-e-chiusura-9-10.md`, keep the general advice on backups and remove the part on the cut-over, which links to the deleted files. Verify that no remaining file links to a deleted one, and that every remaining Deno test and database runner passes with the CI commands.

## 3. App: remove the functions

- [x] 3.1 Reduce the domain and data layers: `AdminExternalEvent` becomes one boolean of `AdminSubmission`, Reject returns no follow-up, and the removed operations leave the repository, the mapper, the fakes and `AppLogger`. Verify with the repository and mapper tests that the app reads the responses of both the old and the new server.
- [x] 3.2 Remove the five operations and their state from the editor ViewModel, together with the refresh after a decision. Verify that the admission matrix passes for the seven operations that stay and that no test on Save, recovery, reopening or authority lost its assertions.
- [x] 3.3 Remove the verification section, the comparison cards and their actions from the editor, and keep the origin mark, the technical details, the locked event type and the required start date. Verify with widget tests the scenarios of `Imported submissions show their origin` and `Primary action follows the state of the submission`, in the compact and the expanded layout.
- [x] 3.4 Remove the ignored sources and the reactivation from the Dashboard and its ViewModel, and simplify the execution record to one read. Verify the scenarios of `Dashboard submissions read is single-flight` and `Dashboard entry and refresh retain their presentation`.
- [x] 3.5 Replace `external_event_token_pipeline_test.dart` with a local test that imports, edits, saves and publishes one event, or remove it if the database tests already cover each step. Verify the choice against the scenarios, and update `.github/CI.md`.

## 4. First pull request: checks and release

- [x] 4.1 Run `flutter analyze`, the full Flutter suite, all Deno tests and all database runners as CI does. Verify that all pass, and that a search for the removed names finds only applied migrations and archived changes.
- [x] 4.2 Write the export query and the deploy steps of the Migration Plan in `supabase/tools/README.md`. In `historical_image_replacement_runbook.md`, add to the recovery of a restored database that this migration is applied before the Admin and the importer resume. Verify the export and the checks on a local database with one imported submission for each status.
- [x] 4.3 With the owner, follow the Migration Plan in production. Verify that the numbers of source records and submissions are the same immediately before and after the migration, then verify step 4 of the plan. After the first scheduled import, verify that any increase equals the submissions that its report says it created. This task needs the owner's authorization.
- [x] 4.4 Tick task 4.3 and record its outcome as the first commit of the second pull request. Verify that this file has no open task in groups 1 to 4.

## 5. App: one owner for each fact

- [x] 5.1 Before changing the state, add a table test that records, for every reachable combination of block and progress, the message, the offered actions and the admitted operations. Verify that it passes on the code of group 3, except for the cases of `A blocked editor explains the block`, which must fail first. Two other rows also fail there: design decision 7 explains them.
- [x] 5.2 Move the last detail and the remote photos to the session, and remove the copies in the ViewModel. Verify that the photo capacity, recovery and Create adoption tests pass unchanged.
- [x] 5.3 Introduce `AdminEditorBlock` in the session and replace the flags, attempts and states listed in design decision 7. Decide on `confirmedFields` with a test that tries to reach it, and record the result in design.md. Verify that the table test passes in full and that the block is written only by the session.
- [x] 5.4 Reduce the Save progress to the values of design decision 7, and derive the messages from the block and the progress. Verify that the Save Progress screen shows the same messages as before for each case of the table.

## 6. App: split the editor

- [x] 6.1 Extract `AdminEditorOperations`. Verify that the admission, execution record, revocation and disposal tests pass, and that no other class uses a command or a reservation directly.
- [x] 6.2 Extract `AdminEditorFields`. Verify that the field, event time, coordinate and validation tests pass.
- [x] 6.3 Extract `AdminEditorPhotos` and `AdminEditorModeration`. Verify that the picker, upload cancellation, capacity, publication and rejection tests pass.
- [x] 6.4 Extract `AdminEditorSave`. Divide its long function by step: write the fields, adopt or confirm them, send the photos, read again. Verify that the Save, recovery, live Save and server copy tests pass with unchanged assertions.
- [x] 6.5 Make the widgets call the parts, and move the tests to one file per part. Verify that the ViewModel has no method that only calls a part, that no part calls another except as design decision 6 allows, and that the production lines of the feature are fewer than before the change. Record both counts in the pull request.

## 7. Second pull request: checks

- [x] 7.1 Run `flutter analyze`, the full Flutter suite and `openspec validate simplify-admin-moderation --strict`. Verify that all pass and that every scenario of the delta specs has a named test.
- [ ] 7.2 Run `integration_test/admin_workspace_native_test.dart` on Android and iOS. Verify Create, Save, photo, Publish and Reject. State in the pull request what was not run on a device, and leave this task open until it is.
- [x] 7.3 Close the findings of the final review. Verify with named tests that a photo change without an answer keeps moderation closed until the photos are read, that the database refuses to publish other photos than the reviewed ones also when a photo commits late, and that Save Progress describes the outcome found after an unexpected error. The server step of the Migration Plan stays with the owner.

## Workflow follow-up

- Update the Purpose of `external-event-provenance-moderation`, which still names change proposals and the migration, when the delta specs are synced.
- Archive the change after the review and the native checks. The owner then deletes the export.
- Then plan the management of published content in the app, and rewrite PR #97 on top of it.
