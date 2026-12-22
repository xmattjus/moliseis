# Tasks

Tests that show an old defect must fail on the baseline before the fix. Record that result in the PR.

Opening, waiting and departure tests use the production model: `AdminSaveRouteHarness` with its session, bound Auth and router, starting from the real Dashboard. The legacy admission matrix and its harness stay unchanged; TASK-59 migrates them.

These tests observe four stages separately: admission (`requestLoad` accepted or `loading`), repository entry (`getByIdIds` and the other call lists of the fake), publication (fields and feedback on screen) and settlement (the controlled completer has ended and the reservation is free). A test that expects no request must first show that the same setup can produce one.

## 1. Opening waits and loads once (NF-01)

- [x] 1.1 Open submissions from the Dashboard list after leaving candidates and preview through Back, and after a session replacement overtakes a mutation and a detail read, each with the same target and another one. Verify that A's request entered the fake, that B's read does not enter before A settles, and that it enters exactly once afterwards. Verify that these tests fail on the baseline.
- [x] 1.2 In `AdminSubmissionEditorRoute`, request the detail on activation and retry on owner notifications until one request is admitted, as described in design.md. Verify that the 1.1 tests pass when A ends with success, expected failure and raw error.
- [x] 1.3 Show the waiting page while no detail request has been admitted. Verify that it has an accessible Back, no fields and no Save or moderation controls, and that a new submission never shows it.
- [x] 1.4 Cover candidates, preview and a mutation of A pending together, settled in different orders. Verify that B's Load is not admitted before the last one settles and is then admitted once.
- [x] 1.5 Cover retirement while B waits: Back, authority loss, and replacement by C before A settles. Give A, B and C different remote data. Verify that B has no request admitted after its retirement, that C has exactly one automatic request admitted and entered, that no data, error or effect of A or B appears in C, and that C shows its own remote detail.
- [x] 1.6 Cover retirement of B after its Load is admitted: before repository entry, with zero reads, and after entry, with a late success and a late error. Verify that nothing of B is published to C, that C waits, loads once and shows its own detail.
- [x] 1.7 Cover a committed pop whose page is still mounted in its transition while the successor opens. Verify that settlement of A triggers no request from the outgoing page and one from the successor.
- [x] 1.8 Cover notification reentrancy: a listener that notifies or requests Load again during admission and settlement. Verify one admission and one read.
- [x] 1.9 Cover the same target with an entered mutation. Verify that B's read enters after settlement and shows the row returned then, and that a raw error is reported once. While A is pending, verify that B's Load and mutations are refused. Do not assert a general block: candidates, for example, remain admissible during a mutation under the current rules.
- [x] 1.10 Cover A never settling, and B's initial read failing after the wait. Verify that repeated notifications admit nothing while A is pending, that failure shows the existing Retry and return without an automatic retry, and that an explicit Retry enters one more read.
- [x] 1.11 Cover a new submission opened while a candidate read of A is pending. With unsaved edits, verify that Back asks, that cancel keeps the edits and that discard leaves. In a separate case, Create and adopt the target, and verify that the same editor stays open with no additional automatic Load, also when A settles after adoption.
- [x] 1.12 Expose the stopped owner read-only and show the stopped page described in design.md. Verify that an assertion in B's current work still surfaces uncaught, that a first read ended this way shows the stopped page, and that the next existing submission shows it too, with Back and no request. Verify that an assertion in A's retired work surfaces too, but lets the waiting editor load.

## 2. Departure (NF-03)

- [x] 2.1 Make `canRequestExit` ignore reservations of retired generations and leave the admission checks unchanged. Verify through the production model that Back works in a waiting editor and in a new submission while A's mutation or read is pending, and that Back is still refused during the current editor's own mutation. Verify separately that the legacy admission matrix passes unchanged.
- [x] 2.2 End the pending mark of every detail read as described in design.md. For first load, explicit Retry, later reload and the refresh after moderating an external update, cover success, `Result.error` and raw error, and cover an assertion for a later reload. Verify that the mark is cleared, Back is available and the original error and stack are reported once. Verify that the raw-error cases fail on the baseline.
- [x] 2.3 Cover typing during a later reload that ends with success, `Result.error` and raw error. Verify that the edit is kept and Back asks before discarding. Verify that this fails on the baseline, and that the comparison after a conflicting read still works.
- [x] 2.4 Add session tests for the cleanup: a read of a retired activation and an older read of the same activation change nothing in the current one.
- [x] 2.5 Allow departure during the first detail read under the conditions in design.md, with the first-read mark fixed at admission. Verify that a Save read-back is never a first read. Verify AppBar Back, system Back and Escape, then reopen the same target and another one and check for one read per opening. Verify that Back is still refused during a later reload, with an open picker, and during a first read with unsaved work until that read ends.
- [x] 2.6 Cover Android predictive Back and the iOS edge gesture during the first load with the existing gesture helpers, including a response that arrives between start and commit or cancel. Verify Back eligibility at each notification and in a frame where the detail is published and the reservation is still held, not only after everything settles. Verify that only the originating Editor is removed, that cancel leaves it loading or loaded, and that a successor opened afterwards loads once.

