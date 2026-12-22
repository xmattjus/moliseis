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

The last two rows add a fact the audit did not list: the earlier work also traps the operator in the new editor. The probe also reproduced NF-04. After a lost reject response, a second reject returns `409 INVALID_STATUS_TRANSITION`, and the screen shows neither a reload nor a Retry command.

The historical findings listed in TASK-58 (F01–F05, D01–D05) stay closed. The probe did not re-examine them and found no new evidence against them.

## Goals / Non-Goals

**Goals:**

- Fix the opening in the current ownership model with a small change that TASK-59 can keep or move.
- Leave admission rules and settlement exactly as they are.

**Non-Goals:**

- A route-scoped ViewModel, removal of the legacy mode, removal of `ready`, or any Auth refactoring (TASK-59 or out of scope).
- Timeouts or cancellation for Admin requests.
- Limiting concurrent edits during Save.
- Other error texts that mention reloading, such as `RELINK_CONFLICT`. TASK-58 does not cover them.
- Closing the independent release gates: Android/iOS and physical-device acceptance, and NAV-01.

## Decisions

### The route waits and asks again when the owner notifies

The route records whether this opening has obtained its detail request. It tries on activation and, while it has not, on each ViewModel notification. The ViewModel already notifies when retired work settles, so no new signal is needed. The record is set from the value returned by `requestLoad`. It is reset only when the route activates again.

`requestLoad` reserves synchronously, so nested notifications cannot start a second request. The route's existing checks (mounted, active route, live authority, current binding) already stop a closed or replaced editor. Only a route opened with a submission ID waits, so Create adoption does not trigger a load.

This is not a queue in the ViewModel. A refused request still leaves no trace there, as `command-execution-concurrency` requires.

Alternatives:

- Keep a pending load inside the ViewModel. Rejected: it adds one more state to reset on each opening, which TASK-59 aims to remove.
- Refuse `activate()` while work is pending and show the existing error with Retry. Rejected: the operator would have to guess when to retry.

### Every earlier reservation delays the first load

The initial load waits for all earlier work, including advisory reads. This keeps the current admission matrix and needs no change to `command-execution-concurrency`. For the same target it also guarantees that the detail is read after an earlier mutation has settled.

Alternative: let the load start while a retired candidate search or preview is pending. Rejected for this change. It would help only when those reads hang, and a retired detail read would still have to be awaited because the load command is single-flight. TASK-59 already plans to separate advisory reads from mutations.

### Departure considers only the current editor's work

`canRequestExit` will count only reservations of the current generation. The admission checks keep counting all of them. `_canChangeFields` already makes the same comparison, so a small private helper can serve both. Without this, the waiting state would have no usable Back after a pending mutation.

### Back is allowed during the first load (NF-03)

The current refusal is a side effect of the loading flag, not a protection: before the first detail there is nothing to lose. The late response is already ignored after `revoke()`, and the next opening waits for it as above. The exception applies only while no detail is available and there is no discardable work. Later reloads keep blocking Back, because they can overlap with edits and recovery choices.

Alternative: keep Back blocked. Rejected: Back would work while waiting and then stop working when the load starts.

### The waiting state replaces the editor

The route shows its own page with Back and a loading `EmptyView`, inside the existing `PopScope` and Escape handling, instead of building `AdminSubmissionEditorScreen`. The text says that an earlier operation is still finishing. It does not promise a duration or mention the earlier submission.

### Copy

- Failed verification: keep only «Impossibile verificare l’accesso all’area redazione.»
- `INVALID_STATUS_TRANSITION`: «Il contributo non è più in attesa. Torna alla lista e riaprilo.» No reload command is added, because reopening already reads the current row. After a refused Save, leaving still asks before discarding edits.

### Prototype evidence

The approach was tried on the same uncommitted copy. In all eight combinations in the table the new editor waited, then requested its own detail once, and Back worked. The existing Admin, routing and use-case suites passed without changes to their expectations. The prototype is evidence for the approach, not the implementation.

## Risks / Trade-offs

- [Earlier work never settles, and Admin requests have no app timeout] → Existing submissions stay in the waiting state until that request ends or the app restarts. Back stays usable and the state is explicit. A timeout would need its own decision about unknown outcomes.
- [An assertion stops the shared editor in debug builds] → The waiting state would not end. The existing contract already lets work stop after an assertion, and the assertion is still reported.
- [Back during the first load makes reopening wait more often] → The wait lasts only as long as the read that was left.
- [Predictive Back starts during the first load and the response arrives before the commit] → Eligibility stays true for a clean editor. A widget test covers it. Device evidence stays with the independent gates.
