# Proposal

## Why

A revoked Admin authority interval can leave cached moderation data and stale controls reachable through global navigation. Give private presentation an independent lifetime while preserving recovery and settlement of work already admitted.

## What Changes

- Keep GoRouter, the four public branches and the existing application Sync gate. Settings opens the sole global `/admin` entry. Unverified sessions require fresh online evidence before private UI or work becomes available. A retryable Auth transport or service failure alone preserves established local authority and work.
- Give each continuous Admin authority interval a fresh local Navigator and Dashboard. Dashboard alone opens one Editor at a time, including access to a retained session that needs an explicit checkpoint. Private Flutter modals, pickers, popups, menus, overlays, feedback and focus retire with the subtree. Shared public callers retain their existing presentation behavior.
- Present recovery through an inline Dashboard card keyed to the exact eligible request. Present admitted Save through an ordinary local fullscreen route that returns to the same Editor. Preserve dirty-exit and functional native Back behavior.
- **BREAKING** Retire the standalone Admin Login, Editor and Progress destinations and private history restoration. The former Dashboard path becomes the Workspace entry. Workspace-era restoration leads to Home or the ordinary Workspace entry. Durable work remains recoverable through a fresh authorized Dashboard. Supported public startup and restoration continue unchanged. Obsolete Admin destinations, including serialized paths from older builds, use ordinary unknown-route handling.
- Remove the Admin-only picker interruption control. Use native selection and cancellation while retaining exact-owner settlement on retirement.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `canonical-app-routing` defines the Admin entry, public isolation and safe restart.
- `explicit-back-navigation` applies the existing predecessor and Home (Explore root) policy to the Workspace landing.
- `command-execution-concurrency` defines authority, guarded dispatch, Dashboard admission and return refresh.
- `admin-submission-editor` defines local Editor departure, Save Progress and retirement.
- `admin-draft-persistence` qualifies local activation and preserves durable owner and checkpoint obligations.
- `editor-picker-restoration` defines the recovery card and preserves native picker provenance.

## Impact

The cutover affects the app router and Admin auth, Dashboard, Editor, dialogs and feedback. Existing durable stores, server authorization and public owners remain in place. Implementation records the approved navigation ownership principle in `AGENTS.md`.

## Non-goals

Admin deep links, legacy aliases, mixed-history repair, public navigation redesign, dependency upgrades, schema migrations and custom routing or transition infrastructure are out of scope.

## Release gate

**NOT READY FOR PRODUCTION — RELEASE BLOCKED.** Integration review of PR #54 can establish whether the targeted remediation is ready to merge. Production release requires resolution of the material Admin state findings tracked in [TASK-58](https://app.notion.com/p/4281b5e75aa7811c9004ecaf2dda0408) and joint acceptance on the final revision integrating both changes. Acceptance stays owned by this change and includes Android emulator and iOS simulator coverage, physical Android/iOS checks, real restart and recovery, and controlled runtime authorization. Independent release gates, including public NAV-01, still apply.
