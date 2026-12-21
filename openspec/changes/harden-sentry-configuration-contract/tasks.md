# Tasks

## 1. Shared configuration and contract tests

- [x] 1.1 Record the baseline (Flutter/Dart and Sentry versions, current init sites, consumers of `productionSentryPrivacyConfigured`, CI jobs, `main` ruleset required checks) in this file and verify it against the checkout and the rules API
- [x] 1.2 Add `lib/config/sentry_configuration.dart` with every protected option, including `traceLifecycle`, the production callback `configureProductionSentry` and the only production init `initializeSentry`, passed from `lib/main.dart` as `initializeTelemetry`; verify `flutter analyze` passes
- [x] 1.3 Add `test/config/sentry_configuration_test.dart` with a literal expectation for every protected option in Debug (by executing `configureProductionSentry`) and non-Debug mode, an identity check that the installed `beforeSend` is `AppLogger.beforeSend`, and a functional check that the returned event is not null, keeps type `StateError` and no longer contains the private message; verify it passes
- [x] 1.4 Move the Sentry configuration assertion out of `test/utils/logging/supabase_reporting_test.dart`, keep its `SentrySupabaseClient(enableErrors: false)` check, and remove `productionSentryPrivacyConfigured` with its fixture test; verify no consumer remains and both test files pass
- [x] 1.5 Switch `integration_test/sentry_consent_native_test.dart` to the shared configuration with only DSN, environment and transport overrides, replace message markers with correlated checks (automatic positive control through the existing `FlutterError.onError!` trigger with a dedicated allowlisted type, `FlutterError` mechanism and trigger-bounded timestamp window; explicit positive control by the `event_id` of a pre-revocation `StateError` capture; no event after close settlement; private-text absence) within a bounded window, and extend the `FlutterError.onError` filter to the new synthetic marker; verify `flutter analyze` passes

## 2. Source regression check

- [x] 2.1 Extend `test/support/sdk_boundary_source.dart` and `sdk_boundary_test.dart` with the three structural rules (exactly one production init through `configureProductionSentry` in the configuration file, `initializeSentry` only as `initializeTelemetry` in `main.dart`, acceptance inits as an arrow to `configureSentryOptions(options, ...)` without `debug:`), with fixtures for each bypass; verify the suite passes on the current tree and each fixture fails as expected

- [x] 2.2 Remediation of the adversarial review (R01, R02) and CodeRabbit: make `debug` the configuration's only build-mode input and run `configureProductionSentry` in both contract cases; add the source rules for build-mode reads in the configuration file and for exactly one `initializeTelemetry: initializeSentry` in `main.dart`, with rejecting and accepting fixtures
- [x] 2.3 Remediation (R03, R04): move envelope decoding and verdicts to `test/support/sentry_envelopes.dart` with host fixtures; fail post-revocation on unclassifiable items; add probe-specific post-revocation checks; remove the test's own `Sentry.close()` before observation; assert silence in the consent OFF phases; verify on the iOS simulator

- [x] 2.4 Remediation of the second adversarial review (R06–R08): require `bool debug = kDebugMode` in both configuration functions and test the default production call; count Sentry requests before decoding and use the count for the OFF phases; require exactly one init in the native acceptance file; fixtures for each

- [x] 2.5 Simplify under the risk model in design: keep the shared configuration, the two-mode contract test and a minimal source guard (single production init, consent-gated initializer, acceptance through `configureSentryOptions`, direct build-mode reads in the configuration); remove the rules and fixtures for deliberate workarounds and telemetry-only regressions, the default-call contract case, and the shared envelope helper with its host fixtures; keep the native checks inline (supersedes parts of 2.2–2.4)

## 3. CI and documentation

- [x] 3.1 Add the Android Debug build job with locked dependencies and Gradle cache to `.github/workflows/pull-request.yml`, running on every PR; verify on the PR that it succeeds and finishes before the Flutter test job
- [x] 3.2 Update `.github/CI.md` for the fourth job, its measured duration and the current required checks; verify it matches the workflow and the rules API
- [x] 3.3 Update `AGENTS.md` with pointers to the canonical specs and privacy regression tests, stating that required behavior changes only with a reviewed spec change; verify the links resolve
- [ ] 3.4 After this change is merged into `main`, owner adds the Android job to the `main` ruleset without removing the existing required checks; verify through the rules API that it is listed and that an open PR updated from `main` reports it, and record the result
- [x] 3.5 Add the manual `.github/workflows/ios-verification.yml` (iOS Profile and Release builds without signing, Release `Info.plist` check, native acceptance phases on an iOS simulator) and document it in `.github/CI.md`; verify a run succeeds
- [x] 3.6 Remediation (R05): add the merged manifest step to the Android Debug build job with an explicit profiling-metadata policy; exercise it on fixture manifests and confirm the criterion on the first CI run

