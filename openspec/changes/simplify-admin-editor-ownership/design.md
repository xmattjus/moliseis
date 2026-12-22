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

- With the legacy branches removed, the 243 tests of the admission matrix pass in the production model with **the same admission table**. First, 27 failed on the call counter only. In production a Save with nothing to write sends no Update and goes straight to the association refresh, so the harness has to count that read instead.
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

A private `_Lane<T>` in the ViewModel file holds one command, its last execution id and its last result. `_admit` assigns the id and the running result before it notifies, as every caller does today. The reset at activation and revocation becomes a loop, so a new operation cannot be forgotten.

These stay as they are:

- Public getters keep their names and types.
- Recovery keeps its own rule: it publishes only while its originating presentation is valid.
- Reservations, their generations, release tracking and disposal order do not change.
- The records survive Create adoption. Adoption replaces `_InstalledEditorContext` while Save is running, so the records cannot live there. Progress would lose its execution.

This is a local detail, not a shared abstraction. If it needs changes to settlement or disposal, it is dropped and the plain fields stay. The rest of the change does not depend on it.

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

### The screen has one policy

`onBack`, `onSaveAdmitted`, `onModerationClose` and `sourceActive` become required, as does `originActive` in Progress. The route already passes all of them. The screen's own `Navigator.pop(true)` goes, so only the route decides whether a moderation result may close the page. The optional `workspaceActive` of the route is not touched.

### How tests migrate

One opener in `test/support/` builds Auth, session and ViewModel, waits for authority, activates the target and can load it. It uses only the public API. Suites that already have a harness keep it.

The fakes follow the server contract:

- `FakeAdminContentSubmissionRepository.create` refuses a missing or invalid UUID with the same error as the real repository.
- `sampleAdminSubmission` has a valid version token by default. Tests about a missing token pass null explicitly.
- A test that saves returns a detail that matches what was saved, both from the write and from the later read.

Each legacy test falls into one of three groups:

1. The behavior is the same: only the opening and the activation change.
2. The data was impossible in production: the data changes, the assertions stay.
3. The assertion is true only in the legacy mode: it is replaced by the production behavior and listed in the PR with the reason.

Known cases of group 3 are in the commands suite. `S3/S4` expects edits during Load and a dirty reload to be refused. `RF1.1` expects a successful Create to leave the editor without a target and to Create again. Production adopts the target. If a migrated test reveals a defect in production, it is reported and decided separately, not hidden by changing the assertion.

## Risks / Trade-offs

- [105 migrated constructions can hide a weakened assertion] → The production change and the test migration are separate commits, group 3 is listed one by one, and an independent review compares old and new assertions.
- [Negative tests can pass because the editor was never eligible] → Each one first shows the same request being admitted.
- [Real Auth and activation make the suites slower] → The opener does no real I/O. In the prototype the matrix ran in about 6 seconds.
- [Moving id and result into `_admit` changes what a listener sees] → Both are assigned before the first notification, and the matrix, phase and reentrancy tests cover it.
- [Late raw throws in `command_it` 9.5.2] → The lock file still resolves 9.5.2. Command creation, release and disposal order are not touched.
