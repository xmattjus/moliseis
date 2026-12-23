# Design

## Context

See proposal.md for motivation. The baseline is `main` at `89c48fa`, after TASK-58 was merged and archived.

### Who builds the editor

| Mode | Session | Auth | Built by |
| --- | --- | --- | --- |
| production | yes | yes | `dependencies.dart`, route and Sync harnesses, dashboard and repository tests, the native test |
| late or missing Auth | yes | missing, or bound after construction | 9 constructions in four ViewModel suites |
| legacy | no | no | 106 constructions: 37 in the ViewModel suite, 8 in the commands suite, 60 in the screen suite, 1 in `AdminEditorCommandHarness` |

No code in `lib/` uses the last two. Both fail open: without Auth every authority check returns true, and without a session a null activation counts as current.

### Sources of truth to preserve

| Fact | Owner |
| --- | --- |
| continuous authority | `AdminAuthViewModel.ownsLiveAuthority` |
| account, session UUID, target, activation | `AdminEditorSession` |
| current fields, effective baseline, remote baseline, write intent, receipts | `AdminEditorSessionState` |
| detail availability, status, version, moderation evidence | `_InstalledEditorContext` |
| physical work still pending | the ViewModel's reservations |
| which opening admitted that work | the generation stored with each reservation |

Detail readiness is `_InstalledEditorContext.hasLoadedDetail`. It is unrelated to the session's `ready` and stays.

### Prototype evidence

An uncommitted copy of the project was used to test the plan. It is evidence for the approach, not the implementation.

- With the legacy branches removed, the 243 tests of the admission matrix pass in the production model with **the same admission table**. First, 27 failed on the call counter only. In production a Save with nothing to write sends no Update and goes straight to the association refresh, so the harness has to count that read instead. That replaces a mutation with a read, so the matrix alone no longer covers a Save whose Update is pending. See "A pending Update keeps its own coverage".
- `admin_editor_phase_test.dart` failed in 22 of 33 tests: 16 only because calls omitted the activation, 6 because the fakes returned details that do not match the saved fields, or expected an Update from a Save with nothing to write. All 33 pass with coherent data.
- Workspace, reopening, departure, gesture, dashboard, recovery, repository and session suites pass without changes to their assertions, also with the per-operation record described below.
- The ViewModel goes from 3247 to 3151 lines without the legacy mode, and to 3078 with the record.

The ViewModel, commands and screen suites (105 constructions) were not migrated in the prototype.

## Goals / Non-Goals

**Goals:**

- One way to build, activate and use the editor, enforced by the compiler where possible.
- Fewer states and reset lists, with the same admission, settlement and authority rules.

**Non-Goals:**

- Removing `_generation`, `_revoked` or the paired `_obsolete` and `_authority` checks around awaits. Some look redundant, but revocation precedes disposal and nothing proves the removal safe.
- Changing which operations exclude each other, or treating advisory reads differently from mutations.
- Limiting edits during Save or Accept, splitting the ViewModel, replacing `command_it`, or changing `AdminAuthViewModel`.
- Removing the screen's ability to rebind to another ViewModel. It is unreachable with one owner, but it is separate defensive code with its own tests.
- Public submission navigation and Predictive Back settlement.

## Decisions

### Session and Auth are constructor requirements

`editorSession` and a new `auth` parameter become required. `bindAuth` and the `submissionId` parameter go. The constructor subscribes to Auth and applies its current state exactly as `bindAuth` does today, so revocation still precedes Provider rebuilds.

Alternative: require only the session and keep `bindAuth`. Rejected: an editor without Auth would still accept every authority check, and tests would keep a second model.

### Every activation argument is required

Setters and `request…` methods take `required AdminEditorActivation? activation`. With a session, a missing activation is always refused: a setter returns without a trace. While migrating tests this is dangerous, because a negative test that forgets the activation passes for the wrong reason. The compiler now reports each such call. The type stays nullable because the screen captures `owner.activation`, which can be null.

### One Save, one draft, one dirty state

Removed with the legacy mode: the alternative Save branch, `_fallbackSnapshot`, `_isDirty`, `_draftRevision`, `_legacySubmissionId`, the `issue` and `revision` of a captured Save, the hydration branch without a session, and the rules that refused edits and reload during or after a Load. Without an installed session the editor reports empty fields, no unsaved work and no eligible operation.

### Redundant state

| State | Why it is redundant | Outcome |
| --- | --- | --- |
| `AdminEditorSessionState.ready` | nothing sets it to false | removed; an installed state is the condition |
| `activate(freshSnapshot:)` | no caller passes it | removed |
| `saveSessionId` | no reader in the app or tests | removed |
| recovery state reset in `_clearPresentation` | the context was just replaced | removed |
| execution id and result per operation | 24 parallel fields, set in 14 places, reset one by one | one private record per operation |