## 4. Verification campaign

- [x] 4.1 Run targeted mutations and record the failing check for each: session Replay, error Replay, removed `beforeSend`, changed `traceLifecycle`, protected option weakened inside the shared configuration (for example `attachScreenshot = true`), `debug: false` inside `configureProductionSentry` (expected: contract test), a later protected assignment inside `configureProductionSentry` (expected: contract test), production init removed, second production init, production init configuring another options object, `initializeSentry` called in `main.dart` outside the `initializeTelemetry:` callback, protected override in the native acceptance test (expected: source check), `bootstrapApplication` invoking telemetry with consent OFF (expected: bootstrap test); restore and rerun all checks
- [x] 4.2 Kotlin compile-error mutation fails the Android Debug build job; record and revert
- [x] 4.3 Inspect the Android merged manifest (including `SentryPerformanceProvider` and any `io.sentry` profiling metadata) from a Debug build, and the iOS `Info.plist` from the Release build of `ios-verification.yml`, and record findings and the trigger for repeating it on SDK updates
- [x] 4.4 Run native acceptance OFF/ON phases on an Android device; confirm with an active SDK that the correlated markers are observable before relying on the negative control, that pre-revocation delivery and post-close absence are causally distinguished, that each positive control fails when its synthetic emission is dropped (the explicit one also when an unrelated `StateError` arrives in the window), and record payload observations
- [x] 4.5 Run `ios-verification.yml`: iOS Profile and Release builds succeed, and the `prepare`, `active` and `disabled` acceptance phases pass on the simulator (persisted OFF with no telemetry, ON with correlated events and revocation, OFF again); confirm the non-Debug contract test passes; record build and simulator evidence separately and the missing iOS Release runtime on device as an accepted risk
- [x] 4.6 Run `flutter analyze` and the full autonomous `flutter test` suite and record the result
- [x] 4.7 Simulate the spec sync and reread `application-observability`, `sentry-consent-lifecycle` and `session-replay-privacy` as standalone documents; verify there are no duplicated, contradictory or stale change references
- [x] 4.8 Repeat the mutation campaign with the R01–R05 counterexamples and the existing mutations; restore and rerun all checks
- [x] 4.9 Incremental mutation campaign for R06–R08 (both defaults set to `true` and `false`, request recorded only after decoding, decode failure dropped, OFF verdict ignoring requests, acceptance init removed or file missing), then rerun the earlier campaign and all checks
- [x] 4.10 Mutation campaign proportional to material privacy risks after the simplification; restore and rerun all checks

## Evidence

Summaries only; logs, mutation diffs and envelope dumps are not committed.

### Baseline (task 1.1, 2026-12-18, base `f321c9a`)

- Flutter 3.47.5, Dart 3.13.4; `sentry`, `sentry_flutter`, `sentry_supabase` 10.7.0 (pubspec.lock). The Dart SDK exposes no profiling option; `traceLifecycle` defaults to `stream`, `attachScreenshot` and `attachViewHierarchy` to `false`, `enablePrintBreadcrumbs` to `true`.
- SDK init sites: `lib/main.dart` (inside `initializeTelemetry:`) and `integration_test/sentry_consent_native_test.dart` (own options, no `beforeSend`). No other `SentryFlutter.init`/`Sentry.init` in `lib/` or `integration_test/`.
- `productionSentryPrivacyConfigured` consumers: `test/utils/logging/sdk_boundary_test.dart` and `test/utils/logging/supabase_reporting_test.dart`.
- No Sentry metadata in `android/app/src/main/AndroidManifest.xml`, `android/app/build.gradle.kts` or `ios/Runner/Info.plist`. The `sentry_flutter` plugin manifest removes `SentryInitProvider` only; `SentryPerformanceProvider` is not removed by the plugin (to inspect in 4.3).
- PR CI: `Flutter analyze`, `Autonomous Flutter tests`, `Autonomous Deno tests`; no Android build. The `main` ruleset requires exactly those three checks (rules API).

