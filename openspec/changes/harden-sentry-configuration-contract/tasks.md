# Tasks

## 1. Shared configuration and contract tests

- [x] 1.1 Record the baseline (Flutter/Dart and Sentry versions, current init sites, consumers of `productionSentryPrivacyConfigured`, CI jobs, `main` ruleset required checks) in this file and verify it against the checkout and the rules API
- [x] 1.2 Add `lib/config/sentry_configuration.dart` with every protected option, including `traceLifecycle`, and use it from `lib/main.dart` without a `debug:` argument; verify `flutter analyze` passes
- [x] 1.3 Add `test/config/sentry_configuration_test.dart` with a literal expectation for every protected option in Debug and non-Debug mode, an identity check that the installed `beforeSend` is `AppLogger.beforeSend`, and a functional check that the returned event is not null, keeps type `StateError` and no longer contains the private message; verify it passes
- [x] 1.4 Move the Sentry configuration assertion out of `test/utils/logging/supabase_reporting_test.dart`, keep its `SentrySupabaseClient(enableErrors: false)` check, and remove `productionSentryPrivacyConfigured` with its fixture test; verify no consumer remains and both test files pass
- [x] 1.5 Switch `integration_test/sentry_consent_native_test.dart` to the shared configuration with only DSN, environment and transport overrides, replace message markers with correlated checks (automatic positive control through the existing `FlutterError.onError!` trigger with a dedicated allowlisted type, `FlutterError` mechanism and trigger-bounded timestamp window; explicit positive control by the `event_id` of a pre-revocation `StateError` capture; no event after close settlement; private-text absence) within a bounded window, and extend the `FlutterError.onError` filter to the new synthetic marker; verify `flutter analyze` passes

## 2. Source regression check

- [x] 2.1 Extend `test/support/sdk_boundary_source.dart` and `sdk_boundary_test.dart` for single production init inside the `initializeTelemetry:` callback, no `debug:` override, protected assignments only in the configuration file, and shared configuration in `integration_test/` inits, with fixtures for direct, outside-callback, aliased, later-assignment and override bypasses; verify the suite passes on the current tree and each fixture fails as expected

## 3. CI and documentation

- [ ] 3.1 Add the path-gated, fail-closed Android Debug build job with locked dependencies to `.github/workflows/pull-request.yml`; verify on the PR that it builds when a gated file changes and succeeds without building otherwise
- [x] 3.2 Update `.github/CI.md` for the fourth job, the gate paths and the current required checks; verify it matches the workflow and the rules API
- [x] 3.3 Update `AGENTS.md` with pointers to the canonical specs and privacy regression tests, stating that required behavior changes only with a reviewed spec change; verify the links resolve
- [ ] 3.4 After this change is merged into `main`, owner adds the Android job to the `main` ruleset without removing the existing required checks; verify through the rules API that it is listed and that an open PR updated from `main` reports it, and record the result

## 4. Verification campaign

- [x] 4.1 Run targeted mutations and record the failing check for each: session Replay, error Replay, removed `beforeSend`, changed `traceLifecycle`, protected option weakened inside the shared configuration (for example `attachScreenshot = true`), `debug: false` passed from `main.dart`, second production init, protected override in an integration test, `bootstrapApplication` invoking telemetry with consent OFF (expected: bootstrap test), Sentry initialized in `main.dart` outside the `initializeTelemetry:` callback (expected: source check); restore and rerun all checks
- [ ] 4.2 Kotlin compile-error mutation fails the Android Debug build job; record and revert
- [ ] 4.3 Inspect the Android merged manifest (including `SentryPerformanceProvider` and any `io.sentry` profiling metadata) and the iOS `Info.plist` from a Debug build and record findings and the trigger for repeating it on SDK updates
- [ ] 4.4 Run native acceptance OFF/ON phases on an Android device; confirm with an active SDK that the correlated markers are observable before relying on the negative control, that pre-revocation delivery and post-close absence are causally distinguished, that each positive control fails when its synthetic emission is dropped (the explicit one also when an unrelated `StateError` arrives in the window), and record payload observations
- [ ] 4.5 Build iOS Profile and Release, confirm the non-Debug contract test passes, launch a Release build on device with persisted consent OFF (no telemetry initialized or sent), then save ON and relaunch with persisted consent ON (one sanitized event in the Sentry project, no Replay); record build and runtime evidence separately
- [x] 4.6 Run `flutter analyze` and the full autonomous `flutter test` suite and record the result
- [x] 4.7 Simulate the spec sync and reread `application-observability`, `sentry-consent-lifecycle` and `session-replay-privacy` as standalone documents; verify there are no duplicated, contradictory or stale change references