### One private record per operation

A private `_Lane<T>` in the ViewModel file holds one command, its last execution id and its last result. There are 12: the 11 operations of the admission matrix and `reconcile`, which the matrix does not cover.

Four steps touch this state today. They stay separate:

| Step | Execution id | Result | Reservation |
| --- | --- | --- | --- |
| Admission | new, from the shared counter | running | taken |
| Snapshot invalidation: candidates, preview, and Load after a reconciliation | kept | neutral | unchanged |
| Full reset at activation and revocation | cleared on all 12 | neutral on all 12 | unchanged |
| Physical settlement | kept | published only if still entitled | removed; the command is released only after disposal |

- `_admit` assigns the id and the running result before it notifies, as every caller does today. The full reset becomes a loop over the 12 records, so a new operation cannot be forgotten.
- The id counter is never reset, so an id is not reused by a later opening.
- An operation publishes its result only while its own snapshot is running. `reconcile` publishes only while its originating presentation is valid, and the reset clears that check too.
- Disposal does not run the reset: the last ids and results stay frozen.
- `KeepCurrent` runs its private Save and preview under its own record and does not touch theirs.
- The records survive Create adoption. Adoption replaces `_InstalledEditorContext` while Save is running, so the records cannot live there. Progress would lose its execution.
- Public getters keep their names and types. Reservations, their generations, error reporting, completion order, release tracking and disposal order do not change.

This is a local detail, not a shared abstraction. If it needs changes to settlement, disposal or ownership, or does not make the code simpler, it is dropped, the plain fields stay and the reason is recorded here. The rest of the change does not depend on it.

### The editor stays application-owned

| | Application owner, simplified | Owner per route | Separate state per opening |
| --- | --- | --- | --- |
| Reset at opening | loop over the records plus a few fields | none | a new object |
| Wait for earlier work on the same target | already there | needs a barrier outside the route | already there |
| Stopped after an assertion | already there | needs a flag outside the route | already there |
| Revocation before disposal | generation and `_revoked` | still needed: a popped page stays mounted | still needed |
| Create adoption during Save | works | works | needs rules for what survives |

`An existing submission opens with its own detail request` requires a new editor to wait for all earlier work, including a mutation on the same target sent under the previous authority. With an owner per route the reservation would leave with its owner. The successor could then read the row before the mutation lands and offer a Save based on it. The server's version check would refuse that Save, but the waiting contract would be broken, and moderation would start from outdated evidence. Keeping the contract needs a registry of pending work shared between owners: the execution manager that TASK-59 rules out.

A separate state object adds an adoption rule and saves little once the records reset in a loop.

So the application owner stays, and there is no change to route, Navigator or disposal. Task 4.1 checks this decision again on the migrated code. If a premise in the table proves false, stop and update this design before continuing.

Checked on the migrated code, every row of the table holds and the decision stands:

- `activate` and `revoke` replace the installed context and reset a few fields plus the records in one loop.
- Reservations are released only when the physical work settles, so a later opening still waits, also for a mutation on the same target.
- The stop after an assertion belongs to the owner and outlives an opening.
- A popped page stays mounted while it leaves, so revocation still comes before disposal.
- Create adoption replaces the context during Save; the records are outside it and Progress keeps its execution.

#### Where each case is tested

| Overlap case | Test |
| --- | --- |
| same or other target, earlier read, search, preview or rejection pending, any ending, in a new Auth interval | `opening … waits for … of 1` |
| several earlier operations, different completion orders | `several earlier operations settle in order …` |
| every operation pending on the same target, an Update included, after revocation and reopening | `a reset keeps the reservation of a pending …` |
| retired while waiting | `an Editor retired by … while waiting never loads` |
| a superseded observation allows no mutation | `typing and replacement invalidate observations including A1 B A2`, `new observation admission invalidates W before choice or Save entry`, `interrupted replacement cannot use A detail to reject B` |

| Lifecycle case | Test |
| --- | --- |
| pop before disposal | `committed Editor pop denies held activation before disposal`, `a popped waiting page still in transition requests nothing` |
| retirement during an operation | `an entered request retired later settles privately`, `K4 revocation during …`, `E11/A3/L1 … revoke inside admission notify` |
| modal and gesture | `Auth retirement removes the private shared date picker`, `retired … predictive commit leaves the public dialog installed`, `… gesture during a first load` |
| late callbacks | `Retired Editor receives no late Accept feedback`, `asks the route once after moderation` |
| Create adoption with Progress | `Create adoption keeps the same Editor and Update opens its own Progress` |
| revocation before and after dispatch | `an admitted request retired before entry never enters`, `reentrant revoke at the field phase blocks every later Save phase`, `entered Save cannot publish after its owner is revoked` |
| picker | `stale picker result cannot enter the replacement editor`, `L1 disposal abandons a native picker and its late failure`, `departing Workspace releases only the held native picker reservation` |
| one report of a raw error | `A4/L1/L2 … late …`, `RF1.4 second Save retains raw reporting beyond upstream teardown` |
| one release after settlement | `… is released once, after it settles` |

