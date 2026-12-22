# Design

## Context

See proposal.md for motivation. The baseline is `main` at `48cfeeb3`, the same commit as the TASK-58 audit.

One application-owned `AdminSubmissionEditorViewModel` serves every opening. Each opening has its own generation. Physical work holds a reservation in `_reserved`, tagged with the generation that admitted it, until it settles. `revoke()` retires the generation but keeps the reservations. `activate()` accepts the next target at once, while `_canAdmit(_loadCommand)` requires no reservation at all. The route calls `requestLoad` once, ignores a refusal and has no later trigger.

A temporary probe drove the real Dashboard and router with controlled repository fakes. It used an uncommitted copy of the project. The table shows the state after opening the same target or another one:

| Work of A still pending | How A ended | New editor today | After A settles |
| --- | --- | --- | --- |
| candidates, preview | Back | empty form, no request | still no request |
| reject | session replaced | empty form, no request, Back refused | still no request |
| first detail read | session replaced | loading A's read, Back refused | empty form, no request |

The last two rows add a fact the audit did not list: the earlier work also traps the operator in the new editor. A second set of probes covered detail reads that end abnormally. The command runtime releases the reservation, but the session keeps `hydrationPending`, so Back stays refused with no work running:

| Detail read of the current editor | Baseline after the read ends |
| --- | --- |
| first load, later reload or the refresh after moderating an external update, ending with a raw error | Back refused until another read ends normally; error reported once |
| later reload during which the operator types, with any outcome | Back refused until another read ends normally |
| later reload ending with an assertion | Back refused; `_stopped` refuses every later request until the app restarts |

The probe also reproduced NF-04. After a lost reject response, a second reject returns `409 INVALID_STATUS_TRANSITION`, and the screen shows neither a reload nor a Retry command.

The historical findings listed in TASK-58 (F01–F05, D01–D05) stay closed. The probe did not re-examine them and found no new evidence against them.

## Goals / Non-Goals

**Goals:**

- Fix the opening in the current ownership model with a small change that TASK-59 can keep or move.
- Leave admission rules and the settlement of physical work exactly as they are.

**Non-Goals:**

- A route-scoped ViewModel, removal of the legacy mode, removal of `ready`, or any Auth refactoring (TASK-59 or out of scope).
- Timeouts or cancellation for Admin requests.
- Limiting concurrent edits during Save.
- Other error texts that mention reloading, such as `RELINK_CONFLICT`. TASK-58 does not cover them.
- Migrating the legacy admission matrix or its harness (TASK-59).
- Recovering from an assertion, or closing the independent release gates. tasks.md carries those gates forward.

## Decisions

### The route waits and asks again when the owner notifies

The route tries on activation and then on each ViewModel notification, until one Load is admitted for this opening. The ViewModel already notifies when retired work settles, so no new signal is needed. The route does not keep its own record: `loadExecutionId` is cleared at every activation and set at every Load admission, so its absence means that this opening has had none. A route that activates again, for example through Retry after a failed initialization, counts as a new opening.

This is about admission, not dispatch. An admitted request reaches the repository unless its editor is retired first. In that case there are zero reads, and nothing starts for that opening again. Retry and the recovery commands are separate explicit requests with their own admission. If one of them were admitted first, the automatic request would no longer be needed.

`requestLoad` reserves synchronously, so nested notifications cannot start a second request. The route's existing checks (mounted, active route, live authority, current binding) already stop a closed or replaced editor. Only a route opened with a submission ID waits, so Create adoption does not trigger a load.

This is not a queue in the ViewModel. A refused request still leaves no trace there, as `command-execution-concurrency` requires.

Alternatives:

- Keep a pending load inside the ViewModel. Rejected: it adds one more state to reset on each opening, which TASK-59 aims to remove.
- Refuse `activate()` while work is pending and show the existing error with Retry. Rejected: the operator would have to guess when to retry.

### Every earlier reservation delays the first load

The initial load waits for all earlier work, including advisory reads. This keeps the current admission matrix and needs no change to `command-execution-concurrency`. For the same target it also guarantees that the detail is read after an earlier mutation has settled.

Alternative: let the load start while a retired candidate search or preview is pending. Rejected for this change. It would help only when those reads hang, and a retired detail read would still have to be awaited because the load command is single-flight. TASK-59 will evaluate whether to treat advisory reads differently from mutations, together with the ViewModel scope and on the baseline this change leaves. Nothing here decides that.

### Departure considers only the current editor's work

Admission and departure ask different questions:

| State | Blocks a new Load | Blocks Back |
| --- | --- | --- |
| reservation of an earlier generation | yes | no |
| mutation of the current generation | yes | yes |
| candidates or preview of the current generation | yes | no, as today |
| read admitted by the current generation as its first | yes | only with unsaved work |
| later detail read of the current generation | yes | yes, until it ends |
| open picker or exit decision | as today | yes, as today |
| `_stopped` | yes, until the app restarts | no |

`canRequestExit` will therefore count only reservations of the current generation, while the admission checks keep counting all of them. `_canChangeFields` already makes the same comparison, so a small private helper can serve both. Without this, the waiting state would have no usable Back after a pending mutation.

### Back is allowed during the first load (NF-03)

Two barriers refuse Back today: the loading flag and the session's `hydrationPending`. During the first read they protect nothing, because there is no detail and no edit to lose. The late response is already ignored after `revoke()`, and the next opening waits for it as above.

Whether a read is the first one is decided when it is admitted, from whether a detail is available at that moment, and stays fixed until it settles. `_loadDetail` publishes the detail and notifies before the runtime releases the reservation, so asking `hasLoadedDetail` again would turn the first read into a reload for a few turns. Back would switch off and on again, possibly during a gesture. A Save read-back uses the same command and always counts as a later read.

The exception requires all of these: the Load reservation belongs to the current generation, it was admitted as a first read, and there is no discardable work now. It lifts only that reservation and its `hydrationPending`. The first-read mark alone is not enough, so a pending mark without a running read, the picker, a mutation or an exit decision still blocks. An explicit Retry after a failed first read is still a first read. Later reloads keep blocking Back, because they can overlap with edits and recovery choices.

Alternative: keep Back blocked. Rejected: Back would work while waiting and then stop working when the load starts.

### A detail read always ends its own pending mark

`_loadDetail` will clear `hydrationPending` in a `finally`, for success, expected failure, raw error and assertion. The error keeps propagating with its original stack trace, so the command runtime reports it once and assertions stay fail-loud. The internal refresh after moderating an external update uses the same method and is covered too.

The cleanup must match the session's owner, its generation and the revision of the read, and must change only the pending mark. Two simpler versions are wrong:

- Reusing `abandonHydration` as it is. It also requires the observation to be current, and typing invalidates the observation, so the mark would stay set in that case.
- Clearing the active observation as well. After a conflicting read, the comparison between local and remote fields still needs it.

A read of a retired editor matches neither generation nor revision, so it cannot clear the mark of its successor.

### A stopped owner is not a pending one

After an assertion in current work the ViewModel sets `_stopped` and refuses every later request until the app restarts. The execution has ended, so showing "still finishing" would be false. The ViewModel will expose this condition read-only. While no detail is available, the page of an existing submission then shows an error state with Back, no Retry and the text «L’editor si è interrotto. Chiudi e riavvia l’app.»

An assertion in work that was already retired does not stop the owner. It is reported, its reservation is released and the waiting editor loads. Neither case adds recovery: the contract in `command-execution-concurrency` already allows further work to stop.

### The waiting state replaces the editor

The route shows its own page with Back and a loading `EmptyView`, inside the existing `PopScope` and Escape handling, instead of building `AdminSubmissionEditorScreen`. The text says that an earlier operation is still finishing. It does not promise a duration or mention the earlier submission.

### Copy

- Failed verification: keep only «Impossibile verificare l’accesso all’area redazione.»
- `INVALID_STATUS_TRANSITION`: «Il contributo non è più in attesa. Torna alla lista e riaprilo.» No reload command is added, because reopening already reads the current row. After a refused Save, leaving still asks before discarding edits.

### Prototype evidence

The approach was tried on the same uncommitted copy. In all eight combinations in the first table the new editor waited, then requested its own detail once, and Back worked. The same held with candidates, preview and reject of A pending together, in three settlement orders. In the cases of the second table Back worked again once the read had ended, and each raw error was still reported once. The existing Admin, routing and use-case suites passed without changes to their expectations. The prototype is evidence for the approach, not the implementation.

## Risks / Trade-offs

- [Earlier work never settles, and Admin requests have no app timeout] → Existing submissions stay in the waiting state until that request ends or the app restarts. Back stays usable and the state is explicit. A timeout would need its own decision about unknown outcomes.
- [An assertion stops the shared editor] → No submission can be loaded until the app restarts. The page says so and Back works. The existing contract allows this stop, and this change does not weaken it.
- [Back during the first load makes reopening wait more often] → The wait lasts only as long as the read that was left.
- [Predictive Back starts during the first load and the response arrives before the commit] → Eligibility stays true for a clean editor, also between publication and settlement. A widget test covers it. Device evidence stays with the independent gates.