## Evidence

Summaries only; logs, mutation diffs and envelope dumps are not committed.

### Baseline (task 1.1, 2026-12-18, base `f321c9a`)

- Flutter 3.47.5, Dart 3.13.4; `sentry`, `sentry_flutter`, `sentry_supabase` 10.7.0 (pubspec.lock). The Dart SDK exposes no profiling option; `traceLifecycle` defaults to `stream`, `attachScreenshot` and `attachViewHierarchy` to `false`, `enablePrintBreadcrumbs` to `true`.
- SDK init sites: `lib/main.dart` (inside `initializeTelemetry:`) and `integration_test/sentry_consent_native_test.dart` (own options, no `beforeSend`). No other `SentryFlutter.init`/`Sentry.init` in `lib/` or `integration_test/`.
- `productionSentryPrivacyConfigured` consumers: `test/utils/logging/sdk_boundary_test.dart` and `test/utils/logging/supabase_reporting_test.dart`.
- No Sentry metadata in `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle.kts` or `ios/Runner/Info.plist`. The `sentry_flutter` plugin manifest removes `SentryInitProvider` only; `SentryPerformanceProvider` is not removed by the plugin (to inspect in 4.3).
- PR CI: `Flutter analyze`, `Autonomous Flutter tests`, `Autonomous Deno tests`; no Android build. The `main` ruleset requires exactly those three checks (rules API).

### Host verification (tasks 4.1, 4.6, 4.7, 2026-12-18, agent container)

- 4.6: `flutter analyze --no-pub` reports no issues; the autonomous suite (216 files, `TZ=Europe/Rome`, `test/integration/` excluded) passes with 4250 tests and 9 pre-declared skips.
- 4.1, each mutation applied alone, then restored; every one fails the expected check:
  - session Replay `1`, error Replay `1`, removed `beforeSend`, `traceLifecycle` `static`, `attachScreenshot = true` in the shared configuration → `sentry_configuration_test.dart` (both build modes; removed `beforeSend` also fails the functional check);
  - `debug: false` passed from `main.dart`, second production init (aliased, in `lib/utils/http_client.dart`), `sendDefaultPii` override in the native acceptance test, Sentry init in `main.dart` outside `initializeTelemetry:` → `sdk_boundary_test.dart` (shared configuration guard);
  - `bootstrapApplication` initializing telemetry regardless of consent → `bootstrap_test.dart` (three process-latch cases).
  - After restoring, the contract, boundary, Supabase reporting and bootstrap tests pass again (64 tests).
- 4.7: after the deltas, the only stale change references in the three canonical specs (`application-observability` lines 471 and 477, "for this change" and "a withdrawn requirement") are inside the replaced native reporting requirement. The new configuration requirement overlaps the console-interception requirement on `enablePrintBreadcrumbs` without contradicting it. Out of scope and unchanged: "the accepted limitation in design" in the automatic Dart errors requirement.

### CI (task 3.1, PR #77)

- Build path: on `d3d036b` the gate detected native-relevant files and built. The first attempt failed before compiling, with Maven Central answering `429 Too Many Requests` for Kotlin Gradle plugin metadata; the rerun of the failed job succeeded in about 5.5 minutes.
- Skip path: not observable on this PR, because the gate compares the whole PR against its base and the PR changes `lib/main.dart`. To verify on the next PR that touches none of the gated paths.

### Required checks (task 3.4)

- 2026-12-18: the owner added `Android Debug build` to the `main` ruleset after its first green run on this PR; the rules API listed the four checks.
- 2026-12-19: PR #78, based on `main` without the job, never ran it and stayed blocked on the pending required check. The owner removed it; the rules API again lists only `Autonomous Flutter tests`, `Flutter analyze` and `Autonomous Deno tests`, and PR #78 became mergeable. Lesson: require a new job only after its workflow is on `main`.
- Next: after merging this change, re-add the check and confirm it on an open PR updated from `main`. PR #78 touches no gated path, so it can also close the skip-path half of task 3.1.
