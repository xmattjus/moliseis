# Proposal

## Why

The follow-up review of PR #57 showed that the native consent acceptance test builds its own Sentry options, so it can keep passing while the production configuration regresses. The remaining guards are regex checks on `lib/main.dart` that do not prove the options the SDK actually receives. Before public release, accidental privacy or consent regressions introduced by developers, agents or SDK updates must fail an automatic check (TASK-64).

## What Changes

- Move the production Sentry option assignments out of `lib/main.dart` into one shared configuration function used by production and by the native acceptance test; tests may override only technical values (DSN, environment, transport).
- Add host contract tests that apply the shared configuration to a real `SentryFlutterOptions` and assert the privacy invariants (Replay session/error rates, PII, print breadcrumbs, sanitizing `beforeSend` behavior, tracing, profiling) with literal expectations independent of production constants.
- Strengthen the source architecture test: one SDK initialization in production, protected options assigned only in the shared configuration, and integration tests that initialize the SDK only through it.
- Adapt the native acceptance test's positive/negative controls to the production `beforeSend`, which strips exception messages.
- Add an Android Debug build job to pull-request CI that builds only when native, SDK-version or bootstrap files change; contract and architecture tests already run in the existing autonomous test job. Configuring them as required checks is a repository-settings step for the owner.
- Point `AGENTS.md` at the canonical specs and regression tests, forbidding adapting a failing privacy test without an intentional spec change.
- Record the native (Android merged manifest, OFF/ON acceptance, payloads), iOS Profile/Release and targeted mutation campaign results in `tasks.md`.

No consent, Replay or payload behavior changes.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `application-observability`: adds a requirement that the telemetry privacy configuration has a single definition shared by production and acceptance, with regressions detected before merge.

## Impact

- `lib/main.dart`, new `lib/config/sentry_configuration.dart`.
- `integration_test/sentry_consent_native_test.dart`.
- `test/utils/logging/sdk_boundary_test.dart`, `test/support/sdk_boundary_source.dart`, new `test/config/sentry_configuration_test.dart`.
- `.github/workflows/pull-request.yml`, `AGENTS.md`.
- No backend, dependency, Kotlin or consent state-machine changes.