## 3. Messages (NF-02, NF-04)

- [x] 3.1 Remove the local-draft sentence from the failed-verification page. Verify with a widget test that Retry and logout remain and that no text mentions a draft.
- [x] 3.2 Change the `INVALID_STATUS_TRANSITION` text as in design.md. Verify with a Workspace test that loses a reject response, receives 409 on the second attempt, shows the new text, returns to the list and reopens the submission with its current remote status.

## 4. Integration

- [x] 4.1 Run `flutter analyze` and the Admin, routing and `domain/use_cases` tests. Verify that all pass and that no existing assertion was weakened. For `canonical-app-routing`, verify that the existing restoration tests cover restart without private history, and add the missing check that no recovery is offered if they do not.
- [x] 4.2 Run `openspec validate fix-admin-editor-reopen-admission --strict` and compare the implementation with every scenario of the delta specs. Verify that validation passes and that each scenario has a test or a stated reason for not having one.
- [x] 4.3 State in the PR that the release gates below remain open and list any native check that was not run. Verify that the PR does not claim production readiness.

## Release gates carried forward

These gates come from `tasks.md` of the archived change `2026-12-08-introduce-session-scoped-admin-workspace`, which stays as written. None of them was run for this change, and completing this change does not close them.

PR #67 later removed local drafts, so these archived steps no longer apply: on iOS, recovery of the original-account checkpoint and staged file; on Android, recovery of the committed draft and staged photo after engine replacement, and durable recovery through an explicit recovery action after process death.

In their place, on physical Android and iOS release candidates:

- After process termination with app data retained, and on Android also after engine replacement, the app starts from its retained store. It reaches Admin only through Home or `/admin`, with fresh authorization and a fresh Dashboard.
- Unsaved Admin fields and photos are gone and no recovery is offered. No Save, upload or association is replayed.
- A different account sees nothing of the previous one.

Every other archived check still applies, including predictive Back and edge-swipe commit and cancel, retirement during a gesture or modal, route ownership, background and resume, the native picker, focus and accessibility. NAV-01 and the Sentry consent obligation (TASK-60) also stay open.

## Native checks before the merge

The maintainer ran these checks on Android and on an iPhone 18 Pro simulator. They come before the merge and do not close the release gates above.

`flutter run -t integration_test/admin_editor_reopen_smoke.dart` starts the production Workspace over in-memory data. Reads stay pending until «Rispondi» or «Errore» ends the oldest one, and a strip lists every repository entry. Run on an Android version with predictive Back and gesture navigation, and on iOS. A check is complete only when it has passed on both.

All of them passed on both systems. N.2 on Android and N.1 to N.6 on iOS ran on `fe3ea1da`, the others on `8e05de6c`; the app code is the same in both. The iOS native test needs the simulator in English. The XCUITest runner used on iOS stalled in its final teardown, after every check had been observed.

N.4 first expected the discard question after the gesture on iOS too. That was a mistake in this list: `admin-submission-editor` requires a dirty Editor to block the gesture and only explicit Back to ask. The observed behavior matches that contract, which this change does not modify.

- [x] N.1 Open Target 1 and use the Back gesture while its first detail is pending: once cancelled, once committed. Cancel leaves it loading; commit shows the Dashboard. Then open Target 1 or 2: it waits, offers Back, and after «Rispondi» enters exactly one read of its own.
- [x] N.2 Open Target 1, press «Rispondi tra 5 s», start the gesture and hold it until the strip shows no pending read. Then cancel and, in another run, commit. Cancel leaves the loaded detail; commit removes only that Editor.
- [x] N.3 Leave the waiting page by gesture, AppBar and, on Android, system Back. The abandoned opening never appears in the strip.
- [x] N.4 Edit a loaded submission and use the gesture: the page stays. On Android the discard question appears. On iOS the gesture is blocked without a question, and AppBar Back asks it. Annulla keeps the edit. Esci senza salvare returns to the Dashboard.
- [x] N.5 With a detail pending, press «Nuova sessione», open another target, then «Errore». The new Editor waits, enters one read and shows no error of the previous one. «Disconnetti» while waiting shows the login and enters nothing later.
- [x] N.6 Open and load a target, press «Ricarica» and try to leave: gesture, AppBar and system Back do nothing and show no question. After «Rispondi», and in another run after «Errore», Back works again.
- [x] N.7 Run `integration_test/admin_workspace_native_test.dart` on both systems and `tool/pr54_android_lifecycle_driver.py --predictive-only` and `--back-only` on an Android emulator.

## Workflow follow-up

- Get an independent review of the implementation and resolve its findings.
- Sync the delta specs and archive the change after the review.
- Update TASK-58 in Notion, then start TASK-59 from the resulting `main`.
