# Proposal

## Why

The follow-up review of PR #57 showed that the native consent acceptance test builds its own Sentry options, so it can keep passing while the production configuration regresses. The remaining guards are regex checks on `lib/main.dart` that do not prove the options the SDK actually receives. Before public release, accidental privacy or consent regressions introduced by developers, agents or SDK updates must fail an automatic check (TASK-64).

## What Changes

- Move the production Sentry option assignments out of `lib/main.dart` into one shared configuration function used by production and by the native acceptance test; the acceptance test may override only technical values (DSN, environment, transport). Specialized host tests keep their own isolated options.
- Add host contract tests that apply the shared configuration to a real `SentryFlutterOptions`, with both build-mode values, and assert every protected option (Replay session/error rates, PII, print breadcrumbs, attachments, sanitizing `beforeSend` behavior, trace lifecycle, tracing) with literal expectations independent of production constants; native profiling declarations are checked in the merged manifest and `Info.plist`.
- Move the production SDK initialization and its options callback into the shared configuration file, so the contract test executes the exact callback production passes; reduce the source check to a minimal, representative guard against accidental regressions: the single production init, the consent-gated initializer, the native acceptance init and direct build-mode reads in the configuration. Deliberate workarounds and telemetry-only regressions are left to review.
- Move the Sentry configuration assertion of `test/utils/logging/supabase_reporting_test.dart` into the contract test, keep its `SentrySupabaseClient(enableErrors: false)` check and retire the regex helper `productionSentryPrivacyConfigured`.
- Rework the native acceptance markers so they survive the production `beforeSend` (which strips exception messages) while still identifying the specific pre- and post-revocation events; treat events without a readable timestamp as failures after revocation and assert that launches with persisted consent OFF send no request to Sentry.
- Add an Android Debug build job to pull-request CI on every PR (it runs in parallel and finishes before the Flutter test job), failing on Sentry profiling metadata in its merged manifest; add it to the `main` ruleset's required checks without removing the existing ones; update `.github/CI.md`.
- Add a manual macOS workflow that builds iOS Profile and Release, checks the Release `Info.plist` and runs the native consent acceptance on an iOS simulator, since no Apple device is available.
- Point `AGENTS.md` at the canonical specs and privacy regression tests.
- Record the native (Android merged manifest, OFF/ON acceptance, payloads), iOS (builds, `Info.plist`, simulator acceptance) and targeted mutation campaign results in `tasks.md`.

No consent, Replay or payload behavior changes.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `application-observability`: adds a requirement that the telemetry privacy configuration has one verified definition; rewords the native reporting requirement so its historical acceptance note does not conflict with this change's native verification.
- `sentry-consent-lifecycle`: native consent acceptance uses the production privacy configuration and identifies specific events across revocation.
- `session-replay-privacy`: adds a pre-merge regression scenario for both Replay sample rates.

## Impact

- `lib/main.dart`, new `lib/config/sentry_configuration.dart` (shared options, production callback and the only production SDK init).
- `integration_test/sentry_consent_native_test.dart`.
- `test/utils/logging/sdk_boundary_test.dart`, `test/support/sdk_boundary_source.dart`, `test/utils/logging/supabase_reporting_test.dart`, new `test/config/sentry_configuration_test.dart`.
- `.github/workflows/pull-request.yml`, new `.github/workflows/ios-verification.yml`, `.github/CI.md`, `AGENTS.md`, the `main` branch ruleset (owner action).
- No backend, dependency, Kotlin or consent state-machine changes.
