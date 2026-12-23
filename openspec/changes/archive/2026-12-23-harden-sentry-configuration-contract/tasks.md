# Tasks

## 1. Shared configuration and contract tests

- [x] 1.1 Record the baseline (Flutter/Dart and Sentry versions, current init sites, consumers of `productionSentryPrivacyConfigured`, CI jobs, `main` ruleset required checks) in this file and verify it against the checkout and the rules API
- [x] 1.2 Add `lib/config/sentry_configuration.dart` with every protected option, including `traceLifecycle`, the production callback `configureProductionSentry` and the only production init `initializeSentry`, passed from `lib/main.dart` as `initializeTelemetry`; verify `flutter analyze` passes
- [x] 1.3 Add `test/config/sentry_configuration_test.dart` with a literal expectation for every protected option in Debug (by executing `configureProductionSentry`) and non-Debug mode, an identity check that the installed `beforeSend` is `AppLogger.beforeSend`, and a functional check that the returned event is not null, keeps type `StateError` and no longer contains the private message; verify it passes
- [x] 1.4 Move the Sentry configuration assertion out of `test/utils/logging/supabase_reporting_test.dart`, keep its `SentrySupabaseClient(enableErrors: false)` check, and remove `productionSentryPrivacyConfigured` with its fixture test; verify no consumer remains and both test files pass
- [x] 1.5 Switch `integration_test/sentry_consent_native_test.dart` to the shared configuration with only DSN, environment and transport overrides, replace message markers with correlated checks (automatic positive control through the existing `FlutterError.onError!` trigger with a dedicated allowlisted type, `FlutterError` mechanism and trigger-bounded timestamp window; explicit positive control by the `event_id` of a pre-revocation `StateError` capture; no event after close settlement; private-text absence) within a bounded window, and extend the `FlutterError.onError` filter to the new synthetic marker; verify `flutter analyze` passes

## 2. Source regression check

- [x] 2.1 Extend `test/support/sdk_boundary_source.dart` and `sdk_boundary_test.dart` with four structural rules (exactly one production init through `configureProductionSentry` in the configuration file, `initializeSentry` only as `initializeTelemetry` in `main.dart`, acceptance inits as an arrow to `configureSentryOptions(options, ...)`, no direct build-mode reads in the configuration file), with fixtures for each bypass; verify the suite passes on the current tree and each fixture fails as expected

## 3. CI and documentation

- [x] 3.1 Add `.github/workflows/android-build.yml` with the Android Debug build job (locked dependencies, Gradle cache), running on PRs that change `android/**`, `pubspec.yaml`, `pubspec.lock` or the workflow itself and on demand, and keep `pull-request.yml` at its three jobs; verify on the PR that it runs and succeeds
- [x] 3.2 Update `.github/CI.md` for the Android build workflow, its path filter and the current required checks; verify it matches the workflows and the rules API
- [x] 3.3 Update `AGENTS.md` with pointers to the canonical specs and privacy regression tests, stating that required behavior changes only with a reviewed spec change; verify the links resolve
- [x] 3.4 Keep the `main` ruleset at its three required checks, without the path-filtered Android build; verify through the rules API
- [x] 3.5 Add the manual `.github/workflows/ios-verification.yml` (iOS Profile and Release builds without signing, Release `Info.plist` check, native acceptance phases on an iOS simulator) and document it in `.github/CI.md`; verify a run succeeds
- [x] 3.6 Add the merged manifest step to the Android Debug build job with an explicit profiling-metadata policy; exercise it on fixture manifests and confirm the criterion on the first CI run
- [x] 3.7 After this change is merged into `main`, dispatch `ios-verification.yml` manually and record the result; it covers the native test as simplified in `a5b9715`

## 4. Verification campaign

- [x] 4.1 Run targeted mutations and record the failing check for each: session Replay, error Replay, removed `beforeSend`, changed `traceLifecycle`, protected option weakened inside the shared configuration (for example `attachScreenshot = true`), `debug: false` inside `configureProductionSentry` (expected: contract test), a later protected assignment inside `configureProductionSentry` (expected: contract test), production init removed, second production init, production init configuring another options object, `initializeSentry` called in `main.dart` outside the `initializeTelemetry:` callback, protected override in the native acceptance test (expected: source check), `bootstrapApplication` invoking telemetry with consent OFF (expected: bootstrap test); restore and rerun all checks
- [x] 4.2 Kotlin compile-error mutation fails the Android Debug build job; record and revert
- [x] 4.3 Inspect the Android merged manifest (including `SentryPerformanceProvider` and any `io.sentry` profiling metadata) from a Debug build, and the iOS `Info.plist` from the Release build of `ios-verification.yml`, and record findings and the trigger for repeating it on SDK updates
- [x] 4.4 Run native acceptance OFF/ON phases on an Android device; confirm with an active SDK that the correlated markers are observable before relying on the negative control, that pre-revocation delivery and post-close absence are causally distinguished, that each positive control fails when its synthetic emission is dropped (the explicit one also when an unrelated `StateError` arrives in the window), and record payload observations
- [x] 4.5 Run `ios-verification.yml`: iOS Profile and Release builds succeed, and the `prepare`, `active` and `disabled` acceptance phases pass on the simulator (persisted OFF with no telemetry, ON with correlated events and revocation, OFF again); confirm the non-Debug contract test passes; record build and simulator evidence separately and the missing iOS Release runtime on device as an accepted risk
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