### The screen has one policy

`onBack`, `onSaveAdmitted`, `onModerationClose` and `sourceActive` become required, as does `originActive` in Progress. The route already passes all of them. The screen's own `Navigator.pop(true)` goes, so only the route decides whether a moderation result may close the page. The optional `workspaceActive` of the route is not touched.

### How tests migrate

One opener in `test/support/` builds Auth, session and ViewModel, waits for authority, activates the target and can load it. It uses only the public API. Suites that already have a harness keep it.

The fakes follow the server contract:

- `FakeAdminContentSubmissionRepository.create` refuses a missing or invalid UUID with the same error as the real repository.
- `sampleAdminSubmission` has a valid version token by default. Tests about a missing token pass null explicitly.
- A test of an ordinary successful Save returns a detail that matches what was saved, both from the write and from the later read.

The last rule applies only where the test is about ordinary success. A response that disagrees on purpose is the subject of its test and stays as it is: a different field projection, a missing or invalid token, an ambiguous outcome, a conflicting observation, the read-back of an earlier write, or a Create whose adoption fails or needs a decision. If a test asserts a conflict, a refusal, an unknown outcome or a recovery, its responses are not normalized. `admin_save_recovery_remediation_test.dart` and `admin_live_save_test.dart` hold most of these cases and already use a session, so only their Auth setup changes.

An Update sends the token captured in its write intent, not the latest one observed. A first attempt captures the accepted baseline, which `Mantieni i miei campi` may have moved to the examined version. An explicitly authorized retry of an ambiguous Update sends the original captured fields and token again. Only a qualifying read-back that finds the row still at that token authorizes it. A different observed version does not: it follows the existing confirmation or conflict rules, and its token never replaces the one in the original intent.

Each legacy test falls into one of three groups:

1. The behavior is the same: only the opening and the activation change.
2. The test is about ordinary success and its data was impossible in production: the data changes, the assertions stay.
3. The assertion is true only in the legacy mode: it is replaced by the production behavior and listed in the PR with the reason.

Known cases of group 3 are in the commands suite. `S3/S4` expects edits during Load and a dirty reload to be refused; only these two expectations change, while the exclusion of other operations during Load stays. `RF1.1` expects a successful Create to leave the editor without a target and to Create again. Production adopts the target. The end of `A6/S1/S2` saves newer fields right after a failed write. Production requires a read-back after an ambiguous Update, and replays an ambiguous Create with its original fields first. `RF3.1 Save Success then Error then equal Success…` expects the editor to be clean after the failed Save. Production keeps the edit and its unresolved write, so the editor is dirty. If a migrated test reveals a defect in production, it is reported and decided separately, not hidden by changing the assertion.

### A pending Update keeps its own coverage

The matrix keeps its clean editor, and a clean Save enters at the association refresh. In the production model these tests still hold a genuine Update:

| Behavior while the Update is pending | Test |
| --- | --- |
| every conflict of the `KeepCurrent` reservation, whose private Save changes a field | the `Kc` row of the matrix |
| newer edits accepted, then settled as rejected or unexpected failure | `fresh conditional rejection settles only A…`, `unexpected Update failure keeps the intent…` |
| revocation and logout | `entered Save cannot publish after its owner is revoked`, `logout retires the editor while an entered Update settles` |
| captured fields, and newer edits kept after success | `A6/S1/S2 immutable Save`, once migrated |
| Promote and Reject refused | `blocks moderation while a save request is pending`, once migrated |

No production-model test checks the full set of conflicts for Save's own reservation while its Update is pending. One test on the same harness adds it. It does not repeat the matrix: refusals change nothing, so one pending Update can try every operation.

The harness keeps separate counters and barriers for the Update, the association refresh of a Save and the detail read of a Load. The last two both call `getById`, so the harness attributes each read to the operation that holds the reservation.

`E6` and `RF3.1 Save Success then Error then equal Success…` repeat a Create. In production the first Create is adopted, so a second Save with nothing to write would only read.

