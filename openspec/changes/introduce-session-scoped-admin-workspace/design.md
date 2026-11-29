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

Dashboard alone opens an Editor. Use one synchronous selection reservation across New, Edit, reactivated items, recovery and resuming the active checkpoint session. Qualify the reservation by the originating Dashboard, authority and selection. Release it on refusal, failure, normal return or retirement as applicable. If B is refused because A owes a checkpoint, keep or return to Dashboard with access to reopen exact A under ordinary admission. Create adoption updates the same durable session. A normal local Editor push completion requests best-effort Dashboard refresh under live ownership. Progress dismissal completes its own push. Recovery recheck is independent of remote list refresh. Keep manual read lanes and their loading, dismiss-wait and settlement contracts.

### Authority and activation

Use PR #53's opaque continuous authority identity. Revoke it before notifying listeners on observed loss, replacement, invalid session or stream error. A later grant creates a new interval even with the same account. Valid same-account refresh and normal resume can preserve continuity. Check captured authority and owner at synchronous admission, deferred entry, after relevant awaits or reentrant notifications, on publication and before new privileged phases. Check qualifying live session evidence at dispatch even if SDK notification has not arrived. Tear down private painting, input, overlays, focus and semantics on reconciliation, including outgoing layers. Mandatory removal retires the presentation even with continuous authority.

GoTrue 2.27.2 installs cached initial sessions and may recover a non-expired same-account session without a new event. Require fresh online evidence for an unverified restored session, using the existing Auth user lookup for current credentials. Correlate the result to current session evidence and the originating validation or observation. Invalidation, stream error, supersession and retry revoke obsolete success and error effects, including A to invalid to A. Historical snapshots may end continuity but cannot grant authority to a later session. A login response supplies correlation evidence. Offline cold entry stays safe with retry and retains durable data. Connectivity loss alone does not end an established interval. No polling.

Construct the Dashboard owner with authority before its initial read. Keep lane reservation, pre-frame admission and publication checks, post-mutation refresh qualification and private command settlement. The owner cannot be rebound. Gate the subtree and its effects so retired data has no rendering path. Capture logout authority and verify the live session immediately before deferred SDK sign-out. Rejected login cleanup uses its active attempt and exact live response/session correlation. Anonymous restoration still requires an absent session.

The app-scoped Editor and draft session remain in the existing composition root. Adapt the existing activation and initialization fences to accept originating owner validity before lookup, across awaits and before installation or publication. An obsolete attempt must fail even if the successor makes no selection. Same-target reuse can use valid completed app-owned state. An unfinished obsolete initialization cannot make the successor ready, and it must release for retry. Preserve valid existing state, durable obligations and safe settlement of already-entered reconciliation. Owner identity, existing activation/generation and a revocable validity check suffice. Repositories and durable records need no Workspace visit identifier.

### Privileged phases and operation settlement

At the common Admin repository `_invoke` for `admin-content-submissions`, finish any necessary credential refresh, then check the original authority and live qualifying principal, capture its token and invoke with explicit per-request Authorization without an application async gap. Functions Client 2.7.1 merges the request header before async encoding. Supabase 2.16.2 can still await token lookup or fail, but its HTTP wrapper only fills an absent Authorization header. Keep bearer data inside the data boundary and out of diagnostics, including SDK header logging. Server admission remains independent. Shared Cloudinary preparation only checks authenticated presence and uses principal-independent parameters. Keep existing upload cancellation, staged ownership and guarded, bound Admin association.

A command reserves synchronously but may enter later. Authority loss stops new privileged phases. Already-entered work follows its exact owner and settlement barrier, even if no Progress is installed. Preserve pending identity, captured Save, Create adoption, conditional Update/read-back, receipts, local repair, Retry and original reporting. Keep ambiguous work recoverable instead of replaying it automatically or claiming rollback. Preserve explicit checkpoint obligations under continuous authority when local presentation departs.

### Local Back, Progress and private surfaces

