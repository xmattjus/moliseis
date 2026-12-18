# Tasks

## 1. Shared configuration and contract tests

- [ ] 1.1 Record the baseline (Flutter/Dart and Sentry versions, current init sites, consumers of `productionSentryPrivacyConfigured`, CI jobs, `main` ruleset required checks) in this file and verify it against the checkout and the rules API
- [ ] 1.2 Add `lib/config/sentry_configuration.dart` with every protected option, including `traceLifecycle`, and use it from `lib/main.dart` without a `debug:` argument; verify `flutter analyze` passes
- [ ] 1.3 Add `test/config/sentry_configuration_test.dart` with a literal expectation for every protected option in Debug and non-Debug mode and a functional `beforeSend` check; verify it passes
- [ ] 1.4 Move the Sentry configuration assertion out of `test/utils/logging/supabase_reporting_test.dart`, keep its `SentrySupabaseClient(enableErrors: false)` check, and remove `productionSentryPrivacyConfigured` with its fixture test; verify no consumer remains and both test files pass
- [ ] 1.5 Switch `integration_test/sentry_consent_native_test.dart` to the shared configuration with only DSN, environment and transport overrides, and replace message markers with distinct exception types plus a private-text absence check; verify `flutter analyze` passes

## 2. Source regression check

- [ ] 2.1 Extend `test/support/sdk_boundary_source.dart` and `sdk_boundary_test.dart` for single production init, no `debug:` override, protected assignments only in the configuration file, and shared configuration in `integration_test/` inits, with fixtures for direct, aliased, later-assignment and override bypasses; verify the suite passes on the current tree and each fixture fails as expected

## 3. CI and documentation

- [ ] 3.1 Add the path-gated, fail-closed Android Debug build job with locked dependencies to `.github/workflows/pull-request.yml`; verify on the PR that it builds when a gated file changes and succeeds without building otherwise
- [ ] 3.2 Update `.github/CI.md` for the fourth job, the gate paths and the current required checks; verify it matches the workflow and the rules API
- [ ] 3.3 Update `AGENTS.md` with pointers to the canonical specs and privacy regression tests, stating that required behavior changes only with a reviewed spec change; verify the links resolve
- [ ] 3.4 Owner adds the Android job to the `main` ruleset without removing the existing required checks; verify through the rules API and record the result

## 4. Verification campaign

- [ ] 4.1 Run targeted mutations and record the failing check for each: session Replay, error Replay, removed `beforeSend`, changed `traceLifecycle`, protected option weakened inside the shared configuration (for example `attachScreenshot = true`), `debug: false` passed from `main.dart`, second production init, protected override in an integration test, telemetry init with consent OFF; restore and rerun all checks
- [ ] 4.2 Kotlin compile-error mutation fails the Android Debug build job; record and revert
- [ ] 4.3 Inspect the Android merged manifest (including `SentryPerformanceProvider`) from a Debug build and record findings and the trigger for repeating it on SDK updates
- [ ] 4.4 Run native acceptance OFF/ON phases on an Android device, confirm the exception-type markers and record payload observations
- [ ] 4.5 Verify iOS Profile and Release builds with the shared configuration and record results
- [ ] 4.6 Run `flutter analyze` and the full autonomous `flutter test` suite and record the result
- [ ] 4.7 Simulate the spec sync and reread `application-observability`, `sentry-consent-lifecycle` and `session-replay-privacy` as standalone documents; verify there are no duplicated, contradictory or stale change references
