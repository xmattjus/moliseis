# Proposal

## Why

A revoked Admin interval can leave cached moderation data and stale controls reachable through global navigation. The Workspace cutover also needs coherent editing ownership, authorization based on evidence the SDK actually exposes, and a way to preserve local work when access must end immediately.

## What Changes

- Keep one GoRouter, four public branches and the application Sync gate. Settings opens the sole global `/admin` entry. Strict current SDK qualification and fresh online evidence gate private access, including after any promotion refresh. The application Auth owner reconciles established authority against the live session because SDK notifications and errors do not provide a complete causal history. Verification can outlive a Workspace entry.
- Give each authority interval and entry a fresh local Navigator and Dashboard. Dashboard owns opening one Editor, including exact-session reopening. Install one coherent Editor context tying the draft, activation and remote evidence together so an interrupted replacement cannot lend another target's evidence to an operation.
- Withdraw private access and retire private surfaces immediately on observed authority loss. Qualifying Auth-driven retirement can reserve one best-effort local checkpoint for a stable, dirty installed context under its original account. Retirement during pending work can lose uncheckpointed fields. Successfully recovered fields become the baseline for later Discard. Local preservation confers no remote mutation authority.
- Make explicit Accept replace the saved local draft and establish the accepted fields and comparison baseline only on durable success. Keep Local and safe hydration retain their existing non-persisting behavior.
- Offer an inline recovery card for the exact eligible request. Validate the selected account, durable session, compatible target and nonce at Editor activation. Suppress only the exact request after dismissal or verified initialization. Preserve manual Dashboard refresh, dirty-exit decisions and native Back. Ordinary local fullscreen Progress observes an admitted Save and returns to the same Editor.
- **BREAKING** Retire standalone Admin Login, Editor and Progress destinations and private history restoration. The former Dashboard path becomes the Workspace entry. Workspace-era restoration reaches Home or the ordinary entry. Obsolete Admin destinations, including serialized paths from older builds, use ordinary unknown-route handling. Supported public startup and restoration continue unchanged.
- Remove the Admin-only picker interruption control. Preserve native selection and cancellation, exact-owner settlement and recovery of committed work.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `canonical-app-routing` defines the Admin entry, public isolation and safe restart.
- `explicit-back-navigation` applies existing predecessor and Home fallback behavior to the Workspace landing.
- `command-execution-concurrency` defines live Auth qualification, guarded dispatch, Dashboard admission and return refresh.
- `admin-submission-editor` defines installed editing ownership, local departure, Save Progress and retirement.
- `admin-draft-persistence` defines exact local activation, durable settlement and emergency preservation.
- `admin-local-asset-staging` recognizes the already-reserved retirement checkpoint within the existing local ordering boundary.
- `editor-picker-restoration` defines exact recovery admission and suppression and preserves native picker provenance.

## Impact

The cutover affects the router, application Auth owner, Dashboard, Editor, local draft persistence and private surfaces. Independent server authorization and request-scoped credentials remain mandatory. The design works within the existing composition root, command contracts and ObjectBox storage model.

## Non-goals

General Admin, app, command or navigation redesign, state-management migration, PR #53 history repair, private deep links and restoration, historical Auth-event correlation, polling or watchdogs, continuous autosave, a separate working-copy model or retained pre-retirement Discard baseline, generic ownership infrastructure, dependency changes and backend or schema changes without a separate demonstrated requirement and authorization.

Admin is operated sequentially on a small number of trusted devices. Simultaneous administration, collaborative editing, cross-device draft synchronization and technical session exclusivity are outside scope. Remote conflicts still require explicit review or retry.

## Release gate

**NOT READY FOR PRODUCTION — RELEASE BLOCKED.** Integration requires implementation and automated verification of the revised change in PR #54, resolution or evidence-based disposition of material findings, independent review and explicit owner authorization. The current change retains integrated verification, Android emulator and physical-device acceptance, actual restart and controlled-runtime checks on the final candidate. iOS environment acceptance is deferred to a subsequent PR and remains required on the applicable iOS release candidate. NAV-01 and other independent release gates still apply.
