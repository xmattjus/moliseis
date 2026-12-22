# Tasks

Run the tests with `TZ=Europe/Rome`, as CI does. Keep production changes and test migration in separate commits where the build allows it.

A test that expects a refusal must first show that the same setup admits the request.

## 1. Test support follows the production contract

- [ ] 1.1 Repeat the census in design.md on the current `main`. Verify that no code in `lib/` builds the editor without a session or Auth. If one does, stop and update the design.
- [ ] 1.2 Make the fake repository refuse a Create without a valid UUID v4, give `sampleAdminSubmission` a valid version token by default, and add the shared opener. Verify with a test that the fake and the real repository refuse the same identifiers, and that the suites already on the production model pass. Legacy Create tests may fail until group 2 migrates them.
- [ ] 1.3 Move `AdminEditorCommandHarness` to the production model and pass the activation in every request. Count the association refresh as the entry of a Save with nothing to write. Verify that the admission table is unchanged and that all matrix and phase tests pass with data that matches the saved fields.

## 2. One operating model

- [ ] 2.1 Migrate the commands suite. Verify that every test is assigned to a group from design.md and that `S3/S4`, `RF1.1` and any other group 3 case now assert the production behavior.
- [ ] 2.2 Migrate the ViewModel suite. Verify that every Create sends the session UUID, every Update sends the loaded version, and no useful assertion was dropped.
- [ ] 2.3 Migrate the screen suite with real activation and the callbacks the route provides. Verify that moderation closes the page only through the route policy.
- [ ] 2.4 In the four suites that omit Auth or bind it late, bind it before the editor is first activated. Verify that their revocation tests still show an eligible editor before revocation and none after it.
- [ ] 2.5 Require the session and Auth in the constructor, and remove `bindAuth`, the `submissionId` parameter and the legacy branches and fields listed in design.md. Update `dependencies.dart`, the harnesses and the native integration test. Verify that `flutter analyze` is clean, that the Admin suites pass, and that no check on a missing session or Auth remains in the ViewModel.
- [ ] 2.6 Make the activation arguments required. Verify that the project compiles with no omitted activation.
- [ ] 2.7 Make the screen and Progress callbacks required and remove the screen's own pop. Verify with the Workspace tests that each successful moderation closes only its own editor, once.
- [ ] 2.8 Cover the delta spec: an explicit Load with unsaved fields is admitted once and keeps them, for success, expected failure and raw error. Reuse existing tests where they already prove it, and name them in the PR.

## 3. Redundant state

- [ ] 3.1 Remove `ready`, `freshSnapshot`, `saveSessionId` and the duplicate recovery reset. Verify that an editor without an installed session admits nothing, that a new submission accepts photos at once, and that an existing one still requires its loaded detail.
- [ ] 3.2 Introduce the private record per operation and reset the records in a loop, within the limits set in design.md. Verify that the matrix, phase, reentrancy and Create adoption tests pass with no change to their assertions. If settlement or disposal has to change, drop this task and record why in design.md.
- [ ] 3.3 Add a test that revokes and reopens after every operation has published a result. Verify that no execution id or result of the earlier opening is visible in the new one.

## 4. Ownership decision

- [ ] 4.1 Check each row of the ownership table in design.md against the migrated code and confirm or correct it. Verify that the conclusion is recorded, and stop if a premise has changed.
- [ ] 4.2 Map the overlap cases to tests: same target and another one, with an earlier read or mutation pending, in both completion orders, after revocation, in a new Auth interval and after reopening. Start from `admin_editor_reopen_test.dart` and add only the missing cases. Verify that each case has a named test and that no superseded observation allows a mutation.
- [ ] 4.3 Map the lifecycle cases in the same way: pop before disposal, retirement during an operation, modal and gesture, late callbacks, Create adoption with Progress, revocation before and after dispatch, picker, single report of raw errors, and a single release after settlement. Verify that each case has a named test, and add the missing ones.

## 5. Integration

- [ ] 5.1 Run `flutter analyze` and the full autonomous suite as CI does. Verify that both pass.
- [ ] 5.2 Run `openspec validate simplify-admin-editor-ownership --strict` and compare the implementation with the delta spec. Verify that validation passes and that every scenario has a test.
- [ ] 5.3 On Android and iOS, run `integration_test/admin_workspace_native_test.dart` and, with `admin_editor_reopen_smoke.dart`, open, leave during the first load, reopen, Create and Save. Verify the result on both systems, or list in the PR what was not run. The lifecycle does not change, so the full native list of TASK-58 is not repeated.
- [ ] 5.4 Complete the PR with the states and branches removed, the group 3 assertions and the ownership decision. Verify that it states that the independent release gates, including NAV-01, stay open.

## Workflow follow-up

- Get an independent review that compares old and new assertions, and resolve its findings.
- Sync the delta spec and archive the change after the review.
- Update TASK-59 in Notion.