- `E6`: its listener changes a field before it requests the second Save, which then sends an Update.
- `RF3.1`: its second Save fails with a generic error. For an Update that outcome is ambiguous, so ordinary Save stays refused and changing a field does not help. The test keeps that error and follows the production recovery:
  1. A Create succeeds and is adopted.
  2. A changed field is saved. The Update returns the error, which the Save result keeps.
  3. A read-back finds the row still at the captured token. It is a Load with its own identity and leaves the failed Save result unchanged.
  4. An explicit retry with `resumeCaptured` sends the same fields and token, and succeeds.

  That gives three Save executions, one Create and two Updates, so the test still proves that no execution inherits the result of an earlier one.

Other legacy tests in the commands and screen suites hold a clean Save on `pendingUpdate`. In production that Update is never sent, so the barrier would hold nothing. Each one changes a field, or holds the refresh when it needs a clean editor, for example to open a moderation confirmation.

### Unsaved fields during a Load

The delta spec describes what production already does. Admission and the start of the detail read are two separate moments:

1. `requestLoad` reserves the command, publishes the running result and notifies. No detail request has been sent and no hydration token exists.
2. The deferred action takes the hydration token from the session and calls the repository in the same synchronous turn. The token stands for the fields as they are now.
3. A later change of the fields invalidates the token, so the response cannot be accepted.

Fields stay editable throughout. An edit made between 1 and 2, for example by a listener of the admission notification, therefore counts as made before the read. The token is not taken earlier to change this: the response still never replaces the edit or reports it as saved.

When the edit was made, relative to the start of the read, decides the outcome:

| Case, same authorized editor | Production outcome | Test |
| --- | --- | --- |
| edited before, compatible response | Load succeeds; fields stay unsaved; the next Save uses the observed token | `fresh conditional rejection settles only A…` keeps the fields; no test asserts that they are still unsaved |
| edited before, incompatible response | comparison; ordinary Save blocked | `Keep Local qualifies a separate Save…`, `a conflicting reload keeps its comparison usable` |
| edited after admission but before the read, compatible or incompatible response | the same as the two rows above | missing |
| edited before, expected failure | fields kept; Save waits for a new read | `failed refresh retires the comparison…` |
| edited before, unexpected runtime failure | the same, with one report | missing |
| edited during the read, any ending | the observation is obsolete: Load does not succeed and Save waits for a new read | `typing during a reload…` for the fields, `a read ends its own pending mark…` for the session; no test asserts the Load result and Save |
| authority lost while the read is pending | fields discarded; late completion has no effect | missing for unsaved fields after repository entry; `Deferred detail read observes Auth retirement` stops before it and `an entered request retired later settles privately` is clean |

The cases marked missing, and the ones no test asserted in full, are now in the group `Load with unsaved fields` of `admin_editor_session_lifecycle_test.dart`. Overlap in both admission orders stays with the admission matrix.

On a first Load there is no accepted baseline to compare with. An edit made before the read makes that Load ask for a comparison, and an edit made during it makes the next one ask, even if the remote fields never changed. This is current behavior and stays.

Some combinations cannot happen and need no test: another mutation, a photo removal or a second Load during a Load, and an ordinary departure with unsaved fields while a Load is pending.

### Native checks use a fixture that can succeed

- `admin_editor_reopen_smoke.dart` stays about reopening and settlement. Its Create and Update answers are fixed and do not follow the submitted fields, so a Create or Save there can show a conflict that production would not.
- `admin_workspace_native_test.dart` runs the production repositories over `AdminNativeTransport`, which returns the submitted name and a new version. It already saves an existing submission, but does not assert that the Save completed.
- No native test creates a submission: the transport rejects `create`. It gets one `create` answer that returns the submitted fields with a new id and token, both different from those of the existing row, and keeps answering for that row afterwards. It also records the `submission_id` and `expected_modified_at` of each `update`. This is one controlled response, not a simulated backend. `Create adoption keeps the same Editor and Update opens its own Progress` already covers the same path in widget tests.

## Risks / Trade-offs

- [105 migrated constructions can hide a weakened assertion] → The production change and the test migration are separate commits, group 3 is listed one by one, and an independent review compares old and new assertions.
- [Coherent fakes can erase a recovery case] → Only tests of ordinary success are normalized, and the responses of the recovery suites do not change.
- [Negative tests can pass because the editor was never eligible] → Each one first shows the same request being admitted.
- [Real Auth and activation make the suites slower] → The opener does no real I/O. In the prototype the matrix ran in about 6 seconds.
- [Moving id and result into `_admit` changes what a listener sees] → Both are assigned before the first notification, and the matrix, phase and reentrancy tests cover it. `reconcile` is outside the matrix and gets its own test.
- [Late raw throws in `command_it` 9.5.2] → The lock file still resolves 9.5.2. Command creation, release and disposal order are not touched.
