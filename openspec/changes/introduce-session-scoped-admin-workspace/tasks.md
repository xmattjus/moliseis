# Tasks

## 1. Continuous authority and work admission

- [ ] 1.1 Adapt PR #53's auth interval and live observation handling. Verify cached/offline or unauthorized entry stays safe with retry, fresh entry succeeds, and held validation success or failure cannot change newer evidence across invalidation and same-account reauthorization. Cover no-frame changes, valid refresh, rejected-login correlation and deferred logout protection.
- [ ] 1.2 Bind Dashboard at construction and fence Editor activation at the originating-owner boundary. Verify pre-frame and deferred admission, stale reads and post-mutation follow-up, retired activation with no successor selection, same-target retry and retirement during initialization. At the Admin dispatch boundary, hold request preparation across account replacement. Verify original outgoing principal, safe failure and credential-free diagnostics, with a negative control omitting request binding.

## 2. Production Workspace cutover

- [ ] 2.1 Wire Settings, the single entry and the authorized Navigator with private modal, feedback and focus ownership. Verify one Dashboard selection across competing opens and same-authority active checkpoint resumption. Add the inline card and verify exact eligibility, account isolation, dismissal, refusal/failure and retry, both nonce suppression cases, and independence from ordinary feedback and remote loading. Preserve manual refresh UI and settlement.
- [ ] 2.2 Replace global Admin exits with local source-owned Back and dirty review. Verify clean Back, single-flight confirmation, Cancel/dismiss, Discard and local Save and Exit with incomplete fields. Hold a decision or reviewed checkpoint across retirement and check that stale completion cannot remove another route. Verify the explicit checkpoint obligation survives ordinary departure.
- [ ] 2.3 Bind ordinary local fullscreen Progress to admitted Save and explicit Retry/repair. Verify no duplicate or cold execution, running Back refusal, terminal dismissal to the same Editor, safe settlement without a visible Progress, Create adoption and guarded moderation closure. Verify one best-effort Dashboard refresh on normal Editor return, including untouched work, with no refresh on Progress dismissal or retirement.
- [ ] 2.4 Remove old Admin destinations, auth routing refresh, match/exit permits and private restoration bindings. Check caller and restoration scope, ordinary unknown-route safety, stock restart to Home or fresh-authorized entry, and startup/fatal Sync, retry and safe return. Preserve public contracts. Record the approved navigation ownership principle in `AGENTS.md`.

## 3. Durable work and integrated verification

- [ ] 3.1 Verify existing durable owners across retirement and reentry using focused draft, staged-asset, picker and settlement regressions. Cover held work, exact pending replay identity, newer fields, safe serialized commits, no duplicate incompatible operation, attributable picker results and nonce compare-and-clear.
- [ ] 3.2 Run the real Settings → Workspace → fresh authority → Dashboard → Editor → Progress → same Editor → Dashboard → Settings thin slice. Include representative private modal retirement, held work, active-session escape, recovery retry and real Sync gate. Verify one bounded public isolation control. Run focused Flutter regressions and analyzer for the affected code.

## 4. Physical and controlled runtime acceptance

- [ ] 4.1 On Android verify system/predictive Back commit and cancel, clean departure, dirty/busy blocking, explicit dirty confirmation, modal and Progress ownership, retirement during a gesture or modal and background/resume. Distinguish Activity recreation from process death. Check late/cancel/error picker results and subsequent selection.
- [ ] 4.2 On iOS verify clean edge swipe, dirty swipe blocking and explicit Back, modal/Progress dismissal, retirement and background/resume, including picker completion or interruption. On both platforms verify focus, accessible interaction, absence of retired content/feedback or successor pops, and real process restart with original-account recovery and different-account isolation. Functional gestures are required. Keep public NAV-01 separate.
- [ ] 4.3 In an authorized disposable environment, verify current Admin dispatch and server denial after demotion. Record prior-credential behavior after logout/replacement, outgoing principal and zero new privileged dispatch after client-observed loss. Verify settlement or durable pending evidence for already-entered work. Record candidate revision and outcomes without credentials.

## Workflow follow-up

- Plan approval precedes implementation authorization. Integrated review precedes merge readiness. Complete physical/runtime acceptance before OpenSpec completion and keep independent public release gates, including NAV-01, open until verified. Sync and archive require separate authorization.
- Use the existing PR #54 for this change. Keep PR #53 open and unchanged until PR #54 merges. Any later closure requires separate owner authorization.