### Host verification (tasks 4.1, 4.6, 4.7, agent container)

- 2026-12-18, first version (inline production callback, regex assignment scan): analyze clean, 4250 tests passing, all ten mutations of that list caught.
- 2026-12-21, after moving the production init and callback into the configuration file and reducing the source check:
  - 4.6: `flutter analyze --no-pub` reports no issues; the autonomous suite (216 files, `TZ=Europe/Rome`, `test/integration/` excluded) passes with 4251 tests and 9 pre-declared skips.
  - 4.1, each mutation applied alone, then restored; every one fails the expected check:
    - session Replay `1`, error Replay `1`, removed `beforeSend`, `traceLifecycle` `static`, `attachScreenshot = true` in the shared configuration → `sentry_configuration_test.dart` (both build modes; removed `beforeSend` also fails the functional check);
    - `debug: false` inside `configureProductionSentry`, `attachScreenshot = true` assigned after the shared call inside `configureProductionSentry` → `sentry_configuration_test.dart` (Debug case, which executes the production callback);
    - production init removed, second production init (aliased, in `lib/utils/http_client.dart`), production init configuring a new `SentryFlutterOptions()`, `initializeSentry` called in `main.dart` outside `initializeTelemetry:`, `options..sendDefaultPii = true` passed by the native acceptance test → `sdk_boundary_test.dart`;
    - `bootstrapApplication` initializing telemetry regardless of consent → `bootstrap_test.dart` (three process-latch cases).
- 4.7: after the deltas, the only stale change references in the three canonical specs (`application-observability` lines 471 and 477, "for this change" and "a withdrawn requirement") are inside the replaced native reporting requirement. The new configuration requirement overlaps the console-interception requirement on `enablePrintBreadcrumbs` without contradicting it. Out of scope and unchanged: "the accepted limitation in design" in the automatic Dart errors requirement.

### CI (task 3.1, PR #77)

- First version, path-gated: on `d3d036b` the gate detected native-relevant files and built; the first attempt failed before compiling with Maven Central answering `429 Too Many Requests`, and the rerun succeeded. Later runs took about 3 minutes with a warm Gradle cache, against 6–8 minutes for `Autonomous Flutter tests`.
- The gate was then removed (see design): it saved no wall time and its skip path could not be observed on this PR.
- Without the gate, on `29262aca`: `Android Debug build` succeeded in 3 minutes and finished before `Autonomous Flutter tests` (6 minutes); `Flutter analyze` and `Autonomous Deno tests` also passed.

### iOS (tasks 3.5, 4.3 iOS part, 4.5, 2026-12-21)

- No Apple device is available, so the owner approved simulator acceptance plus unsigned builds, with the iOS Release runtime on a physical device recorded as an accepted risk (see design).
- `iOS verification` run on `2797467`, `macos-26`, Xcode 26.6 (17F113), Flutter 3.47.5, about 29 minutes; all steps succeeded:
  - builds: iOS Profile (53.1 MB) and Release (41.2 MB) `Runner.app` without signing;
  - Release `Info.plist`: 35 keys, none matching `sentry` or `profil` (4.3, iOS part; repeat on SDK or native iOS changes by dispatching the workflow);
  - simulator acceptance on iPhone 17 Pro (Debug, `--no-uninstall`, three processes): `prepare` passed with `starts=0`, `envelopes=0`; `active` passed with `starts=1`, `envelopes=4`, so the automatic and explicit positive controls, the post-close negative control and the private-text absence held with the native Cocoa SDK; `disabled` passed with `starts=0`, `envelopes=0`.
- The non-Debug contract test is platform-independent and passes in the host suite (task 4.6).
- Not observed: an iOS Release (AOT) launch on a physical device, and the event in the real Sentry project.

### Remediation of the adversarial review R01–R05 and CodeRabbit (tasks 2.2, 2.3, 3.6, 4.3 Android part, 4.8, 2026-12-21; partly superseded by the simplification below)

