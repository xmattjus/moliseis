# Design

## Context

On main at `8c0e61ea42d98641bbb57d829627171bd1a3d279`, Admin auth refreshes GoRouter while private routes, cached Dashboard data and deferred callbacks can remain live. [PR #53](https://github.com/xmattjus/moliseis/pull/53) at `52127fcf06e1d4f7c30d183c3752f812952b453b` provides useful authority guards and illustrates the cost of repairing shared history. The [authorization brief](../../../docs/navigation/harden-admin-navigation-authorization.md) and [deferred-exit brief](../../../docs/navigation/harden-deferred-route-exits.md) describe the baseline failures. Historical synthetic tests establish local navigation feasibility. Integrated behavior remains an acceptance gate.

## Goals / Non-Goals

Design around supported navigation paths and enforce ownership so independently owned components cannot interfere. Keep the application router and public owners, and scope the retirement boundary to private presentation. Existing draft, upload and execution owners continue to govern durable work.

## Decisions

### Entry and local navigation

Settings pushes `/admin` through GoRouter. The entry shows Login, safe verification/retry, or the authorized subtree. Give the subtree and its local Navigator a fresh identity per authority interval and entry. A reused Navigator global key can reparent retired state. Use one app and one GoRouter, with the four public branches and existing root Sync gate.

```text
Root GoRouter -> /admin -> Login / safe verification
                        -> authorized local Navigator
                             Dashboard -> one Editor -> private dialogs
                                                      -> Save Progress
```

Explicit Back from the local Dashboard landing delegates to the enclosing Workspace Page’s existing GoRouter-owned departure boundary. Qualify the originating Dashboard as the current local landing, then use the enclosing Page’s context or the existing feature callback mechanism with its current-route and originating presentation qualification. Keep `requestExplicitBack()` scoped to its existing GoRouter source checks. This returns to the exact retained Settings route or uses the existing Home fallback for an eligible standalone Workspace. System Back and native gestures retain their existing behavior, and Editor and Progress departures stay local.

Dashboard alone opens an Editor. Use one synchronous selection reservation across New, Edit, reactivated items, recovery and resuming the active checkpoint session. Qualify the reservation by the originating Dashboard, authority and selection. Release it on refusal, failure, normal return or retirement as applicable. If B is refused because A owes a checkpoint, keep or return to Dashboard with access to reopen exact A under ordinary admission. Create adoption updates the same durable session. A normal local Editor push completion requests best-effort Dashboard refresh under live ownership. Progress dismissal completes its own push. Recovery recheck is independent of remote list refresh. Keep manual read lanes and their loading, dismiss-wait and settlement contracts.

### Authority and activation

Use PR #53's opaque continuous authority identity. Revoke it before notifying listeners on observed authority loss, session removal or invalidation, account replacement, demotion or an unexpected non-retryable auth stream error. A later grant creates a new interval even with the same account. A qualifying same-account refresh preserves continuity, including after a retryable refresh failure. Check captured authority and owner at synchronous admission, deferred entry, after relevant awaits or reentrant notifications, on publication and before new privileged phases. Check qualifying live session evidence at dispatch even if SDK notification has not arrived. Tear down private painting, input, overlays, focus and semantics on reconciliation, including outgoing layers. Mandatory removal retires the presentation even with continuous authority.

GoTrue 2.27.2 can install a cached session without fresh authorization and can return a refresh result it discarded after a session change. `getUser()` uses the supplied or current access token without refreshing it. Begin cold-start validation for the exact current session evidence and attempt. Obtain usable credentials through SDK `getSession()`, which shares refresh work with SDK recovery. Recheck live evidence and attempt ownership after the await, then use the qualifying current credential for a fresh online `getUser()` lookup. Correlate both success and failure to the current session evidence and active attempt. If a qualifying same-account refresh changes evidence during validation, continue with the new evidence or supersede the old attempt under the same correlation rules. Any fresh SDK evidence used in place of the lookup must independently meet the same freshness, exact-session, non-anonymous and strict Admin metadata requirements. Cached metadata, a returned session or refresh result, and account equality alone confer no authority. Invalidation and supersession fence obsolete effects, including A → invalid → A. Historical observations can end continuity. Only qualifying current evidence can grant authority. A login response supplies correlation evidence.

GoTrue emits `AuthRetryableFetchException` for transport failures and retryable server responses, including HTTP 5xx. Its refresh can emit that error without removing the session, including during auto-refresh on resume. With no independent invalidating evidence, preserve the exact established interval, Workspace, active Editor, uncheckpointed fields and outstanding checkpoint obligation. The error never establishes, restores or transfers authority. Unverified cold entry stays in safe retry with durable data retained. An expired access token or failed refresh alone does not establish session invalidation. Usable credentials remain a separate prerequisite for remote dispatch. Use the existing auth owner and SDK refresh lifecycle.

Construct the Dashboard owner with authority before its initial read. Keep lane reservation, pre-frame admission and publication checks, post-mutation refresh qualification and private command settlement. The owner cannot be rebound. Gate the subtree and its effects so retired data has no rendering path. Capture logout authority and verify the live session immediately before deferred SDK sign-out. Rejected login cleanup uses its active attempt and exact live response/session correlation. Anonymous restoration still requires an absent session.

The app-scoped Editor and draft session remain in the existing composition root. Adapt the existing activation and initialization fences to accept originating owner validity before lookup, across awaits and before installation or publication. An obsolete attempt must fail even if the successor makes no selection. Same-target reuse can use valid completed app-owned state. An unfinished obsolete initialization cannot make the successor ready, and it must release for retry. Preserve valid existing state, durable obligations and safe settlement of already-entered reconciliation. Owner identity, existing activation/generation and a revocable validity check suffice. Repositories and durable records need no Workspace visit identifier.

Each interval binds its account and the authentication session named by the access token `session_id` claim, read with GoTrue's `decodeJwt`. The pinned Dart `Session` model has no session-identity property. A same-session refresh keeps the interval, and any session replacement ends it, including for the same Admin account. A missing or malformed claim, or a subject that differs from the session user, ends an established interval and cannot establish one. The claim only correlates evidence. It is not persisted, and only a fresh `getUser()` lookup or a correlated password grant establishes authority. Fresh verification starts at the Workspace entry, and leaving the entry withdraws a pending attempt.

Pinned GoTrue 2.27.2 `getSession()` and `getUser()`, and the Cronet, Cupertino and `IOClient` clients composed by Molise Is, add no per-request timeout. Concurrent `getSession()` callers share one pending refresh by refresh token. A pending attempt shows only the safe verification state, keeps ordinary Back available and becomes inert when the entry retires. A later entry that shares a still-pending SDK refresh waits on the same transport settlement. No application timeout is added: it would not settle the shared SDK refresh. Restart is the recovery path for an indefinitely pending transport request.

A `403 ADMIN_REQUIRED` from `admin-content-submissions` is reported by the repository to the auth owner with the authority and token captured at entry. The owner revokes only the current interval whose session issued that token. It then requires an explicit retry instead of re-verifying automatically, so an inconsistent server cannot cause a verification loop.

### Review remediation and deferred Admin state work

PR #54 addresses the bounded verification, denial, resume, refresh and Save Progress findings in the existing owners. Qualify foreground verification against the credential used at each SDK boundary. When online lookup observes a promotion before the SDK updates the cached profile, the proof applies to that exact installed session snapshot. GoTrue 2.27.2 also broadcasts the same malformed refresh error it returns through the shared Future. Give the foreground attempt one event turn to correlate that exact error before the Auth observer acts on an unowned error. Report the original cause and stack.

The subsequent [Admin state simplification change (TASK-58)](https://app.notion.com/p/4281b5e75aa7811c9004ecaf2dda0408) owns four findings from review:

- **D01.** After interrupted activation, the published Editor context can still refer to draft A while the active Draft Session refers to B. Operations could affect B while showing A. The targeted guard covers retirement during the resume lookup. TASK-58 owns the broader already-started activation case.
- **D02.** Workspace teardown cancels verification without identifying its originating presentation. A retired entry may cancel a successor's attempt. Establish reachability and qualify cancellation to the owner.
- **D03.** A delayed signed-out observation can revoke a successor interval. Establish SDK event ordering and identify which interval actually ended.
- **D04.** A historical demotion can be lost if the live session regains Admin qualification before delivery. Address with D03 so a historical observation can end its own interval while preserving a successor.

### Privileged phases and operation settlement

At the common Admin repository `_invoke` for `admin-content-submissions`, use the existing SDK refresh path as needed, then check the original live authority, qualifying principal and usable credentials. If any check fails, fail safely without dispatch. Otherwise capture the qualifying token and invoke with explicit per-request Authorization without an application async gap. Functions Client 2.7.1 merges the request header before async encoding. Supabase 2.16.2 can still await token lookup or fail, but its HTTP wrapper only fills an absent Authorization header. Keep bearer data inside the data boundary and out of diagnostics, including SDK header logging. Server admission remains independent. Shared Cloudinary preparation only checks authenticated presence and uses principal-independent parameters. Keep existing upload cancellation, staged ownership and guarded, bound Admin association.

A command reserves synchronously but may enter later. Authority loss stops new privileged phases. Already-entered work follows its exact owner and settlement barrier, even if no Progress is installed. Preserve pending identity, captured Save, Create adoption, conditional Update/read-back, receipts, local repair, Retry and original reporting. Keep ambiguous work recoverable instead of replaying it automatically or claiming rollback. Preserve explicit checkpoint obligations under continuous authority when local presentation departs.

### Local Back, Progress and private surfaces

Use ordinary local routes, `PopScope` and nested Back delegation as needed. Check originating/current routes where dispatch requires them. Keep one local dirty-exit decision and the existing immutable review, effective-baseline discard and serialized Save and Exit checkpoint. Recheck the current decision, authority, activation, review and source after awaits and before removal. A failed checkpoint or newer uncheckpointed edits can refuse voluntary departure while the Editor and authority stay current. Mandatory retirement bypasses consent and settlement. Revalidate before queued persistence enters. Already-entered persistence settles under its exact owner, and obsolete decisions have no effects on any presentation. Current successful moderation can close its originating Editor once, independently of Save.

Save Progress is an ordinary opaque local page for the execution admitted by its Editor. Use the existing theme and Page adapters, checking gesture impact before using any fullscreen-dialog transition flag. Running Progress owns Back and refuses ordinary dismissal. Terminal dismissal reveals the same Editor. Explicit Retry or repair can bind Progress to its newly admitted execution. No Progress is required when retirement wins before installation.

All Flutter modal routes, dialogs, pickers, popups, menus and overlays originating in private Admin presentation belong to the appropriate private presentation owner and retire with it. This includes the location/coordinate picker, Material date and time pickers, Cupertino date/time popups, and moderation, photo removal and dirty-exit dialogs. Use the smallest caller-specific or context-derived ownership change supported by the API and preserve the behavior and Navigator ownership of shared public callers. Dismiss route-backed surfaces via their actual owning route or dialog context. Dismiss other surfaces through their own presentation owner and fence all obsolete results from successors. Scope focus, semantics and the ScaffoldMessenger to the private subtree. Ordinary finite feedback keeps its behavior and selective Replay masking. Admin media thumbnails do not open the public root Gallery. External native `image_picker` activity or controller lifetime follows the separate native request contract and can interrupt Flutter or complete late. Supported Admin flows do not put a public form or Upload above Workspace. The historical synthetic public cover is isolation evidence. A general visibility or history coordinator has no supported caller.

### Recovery and restart

Render an inline recovery card in Dashboard content independently of remote list loading, empty state or initial error. Keep the explicit manual-refresh waiting surface. Use the existing account-qualified lookup. Revalidate the captured account/session/target and nonce before opening the exact candidate. Dismissal and verified initialization, including a successful retry, suppress only that request for that Dashboard owner. Navigation acceptance, failure and refusal do not consume it. A new nonce in the same session remains eligible. Ordinary feedback has no role in card scheduling.

Keep `navigationNonce`, committed files and durable owner metadata. Before native pick, preserve existing checkpoint and intent. Attach only a live attributable result under the original owner and request. Keep nonce compare-and-clear. Native selection and cancellation use the existing plugin and errors such as `already_active` settle through the existing error path with later explicit retry. Remove the Admin-only interruption control and callbacks, exposed identity and state used only by that control. The app-owned Editor and Draft Session can outlive Workspace. Retain the minimum request-bound mechanism that revokes obsolete effects and settles a retired owner’s reservation even while its native Future is pending. Assess shared internals by their remaining responsibilities. No native cancellation protocol, tracking, timeouts, retry scheduling, relaunch, media coordinator, new dependencies or Public picker changes. Process death loses the native Future. Admin does not drain `retrieveLostData` or attach unattributed media.

Remove Editor `RestorationMixin`, its `RestorableStringN` and target-derived bucket, restored-session activation and URI bindings for `session`, `attempt` and `editor`. Do not add local restoration scopes or restorable private pushes. With restoration state produced by Workspace, restart through Home (Explore root) or the ordinary `/admin` entry, which requires fresh authority before opening a new Dashboard. Obsolete serialized Admin destinations from older builds follow ordinary unknown-route handling, just as direct requests for those paths do. Preserve supported public startup destinations and deep links, shell and branch state, Gallery restoration and existing Sync interception and validated return.

The existing Sync gate observes synchronous admission from construction, Retry and Explore. Mandatory replacement can retire Workspace and return to a fresh entry or Home. Preserve fatal behavior and validated return. No routine background Sync feature is in scope.

### Selective reuse from PR #53

| Responsibility | Disposition | Scope |
|---|---|---|
| Continuous Admin authority | KEEP | Opaque interval and synchronous invalidation |
| Auth observation and Dashboard guards | ADAPT | Fresh correlated evidence. Construction-bound Dashboard, guarded entry, publication and settlement |
| Editor activation and draft hydration fences | ADAPT | Existing exact owners and originating installation validity |
| Dashboard location listeners | REPLACE | Ordinary local Editor return qualified by originating owner |
| Dashboard replacement counters, rebinding/reset, domain visit token | DROP | Fresh owner and local revocation supply the required boundary |
| Recovery candidate identity | KEEP | Exact nonce, owner, revalidation and outcome |
| Recovery route-attempt reconciliation and Snackbar scheduling | DROP | One local selection and inline card |
| Shared private feedback withdrawal | REPLACE | Local messenger ownership |
| Global Admin exit policy and Progress navigation | REPLACE | Local dirty decision and ordinary Progress route |
| Private restoration, history router/parser, public replay and completer bridging | DROP | Stock root navigation and fresh private entry |
| Privileged Admin credential binding | ADD | One request-scoped header at the existing Admin boundary |
| Cloudinary preparation binding expansion | DROP | Shared authenticated preparation remains principal-independent |
| GoRouter upgrade | DEFER | Separate public dependency and NAV-01 work |

## Risks / Trade-offs

- Fresh cold-start verification makes offline Admin unavailable. Verify safe retry and original-account recovery without losing data.
- A Navigator can finish a gesture after authority changes. Verify exact local ownership, pre-frame effect fencing and removal of outgoing private content with the real theme. Functional behavior is required on devices. Animation parity is optional.
- Retirement during a request can leave an ambiguous server result. Preserve durable pending evidence and verify server behavior separately in a controlled environment.
- The owner accepts that an indefinitely unresolved native picker Future can leave a current Editor behind its existing operation barriers. Ordinary Back, Save, moderation and further selection may remain unavailable until native settlement, owner retirement or app restart. If normal native completion is impossible and the owner stays current, the user may need to restart. Committed checkpoints, navigation intent and valid staged files remain recoverable under the existing persistence contract. Runtime edits since the last successful checkpoint have no restart guarantee. Historical Android acceptance recorded a retained native request and `already_active` after local settlement, and the owner reported successful ordinary device use from main. Neither established an indefinitely unresolved Future in ordinary supported usage.

## Migration Plan

Land authority and dispatch safeguards with the local cutover. Remove global Admin entry variants, exit/match permits, listeners and private restoration in the same change. Keep existing public exit protections, including form transitions. Use existing stored drafts without migration. Verify the production thin slice before merge readiness and keep physical/runtime and independent public gates open until observed. PR #53 stays open and unchanged until the replacement merges and the owner separately authorizes closure.