### Host verification (tasks 4.1, 4.6, 4.7, agent container, 2026-12-22)

- 4.6: `flutter analyze --no-pub` reports no issues and strict OpenSpec validation passes. The full autonomous suite runs in PR CI on every push.
- 4.1: 21 mutations, each applied alone and restored, each failing the expected check:
  - `sentry_configuration_test.dart`: session and error Replay `1`; `sendDefaultPii`, `attachScreenshot` and `attachViewHierarchy` enabled; removed `beforeSend`; `traceLifecycle` `static`; Replay `debug ? 0 : 1`; `debug: true`, `debug: false` or no `debug` forwarded by `configureProductionSentry`; a later `if (!debug)` assignment;
  - `sdk_boundary_test.dart`: Replay `kDebugMode ? 0 : 1`; `attachScreenshot = kReleaseMode`; production init removed; second (aliased) init; init configuring another object; `initializeSentry` called outside the callback or used from another file; protected override in native acceptance;
  - `bootstrap_test.dart`: telemetry initialized regardless of consent.
- Mutations that survive by decision (accepted risks in design): changed or extended `debug` defaults, interpolated build-mode reads, an initializer no longer passed to the bootstrap, a missing native acceptance init.
- 4.7: after the deltas, the only stale change references in the three canonical specs are inside the replaced native reporting requirement. The new configuration requirement overlaps the console-interception requirement on `enablePrintBreadcrumbs` without contradicting it.

### Android Debug build and merged manifest (tasks 3.1, 3.6, 4.3, PR #77)

- The job first ran on every push to this PR: 19 of 21 completed runs passed, in about 3 minutes. The two failures were dependency downloads, Maven Central answering `429 Too Many Requests` and, on `a5b9715`, `androidx.test:runner:1.2+` unresolved with the Gradle cache restored; both later runs succeeded. The owner then chose a path-filtered, non-required workflow (see design).
- Every Debug merged manifest lists only `SentryPerformanceProvider` and `SentryNdkPreloadProvider`, with no profiling metadata. The workflow repeats the check when it runs; the Release manifest is not covered.
- The manifest step was exercised on fixtures, including profiling metadata only in the second of two manifests, which fails.

### iOS (tasks 3.5, 4.3, 4.5)

