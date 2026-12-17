# Tasks

## 1. Shared configuration and contract tests

- [ ] 1.1 Record the baseline (Flutter/Dart and Sentry versions, current init sites, CI jobs, branch protection) in this file and verify it against the checkout
- [ ] 1.2 Add `lib/config/sentry_configuration.dart` with the production option assignments and use it from `lib/main.dart`; verify `flutter analyze` passes
- [ ] 1.3 Add `test/config/sentry_configuration_test.dart` with a literal expectation for every protected option (including `attachScreenshot` and `attachViewHierarchy`) and a functional `beforeSend` check; verify it passes
- [ ] 1.4 Switch `integration_test/sentry_consent_native_test.dart` to the shared configuration with only DSN, environment and transport overrides and adapt its markers; verify `flutter analyze` passes

## 2. Architecture guard

- [ ] 2.1 Extend `test/support/sdk_boundary_source.dart` and `sdk_boundary_test.dart` for single init, protected overrides and integration-test inits, with fixture tests for each violation; verify the suite passes on the current tree

## 3. CI and documentation

- [ ] 3.1 Add the path-gated Android Debug build job to `.github/workflows/pull-request.yml`; verify on the PR that it builds when a gated file changes and succeeds without building otherwise
- [ ] 3.2 Update `AGENTS.md` with pointers to the canonical specs and privacy regression tests; verify the links resolve
- [ ] 3.3 Document the required-check setting for `analyze`, `test` and the Android build for the repository owner

## 4. Verification campaign

- [ ] 4.1 Run targeted mutations (session Replay, error Replay, removed `beforeSend`, second init, protected option weakened inside the shared configuration (for example `attachScreenshot = true`), protected override in an integration test, telemetry init with consent OFF) and record the failing check for each; restore and rerun all checks
- [ ] 4.2 Kotlin compile-error mutation fails the Android Debug build job; record and revert
- [ ] 4.3 Inspect the Android merged manifest (including `SentryPerformanceProvider`) from a Debug build and record findings and the trigger for repeating it on SDK updates
- [ ] 4.4 Run native acceptance OFF/ON phases on an Android device and record payload observations
- [ ] 4.5 Verify iOS Profile and Release builds with the shared configuration and record results
- [ ] 4.6 Run `flutter analyze` and the full autonomous `flutter test` suite and record the result
