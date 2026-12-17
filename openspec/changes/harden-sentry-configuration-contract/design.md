# Design

## Context

Production configures Sentry inline in `lib/main.dart` (`SentryFlutter.init` options lambda). `integration_test/sentry_consent_native_test.dart` builds a separate lambda without `beforeSend`, print breadcrumbs or tracing settings, and relies on the raw exception message `synthetic-pre-revocation` reaching the loopback envelope. `AppLogger.beforeSend` replaces automatic exception values with `SDK error`, so the test cannot simply adopt production options without changing its markers. `sdk_boundary_test.dart` checks `main.dart` with regex only. Bootstrap OFF behavior is already covered by `test/config/bootstrap_test.dart`. CI runs every `test/**_test.dart` file except `test/integration/` on each PR, but there is no Android build in PR CI. No Android SDK or device is available in the agent container.

## Goals / Non-Goals

**Goals:** one configuration source; contract tests on real `SentryFlutterOptions`; source checks that stop alternative inits and protected overrides; Android Debug build on PRs.

**Non-Goals:** new manager/service/interface, snapshot of all SDK options, custom lint, permanent mutation framework, CI emulators, changes to the Kotlin latch or consent semantics.

## Decisions

- **`configureSentryOptions(options, {dsn, environment, httpClient, debug})` in `lib/config/sentry_configuration.dart`.** A plain function keeps `main.dart` readable and lets tests apply it to `SentryFlutterOptions()` directly. Technical inputs are parameters; privacy values are not. Alternative (a constant options object) rejected: SDK options are mutable and constructed by `SentryFlutter.init`.
- **Contract test expectations are literals for every protected option** listed under the architecture test below: Replay rates `0`, `sendDefaultPii`, `enablePrintBreadcrumbs`, `attachScreenshot` and `attachViewHierarchy` `false`, `beforeSendTransaction` and `tracesSampler` unset, profiling unset or `0`, tracing `0.4`/`0`. The architecture test only restricts where protected options are assigned, so a weakened value inside the configuration file must fail here. In addition, the `beforeSend` check runs a synthetic `StateError` event through the installed callback and asserts its message is gone, so a test cannot pass by reading production constants.
- **Architecture test**: exactly one `SentryFlutter.init`/`Sentry.init` in `lib/` (in `main.dart`) whose options callback is `configureSentryOptions`; protected option assignments (`replay.*`, `sendDefaultPii`, `beforeSend`, `beforeSendTransaction`, `enablePrintBreadcrumbs`, `tracesSampleRate`, `tracesSampler`, `profilesSampleRate`, `attachScreenshot`, `attachViewHierarchy`) allowed only in the configuration file across `lib/` and `integration_test/`; every init in `integration_test/` must call `configureSentryOptions`. Reuses `maskDartCode` and the existing source-scan style; the old `main.dart` Replay regex test is replaced by these checks plus the contract test.
- **Native test markers**: positive control waits for an event envelope after the synthetic pre-revocation error; the negative control records the event envelope count after `close` and asserts no event envelope arrives for the post-revocation error/message. This keeps the acceptance meaning while using production `beforeSend`.
- **CI**: add an `android-debug-build` job (`flutter build apk --debug`, Java 17) to `pull-request.yml`, running in parallel with analyze and tests. The job always starts but builds only when the PR diff against its base touches `android/**`, `pubspec.yaml`, `pubspec.lock`, `lib/main.dart`, `lib/config/sentry_configuration.dart`, `lib/config/android_diagnostics_consent.dart` or `.github/workflows/pull-request.yml`; otherwise it succeeds in seconds. The check is an in-job `git diff` rather than a workflow `paths:` filter, because a required check whose workflow is skipped stays pending and blocks merge. Existing `cancel-in-progress` concurrency keeps only the latest commit's build. Alternatives rejected: a build on every commit (slow feedback on unrelated PRs; minutes are free on this public repository but wall time is not), and a manual or label-triggered build (cannot be a reliable required check). Making `analyze`, `test` and the Android job required checks is a branch protection setting the owner applies; it is documented, not automated.
- **Merged manifest**: inspected from the Debug build output (`build/app/intermediates/merged_manifest/...`) for `SentryPerformanceProvider` and other Sentry components; automate only after the result is known.

## Risks / Trade-offs

- [Source checks are not a parser] → keep them proportional, covered by fixture tests, and backed by the contract test on real options.
- [Native acceptance cannot run in the agent container] → tasks keep native, manifest and iOS evidence as explicit owner-run steps; the PR states what was host-verified only.
- [Android build adds wall time] → build only for native, SDK-version or bootstrap changes; Debug APK only, with Gradle cache from setup-java.
- [Path list misses a native-affecting file] → the list lives next to the build step and changes to the workflow itself trigger a build; extend it when a new native or bootstrap file appears.
