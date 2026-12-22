# Tasks

Tests that show the old defect must fail on the baseline before the fix. Record that result in the PR.

## 1. Opening waits and loads once (NF-01)

- [ ] 1.1 Add Workspace tests that open submissions from the real Dashboard list. Cover candidates and preview left through Back, and a mutation and a detail read overtaken by a session replacement, each with the same target and another one. Verify that A's request really entered the repository fake, that B's detail is not read before A settles, and that it is read exactly once afterwards. Verify that these tests fail on the baseline.
- [ ] 1.2 In `AdminSubmissionEditorRoute`, request the detail on activation and retry on owner notifications until one request is admitted, as described in design.md. Verify that the 1.1 tests pass for both successful and failed settlement of A.
- [ ] 1.3 Show the waiting page while no detail request has been admitted. Verify with a widget test that it has an accessible Back, no fields and no Save or moderation controls, and that a new submission never shows it.
- [ ] 1.4 Cover obsolete waiting: B leaves through Back, loses authority, or is replaced by C before A settles. Verify that no request starts for B, that C alone loads once, and that no field or feedback of C changes.
- [ ] 1.5 Cover the remaining outcomes: A never settles, and B's initial request fails after waiting. Verify that repeated notifications start no request while A is pending, and that failure shows the existing Retry and return without an automatic retry.
- [ ] 1.6 Cover the same target with an entered mutation that settles as success, expected failure and raw failure. Verify that B's read starts after settlement and shows the row returned then, that other operations stay refused until settlement, and that a raw failure is reported once.

## 2. Departure (NF-03)

- [ ] 2.1 Make `canRequestExit` ignore reservations of retired generations and leave the admission checks unchanged. Verify that Back works in a waiting editor and in a new submission while A's mutation or read is pending, that Back is still refused during the current editor's own mutation, and that the admission matrix test passes unchanged.
- [ ] 2.2 Allow departure during the first detail load when there is no discardable work and no other barrier. Verify AppBar Back, system Back and Escape, then reopen the same target and another one and check for one detail read per opening. Verify that a later reload still refuses Back.
- [ ] 2.3 Cover Android predictive Back and the iOS edge gesture during the first load with the existing gesture helpers, including a response that arrives between start and commit or cancel. Verify that only the originating Editor is removed and that cancel leaves it loading or loaded.

## 3. Messages (NF-02, NF-04)

- [ ] 3.1 Remove the local-draft sentence from the failed-verification page. Verify with a widget test that Retry and logout remain and that no text mentions a draft.
- [ ] 3.2 Change the `INVALID_STATUS_TRANSITION` text as in design.md. Verify with a Workspace test that loses a reject response, receives 409 on the second attempt, shows the new text, returns to the list and reopens the submission with its current remote status.

## 4. Integration

- [ ] 4.1 Run `flutter analyze` and the Admin, routing and `domain/use_cases` tests. Verify that all pass and that no existing assertion was weakened.
- [ ] 4.2 Run `openspec validate fix-admin-editor-reopen-admission --strict` and compare the implementation with every scenario of the delta specs. Verify that validation passes and that each scenario has a test or a stated reason for not having one.
- [ ] 4.3 State in the PR that the Android/iOS and physical-device acceptance gates and NAV-01 remain open, and list any native check that was not run. Verify that the PR does not claim production readiness.

## Workflow follow-up

- Get an independent review of the implementation and resolve its findings.
- Sync the delta specs and archive the change after the review.
- Update TASK-58 in Notion, then start TASK-59 from the resulting `main`.
