# Tasks

Run the tests with `TZ=Europe/Rome`, as CI does. Keep production changes and test migration in separate commits where the build allows it.

A test that expects a refusal must first show that the same setup admits the request.

## 1. Test support follows the production contract

- [ ] 1.1 Repeat the census in design.md on the current `main`. Verify that no code in `lib/` builds the editor without a session or Auth. If one does, stop and update the design.
- [ ] 1.2 Make the fake repository refuse a Create without a valid UUID v4, give `sampleAdminSubmission` a valid version token by default, and add the shared opener. Verify with a test that the fake and the real repository refuse the same identifiers, and that the suites already on the production model pass with their responses unchanged. Legacy Create tests may fail until group 2 migrates them.
- [ ] 1.3 Move `AdminEditorCommandHarness` to the production model and pass the activation in every request. Count the association refresh as the entry of a Save with nothing to write, with a counter and a barrier separate from those of the Update and of the Load read. `KeepCurrent` still enters at its Update. Verify that the admission table is unchanged and that all matrix and phase tests pass, with matching data where they save successfully.
- [ ] 1.4 Add one test on that harness for a Save with changed fields, held at its Update. Verify first that exactly one Update entered, with the captured fields and the loaded token, and that no association refresh did. Then verify that every operation the `Sv` row of the matrix refuses, including a second Save, is refused with ids, results, call counts and candidate input unchanged, and that candidates are admitted. After the Update succeeds, verify one refresh, one completed Save and a new Save admitted. Confirm once that the test fails if the reservation is released when the Update is sent, and note it in the PR.

## 2. One operating model

- [ ] 2.1 Migrate the commands suite. Verify that every test is assigned to a group from design.md, that `S3/S4`, `RF1.1` and any other group 3 case now assert the production behavior, and that `S3/S4` still refuses other operations during Load. Verify that `A6/S1/S2` still holds a pending Update and checks its captured fields. In `E6`, change a field before the reentrant Save, and verify that it is admitted and sends an Update. Migrate `RF3.1 Save Success then Error then equal Success…` through the recovery in design.md: Create, ambiguous Update, read-back at the captured token, explicit retry. Verify three distinct Save ids, each running and then terminal once, with a duplicate request refused while running. Verify that the original error is kept through the read-back, that ordinary Save is refused until the retry succeeds, and that both Updates send the same fields and token.
- [ ] 2.2 Migrate the ViewModel suite. Verify that every Create sends the session UUID, every Update sends the token of its captured intent, and no useful assertion was dropped. Keep the fields changed in `blocks moderation while a save request is pending`, so that it still holds an Update.
- [ ] 2.3 Migrate the screen suite with real activation and the callbacks the route provides. Verify that moderation closes the page only through the route policy, and that every test that holds a Save shows that the held request was entered.
- [ ] 2.4 In the four suites that omit Auth or bind it late, bind it before the editor is first activated. Do not change their repository responses or assertions. Verify that their revocation tests still show an eligible editor before revocation and none after it, and that a retried Update still sends its original token.
- [ ] 2.5 Require the session and Auth in the constructor, and remove `bindAuth`, the `submissionId` parameter and the legacy branches and fields listed in design.md. Update `dependencies.dart`, the harnesses and the native integration test. Verify that `flutter analyze` is clean, that the Admin suites pass, and that no check on a missing session or Auth remains in the ViewModel.
- [ ] 2.6 Make the activation arguments required. Verify that the project compiles with no omitted activation.
- [ ] 2.7 Make the screen and Progress callbacks required and remove the screen's own pop. Verify with the Workspace tests that each successful moderation closes only its own editor, once.
- [ ] 2.8 Cover the delta spec with the tests named in design.md, and add only what they miss:
  - Edited before the Load: a compatible response completes it and the fields are still unsaved; a raw error keeps the fields and is reported once.
  - Edited after admission but before the read: on an editor with an accepted baseline, a listener changes a field when the Load is first seen running. Verify that no new detail request had entered at that moment. A compatible response completes the Load, and the new fields remain and are still unsaved, with no write sent. An incompatible response asks for a comparison and keeps them. Use the notification and a controlled response, not delays.
  - Edited after the read entered the repository: a successful response does not complete it, does not replace the fields and does not make Save available until a new read.
  - Authority lost after an unsaved editor's Load entered the repository: the fields are gone, and neither the late success nor the late error restores them or changes the next editor.

  Verify that each scenario of the delta spec has a named test and that production code did not change to satisfy it.

