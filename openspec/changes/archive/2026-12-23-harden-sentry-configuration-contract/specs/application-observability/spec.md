# Spec Delta

## ADDED Requirements

### Requirement: Telemetry privacy configuration has one verified definition

Production Sentry SDK initialization and native consent acceptance SHALL apply one shared privacy configuration. Acceptance MAY replace only technical values (DSN, environment, transport); production SHALL use the actual build mode and initialize the SDK only through the consent-gated bootstrap. Representative accidental regressions, such as weakening a protected option, adding another production initialization path or bypassing the shared configuration, SHALL fail a pre-merge check.

#### Scenario: Effective options satisfy the privacy contract

- **WHEN** the production configuration is applied to SDK options with the Debug and with the non-Debug build-mode value
- **THEN** session and error Replay sample rates are zero, default PII, print breadcrumbs, screenshot and view-hierarchy attachments are disabled, the application `beforeSend` sanitizer itself is installed and returns an automatic event with its technical identity but without exception text, the trace lifecycle is streaming, and the tracing sample rate is `0` in Debug and `0.4` otherwise
- **AND** this host check verifies the non-Debug configuration logic, not a Release or AOT build

#### Scenario: Protected option is weakened inside the shared configuration

- **WHEN** the shared configuration itself sets any protected option to a less private value or a different trace lifecycle
- **THEN** the contract check fails

#### Scenario: Protected option is overridden or bypassed

- **WHEN** production or native acceptance code accidentally assigns a protected option outside the shared configuration, passes a fixed build mode from the production callback to the shared configuration, reads the build mode directly in the shared configuration, initializes the SDK another way, or calls the production initializer outside the consent-gated bootstrap
- **THEN** an automatic pre-merge check fails in representative cases: the contract check when the production configuration itself changes, otherwise the source regression check, which names the file
- **AND** the check is described as covering representative accidental regressions, not as a complete static proof; deliberate workarounds of the checks, and changes that affect only telemetry volume or labels (such as a changed `debug` parameter default, a `debug` override in native acceptance, or an initializer that is no longer called), are left to review

#### Scenario: Specialized host tests keep isolated options

- **WHEN** a host test needs SDK options that differ from production to exercise a single mechanism or a negative control
- **THEN** it may build its own options, and it is not evidence of production configuration

#### Scenario: Failing privacy test

- **WHEN** a change makes a privacy contract test fail
- **THEN** the required behavior is altered or weakened only together with an intentional, reviewed change to the canonical spec
- **AND** a test correction that restores conformance to the spec, or moves an assertion to equivalent coverage, does not require a spec change

## MODIFIED Requirements

### Requirement: Native reporting retains the official SDK boundary

The application SHALL retain official native SDK integration and public lifecycle APIs without SDK forks, private hooks, custom native sanitization or replacement reporting/recovery/transport. Dart event filtering SHALL NOT be claimed to sanitize independently transmitted native events. Accepted SDK limitations SHALL remain accurately disclosed; native verification SHALL NOT add custom native mitigation.

#### Scenario: Native event bypasses the Dart hook

- **WHEN** a native-origin event follows an SDK path that does not invoke Dart `beforeSend`
- **THEN** reporting remains SDK-owned and is not described as sanitized or verified by the Dart projection
- **AND** no custom native reporting pipeline is introduced as part of privacy verification or mitigation

#### Scenario: Native integration is re-verified after SDK or native changes

- **WHEN** the Sentry SDK version, native Android or iOS configuration, or telemetry bootstrap changes
- **THEN** each affected platform is re-verified: both for an SDK or bootstrap change, only the changed platform for a native configuration change
- **AND** on Android the merged manifest and native OFF/ON acceptance are re-verified on real builds; on iOS the Profile and Release builds succeed, the Release `Info.plist` is inspected, and native acceptance runs on a simulator in separate processes with persisted consent OFF and then persisted consent ON
- **AND** native configuration declares no Sentry profiling: the Debug merged Android manifest has no Sentry profiling metadata, whatever its value, which the Android build workflow checks on pull requests that change Android or dependency files; the Release `Info.plist` has no Sentry or profiling keys; neither check is claimed for another build type, and absence of these declarations is not claimed as proof that profiling is disabled at runtime
- **AND** build success, host test results, simulator and on-device runtime observations are recorded separately
- **AND** an iOS Release launch on a physical device is recorded when a device is available, otherwise its absence is recorded as an accepted risk