Use ordinary local routes, `PopScope` and nested Back delegation as needed. Check originating/current routes where dispatch requires them. Keep one local dirty-exit decision and the existing immutable review, effective-baseline discard and serialized Save and Exit checkpoint. Recheck the current decision, authority, activation, review and source after awaits and before removal. A failed checkpoint or newer uncheckpointed edits can refuse voluntary departure while the Editor and authority stay current. Mandatory retirement bypasses consent and settlement. Revalidate before queued persistence enters. Already-entered persistence settles under its exact owner, and obsolete decisions have no effects on any presentation. Current successful moderation can close its originating Editor once, independently of Save.

Save Progress is an ordinary opaque local page for the execution admitted by its Editor. Use the existing theme and Page adapters, checking gesture impact before using any fullscreen-dialog transition flag. Running Progress owns Back and refuses ordinary dismissal. Terminal dismissal reveals the same Editor. Explicit Retry or repair can bind Progress to its newly admitted execution. No Progress is required when retirement wins before installation.

Move reject, promotion, photo removal and dirty-exit dialogs to the nearest Navigator and dismiss through the dialog's own context. Scope menus, overlays, focus, semantics and the ScaffoldMessenger to the private subtree. Ordinary finite feedback keeps its behavior and selective Replay masking. Admin media thumbnails do not open the public root Gallery. The native picker can interrupt Flutter or complete late. Supported Admin flows do not put a public form or Upload above Workspace. The historical synthetic public cover is isolation evidence. A general visibility or history coordinator has no supported caller.

### Recovery and restart

Render an inline recovery card in Dashboard content independently of remote list loading, empty state or initial error. Keep the explicit manual-refresh waiting surface. Use the existing account-qualified lookup. Revalidate the captured account/session/target and nonce before opening the exact candidate. Dismissal and verified initialization, including a successful retry, suppress only that request for that Dashboard owner. Navigation acceptance, failure and refusal do not consume it. A new nonce in the same session remains eligible. Ordinary feedback has no role in card scheduling.

Keep `navigationNonce`, committed files and durable owner metadata. Before native pick, preserve existing checkpoint and intent. Attach only a live attributable result under the original owner and request. Keep nonce compare-and-clear. Native selection and cancellation use the existing plugin and errors such as `already_active` settle through the existing error path with later explicit retry. Remove the Admin-only interruption control and callbacks, exposed identity and state used only by that control. The app-owned Editor and Draft Session can outlive Workspace. Retain the minimum request-bound mechanism that revokes obsolete effects and settles a retired owner’s reservation even while its native Future is pending. Assess shared internals by their remaining responsibilities. No native cancellation protocol, tracking, timeouts, retry scheduling, relaunch, media coordinator, new dependencies or Public picker changes. Process death loses the native Future. Admin does not drain `retrieveLostData` or attach unattributed media.

Remove Editor `RestorationMixin`, its `RestorableStringN` and target-derived bucket, restored-session activation and URI bindings for `session`, `attempt` and `editor`. Do not add local restoration scopes or restorable private pushes. When stock startup would restore an Admin presentation, use Home (Explore root) or the ordinary `/admin` entry under fresh authority. Preserve supported public startup destinations and deep links, shell and branch state, and Gallery restoration. Use ordinary unknown-route behavior for obsolete Admin paths.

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

- The owner accepts the residual native lifecycle risk of an unresolved picker Future while its owner stays current. Historical Android acceptance observed a retained native request and `already_active` after local settlement. It did not establish an indefinitely unresolved Future in ordinary use. The owner reported successful ordinary device use from main.

## Migration Plan

Land authority and dispatch safeguards with the local cutover. Remove global Admin entry variants, exit/match permits, listeners and private restoration in the same change. Keep existing public exit protections, including form transitions. Use existing stored drafts without migration. Verify the production thin slice before merge readiness and keep physical/runtime and independent public gates open until observed. PR #53 stays open and unchanged until the replacement merges and the owner separately authorizes closure.