## 3. Redundant state

- [ ] 3.1 Remove `ready`, `freshSnapshot`, `saveSessionId` and the duplicate recovery reset. Verify that an editor without an installed session admits nothing, that a new submission accepts photos at once, and that an existing one still requires its loaded detail.
- [ ] 3.2 Introduce the private record per operation and reset the records in a loop, within the limits set in design.md. Verify that the matrix, phase, reentrancy, disposal and Create adoption tests pass with no change to their assertions. If settlement, disposal or ownership has to change, or the code does not get simpler, keep the plain fields and record why in design.md.
- [ ] 3.3 Cover the steps in design.md that no suite checks, also if 3.2 is dropped:
  - Full reset: publish a result for each of the 12 operations, including `reconcile`, over as many openings as needed, then revoke and reopen. Verify that no earlier id or result is visible and that the next id is greater than all earlier ones.
  - Reset with work pending: verify that the reservation still refuses conflicting work until it settles, and that the late result is not published. `admin_editor_reopen_test.dart` already covers part of this.
  - Snapshot invalidation: verify that preview, and Load after a reconciliation, become neutral and keep their id. `RF1.2` already covers candidates.
  - `reconcile`: verify a running result at the first notification, one published result, and none after its presentation retires.

## 4. Ownership decision

- [ ] 4.1 Check each row of the ownership table in design.md against the migrated code and confirm or correct it. Verify that the conclusion is recorded, and stop if a premise has changed.
- [ ] 4.2 Map the overlap cases to tests: same target and another one, with an earlier read or mutation pending, in both completion orders, after revocation, in a new Auth interval and after reopening. Start from `admin_editor_reopen_test.dart` and add only the missing cases. Verify that each case has a named test and that no superseded observation allows a mutation.
- [ ] 4.3 Map the lifecycle cases in the same way: pop before disposal, retirement during an operation, modal and gesture, late callbacks, Create adoption with Progress, revocation before and after dispatch, picker, single report of raw errors, and a single release after settlement. Verify that each case has a named test, and add the missing ones.

## 5. Integration

- [ ] 5.1 Run `flutter analyze` and the full autonomous suite as CI does. Verify that both pass.
- [ ] 5.2 Run `openspec validate simplify-admin-editor-ownership --strict` and compare the implementation with the delta spec. Verify that validation passes and that every scenario has a test.
- [ ] 5.3 Extend `integration_test/admin_workspace_native_test.dart` and its transport as described in design.md:
  - Existing submission: assert that Progress reports the Save as completed.
  - New submission: Create, return to the editor, change a field and Save. Assert one `create` and one later `update`, the new target in the same editor and session, and an `update` payload with the adopted `submission_id` and the token that the Create returned and the following refresh confirmed. Also assert each Progress bound to its own Save and completed, and no conflict or comparison. Place it where later steps do not depend on the earlier row.
- [ ] 5.4 On Android and iOS, run that test. With `admin_editor_reopen_smoke.dart`, open, leave during the first load, reopen and settle the earlier read, and verify one read per opening and no content from the earlier one. Do not use the smoke for Create or Save. List in the PR every check that was not run on a system and leave this task open until it is. The lifecycle does not change, so the full native list of TASK-58 is not repeated.
- [ ] 5.5 Complete the PR with the states and branches removed, the group 3 assertions and the ownership decision. Verify that it states that the independent release gates, including NAV-01, stay open.

## Workflow follow-up

- Get an independent review that compares old and new assertions, and resolve its findings.
- Sync the delta spec and archive the change after the review.
- Update TASK-59 in Notion.