- No Apple device is available, so the owner approved simulator acceptance plus unsigned builds, with the iOS Release runtime on a physical device recorded as an accepted risk (see design).
- 2026-12-21, run on `127b2a6`, `macos-26`, Xcode 26.6, Flutter 3.47.5: Profile and Release builds passed; the Release `Info.plist` check found no Sentry or profiling keys; `prepare` and `disabled` passed with `starts=0`, `requests=0`; `active` passed with `starts=1`, `requests=4`, `envelopes=4`.
- 2026-12-21, run on `9f49e16` (only `tasks.md` differs): inconclusive. `prepare` passed; `active` logged nothing for about 35 minutes after its Xcode build and the run was cancelled. Cause unknown.
- 2026-12-22, run on `a5b9715`: not executed. Two attempts were cancelled after 15 minutes in the queue without a macOS runner (GitHub capacity). This commit only drops a redundant assertion from the native test; `lib/`, `ios/` and `android/` are unchanged since `127b2a6`. The owner deferred the iOS run to a manual dispatch after merge.
- 2026-12-23, manual run [51435777606](https://github.com/xmattjus/moliseis/actions/runs/51435777606) on `main` at `b6da2ea` (merge of PR #77), one attempt: Profile and Release builds passed; the Release `Info.plist` check found no Sentry or profiling keys; the simplified native test passed in three processes (`starts / requests / envelopes`): `prepare` `0 / 0 / 0`, `active` `1 / 4 / 4`, `disabled` `0 / 0 / 0`. The `active` stall seen on `9f49e16` did not recur; its cause remains unknown.
- Not observed: an iOS Release (AOT) launch on a physical device, and the event in the real Sentry project.

### Android Kotlin mutation (task 4.2, 2026-12-21)

- Tested PR #77 HEAD `127b2a6f837ae7f572e9e63067b1c69415ddebc0` with locked dependencies, Flutter 3.47.5 / Dart 3.13.4, Java 21.0.11 (JetBrains Runtime), Android SDK platform/build-tools 36.1.0; CI uses Java 17.
- Local `flutter build apk --debug --no-pub`: original passed (61.2 s); temporarily assigning a `String` to an `Int` in production `MainActivity.kt:8:43` failed `:app:compileDebugKotlin` with `Initializer type mismatch: expected 'Int', actual 'String'` (exit 1); restoring the original passed (4.7 s).
- Actual GitHub Actions [Android Debug build](https://github.com/xmattjus/moliseis/actions/runs/50899220751/job/157115067409) on temporary draft PR #80, mutant `84d06757`: locked dependencies and setup succeeded; the APK build failed on the identical Kotlin diagnostic and Gradle task. The merged-manifest step was skipped. PR #80 was closed and its remote branch deleted; PR #77 did not contain the mutant.

### Android native acceptance (task 4.4, 2026-12-21)

- Same HEAD and local tools as 4.2; existing Pixel 10 Pro AVD (`emulator-5554`, reported model `sdk_gphone16k_arm64`, Android 17 / API 37, arm64, Emulator 37.2.13.0). Debug integration test with CronetClient, one installation and a temporary Android user to isolate existing user data. The test uses only a synthetic DSN, local loopback services and synthetic data; `--no-uninstall`, separate processes, no storage reset between phases. The first active attempt timed out when the screen went to sleep; it was rerun with the display awake, without changing the test.
- Original and final sequences both passed all assertions. Each cell below records `pid / starts / requests / envelopes`.

| Phase | Original | Final after all mutations |
| --- | --- | --- |
| `prepare` | `12639 / 0 / 0 / 0` | `20016 / 0 / 0 / 0` |
| `active` | `13174 / 1 / 3 / 3` | `20473 / 1 / 4 / 4` |
| `disabled` | `13851 / 0 / 0 / 0` | `21119 / 0 / 0 / 0` |

- Both active runs observed the automatic `ConcurrentModificationError` with `FlutterError` mechanism in its causal window and the explicit `StateError` with its returned `event_id` before revocation. Every counted request was read; no private synthetic text or Replay item arrived. Opt-out persisted before close, no event timestamp was after close settlement, the explicit post-close capture returned the empty ID, the HTTP/Supabase/weather/image and interaction checks passed, and re-opt-in did not initialize the SDK again in that process. The OFF phases initialized no SDK and sent no loopback telemetry after the synthetic probes; prepare persisted ON for the next process and active left OFF for disabled.
- Three independent mutants compiled and ran after an original prepare (all prepare phases silent). All failed the unchanged `automatic and explicit positive controls must arrive` assertion after the bounded wait:
  - A: suppress only the automatic pre-revocation trigger; automatic absent, exact explicit ID observed.
  - B: wrap the existing native envelope transport and suppress the first synthetic `StateError` envelope before the native bridge, returning its original ID; automatic observed, exact explicit ID absent. An initial attempt to suppress via the Dart HTTP client did not affect the native transport and was discarded, not counted.
  - C: same suppression plus an unrelated `StateError` capture; automatic observed and the different unrelated ID arrived in the observation window, but the expected explicit ID was absent and the assertion failed.
- The temporary Android user was removed after restoring the original installed APK (matching SHA-256); the Owner installation timestamp and recorded data-directory sizes were unchanged.
- Final host verification: `flutter analyze --no-pub` found no issues, targeted bootstrap, configuration, consent, logger, SDK-boundary, Supabase and logging-flag tests passed (157 tests), and strict OpenSpec validation passed.
- All mutations restored, and the final original sequence above passed in three distinct PIDs. Evidence is Android emulator Debug runtime only: physical hardware, Release/AOT runtime, a real Sentry project, independently acquired native events/caches and other endpoints remain outside this observation.

### Android native acceptance after the test simplification (2026-12-22)

- Run by a local agent on the owner's machine and reported by the owner, on `a5b9715`: macOS 27.2.1 (arm64), Flutter 3.47.5, Dart 3.13.4, Java 21.0.11; Pixel 10 Pro AVD (read-only instance), Android 17 / API 37, arm64, Debug, `CronetClient`. One attempt, no source change.
- All three phases passed in distinct processes on one installation (`pid / starts / requests / envelopes`): `prepare` `4699 / 0 / 0 / 0`, `active` `5212 / 1 / 3 / 3`, `disabled` `5846 / 0 / 0 / 0`.
- The table above refers to the previous version of the test.

### Required checks (task 3.4)

- 2026-12-18: the owner added `Android Debug build` to the `main` ruleset after its first green run on this PR; the rules API listed the four checks.
- 2026-12-19: PR #78, based on `main` without the job, never ran it and stayed blocked on the pending required check. The owner removed it; the rules API again lists only `Autonomous Flutter tests`, `Flutter analyze` and `Autonomous Deno tests`, and PR #78 became mergeable. Lesson: require a new job only after its workflow is on `main`.
- 2026-12-23: the Android build became path-filtered, so it is not re-added. The rules API lists only the same three checks.