- Reproduced before the fix, each passing every check: `replay.sessionSampleRate = kDebugMode ? 0 : 1` in the shared configuration (R01), `debug: true` inside `configureProductionSentry` (CodeRabbit), `initializeTelemetry: (runner) => runner()` in `main.dart` (R02 and CodeRabbit).
- Host: `flutter analyze --no-pub` reports no issues; the autonomous suite (217 files, `TZ=Europe/Rome`) passes with 4271 tests and 9 pre-declared skips; strict OpenSpec validation passes.
- 4.8, 29 mutations, each applied alone and restored, each failing the expected check:
  - `sentry_configuration_test.dart`: session and error Replay `1`, removed `beforeSend`, `traceLifecycle` `static`, `attachScreenshot = true`, Replay `debug ? 0 : 1`, `debug: true` and `debug: false` inside `configureProductionSentry`, `debug` not forwarded, a later `if (!debug)` assignment;
  - `sdk_boundary_test.dart`: Replay `kDebugMode ? 0 : 1`, `attachScreenshot = kReleaseMode`, default `kDebugMode || kProfileMode`, production init removed, second init, init configuring another object, `initializeSentry` outside the callback, replaced bootstrap callback, protected override and `debug: false` in native acceptance;
  - `bootstrap_test.dart`: telemetry initialized regardless of consent;
  - `sentry_envelopes_test.dart`: post-close verdict ignoring missing timestamps, undecodable payloads or unreadable envelopes; probe matching ignoring its emission window; decoder skipping unreadable lines; OFF-phase verdict ignoring envelopes, ignoring an accepted capture, or not waiting its window.
  - Two first-draft mutations were invalid and replaced (one did not compile, one was equivalent to the original); invalid mutants are not counted.
- R05, merged manifest: inspected policy inputs from `sentry_flutter` 10.7.0, `sentry-android` 8.66.0 and `sentry-native-ndk` 0.17.6; the `Android Debug build` run on `5f69d7d` listed `SentryPerformanceProvider` and `SentryNdkPreloadProvider`, no `io.sentry` metadata, and passed. It read `merged_manifest/debug/outputDebugAppLinkSettings`, picked by `head -n 1`; the step now checks every Debug merged manifest, verified on fixtures (profiling only in the second of two manifests fails). Repeat trigger: every PR runs it; Release manifest not covered.
- iOS run on `5f69d7d`: builds and `Info.plist` as before; `prepare` (10 s) and `disabled` (9 s) passed including the 5-second silence window with `envelopes=0`; `active` passed with the shared verdicts and `envelopes=4`.
- Not verified: the OFF-phase and post-revocation verdicts rejecting a real delivery on a device (host fixtures and mutations only); Android native acceptance (4.4).

### Second adversarial review R06–R08 (tasks 2.4, 4.9, 2026-12-21; partly superseded by the simplification below)

- Reproduced before the fix, each passing every check: `bool debug = true` or `false` as the default of `configureProductionSentry`, `false` as the default of `configureSentryOptions` (R06). R07 (OFF verdict based on decoded items, so a header-only or undecodable body passed) and R08 (zero acceptance inits accepted) were confirmed by reading the code.
- Host: `flutter analyze --no-pub` reports no issues; the autonomous suite (217 files, `TZ=Europe/Rome`) passes with 4284 tests and 9 pre-declared skips; strict OpenSpec validation passes.
- 4.9, incremental mutations, each failing the expected check: production default `true` and `false` (`sdk_boundary_test.dart`; `false` also fails the default-call contract case), shared default `true` and `false` (`sdk_boundary_test.dart`); request recorded only after a successful decode, never recorded, decode failure dropped, OFF verdict ignoring requests (`sentry_envelopes_test.dart`, against a real loopback server); acceptance init removed and acceptance file missing (`sdk_boundary_test.dart`). One first-draft mutant was equivalent (the record still preceded reading the body) and was replaced.
- The earlier campaign was rerun on the changed code: all of its mutations still fail the expected check (the OFF verdict mutation now targets requests instead of decoded items).
- iOS run on `f9cd414`: `prepare` and `disabled` passed with `requests=0`, `envelopes=0`; `active` with `requests=4`, `envelopes=4`; builds and `Info.plist` unchanged. All PR checks passed.
- CodeRabbit on `f9cd414`: the build-mode rule ran on fully masked source, so `'${kReleaseMode ? ...}'` passed. The rule now masks comments only; a fixture and a mutation of the real configuration (interpolated `kReleaseMode` in `environment`) fail, the latter also failing the default-call contract case.

### Simplification under the risk model (tasks 2.5, 4.10, 2026-12-21)

- Reason: each review round found another workaround of the regex source guard or of the native verdicts, and each fix added rules, fixtures and mutations. The owner approved the risk model in design: automatic checks target plausible accidental privacy regressions; deliberate workarounds and telemetry-only regressions are left to review and recorded as accepted risks. Privacy requirements are unchanged.
- Kept: shared configuration and contract test in both modes; source guard for one production init through `configureProductionSentry`, `initializeSentry` only as the bootstrap callback, acceptance inits through `configureSentryOptions` without `debug:`, and `k*Mode` in the configuration only as `bool debug = kDebugMode` (strings and comments masked); native positive controls with causal correlation, post-revocation check (an event without a readable timestamp fails), explicit post-revocation capture returning the empty id, private-text and Replay checks, OFF phases failing on any request to the Sentry API path, recorded before the body is read.
- Removed as accepted risks: rules for interpolated build-mode reads, required `debug` defaults, the exact number of bootstrap callbacks and the presence or init count of the acceptance file; the default-call contract case; `test/support/sentry_envelopes.dart` and its host fixtures (the native checks are verified by running on the simulator or a device); the probe-specific post-revocation `UnsupportedError` match (covered by the after-close check).
- Host: `flutter analyze --no-pub` reports no issues; the autonomous suite (216 files, `TZ=Europe/Rome`) passes with 4252 tests and 9 pre-declared skips; strict OpenSpec validation passes.
- 4.10, 22 mutations, each failing the expected check: session and error Replay `1`, `sendDefaultPii`, `attachScreenshot` and `attachViewHierarchy` enabled, removed `beforeSend`, `traceLifecycle` `static`, Replay `debug ? 0 : 1`, `debug: true`, `debug: false`, `debug` not forwarded, a later `if (!debug)` assignment (contract test); Replay `kDebugMode ? 0 : 1`, `attachScreenshot = kReleaseMode`, init removed, second init, init configuring another object, `initializeSentry` called outside the callback or from another file, protected override and `debug: false` in native acceptance (source check); telemetry initialized regardless of consent (bootstrap test).
- Not mutated: the native verdicts, which run only on the simulator or a device.
- CI on `211a2b4`: `Flutter analyze`, `Autonomous Flutter tests`, `Autonomous Deno tests` and `Android Debug build` passed; the merged-manifest step listed only `SentryPerformanceProvider` and `SentryNdkPreloadProvider`, with no profiling metadata.
- iOS run on `211a2b4`: Profile and Release builds passed; the Release `Info.plist` has 35 keys, none matching `sentry` or `profil`. `prepare` and `disabled` passed with `requests=0` after the 5-second window; `active` passed with `requests=4`, `envelopes=4`.
- Third review, R09: the inline decoder stopped at an unreadable item header, so a multi-line item followed by a post-close event passed. Fix: an empty body or an unreadable envelope or item header (not a map, or without a string `type`) yields an event without a timestamp, which fails the post-revocation check. The ON phase also requires every recorded Sentry request to have been read. Self-check of the decoder copied into a script (not committed), 10 cases: pre-close event, non-event item and header-only envelope pass; post-close event, missing timestamp, undecodable payload, undecodable envelope header, empty body, multi-line item before a post-close event, and header without a string `type` fail. Restoring the previous `break` made 3 of these pass. The `session-replay-privacy` delta now separates the shared configuration and acceptance checks from the representative coverage of other overrides.
- Checks on `c527091`: `Flutter analyze`, `Autonomous Flutter tests` (4255 passed, 9 skips), `Autonomous Deno tests` and `Android Debug build` passed. iOS: builds and `Info.plist` as before; `prepare` and `disabled` passed with `requests=0`; `active` passed with the fail-closed decoder, `requests=4`, `envelopes=4`.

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

### Required checks (task 3.4)

- 2026-12-18: the owner added `Android Debug build` to the `main` ruleset after its first green run on this PR; the rules API listed the four checks.
- 2026-12-19: PR #78, based on `main` without the job, never ran it and stayed blocked on the pending required check. The owner removed it; the rules API again lists only `Autonomous Flutter tests`, `Flutter analyze` and `Autonomous Deno tests`, and PR #78 became mergeable. Lesson: require a new job only after its workflow is on `main`.
- Next: after merging this change, re-add the check and confirm it on an open PR updated from `main`.
