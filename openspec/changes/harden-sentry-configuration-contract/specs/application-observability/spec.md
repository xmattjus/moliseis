# Spec Delta

## ADDED Requirements

### Requirement: Telemetry privacy configuration has one verified definition

Every Sentry SDK initialization in the application and in its native acceptance tests SHALL apply one shared privacy configuration. Acceptance runs MAY replace only technical values such as DSN, environment and transport. A change that weakens a protected option, adds another initialization path or bypasses the shared configuration SHALL fail an automatic pre-merge check, without changing consent or payload contracts.

#### Scenario: Effective options satisfy the privacy contract

- **WHEN** the shared configuration is applied to SDK options
- **THEN** session and error Replay sample rates are zero, default PII, print breadcrumbs, screenshot and view-hierarchy attachments are disabled, the application `beforeSend` sanitizer is installed and removes exception text from an automatic event, and tracing and profiling stay within the approved rates

#### Scenario: Protected option is weakened inside the shared configuration

- **WHEN** the shared configuration itself sets any protected option to a less private value
- **THEN** the contract check fails

#### Scenario: Protected option is overridden

- **WHEN** production or acceptance code assigns a protected option outside the shared configuration or initializes the SDK another way
- **THEN** the architecture check fails and names the file

#### Scenario: Acceptance uses production privacy

- **WHEN** the native consent acceptance test initializes the SDK
- **THEN** it uses the shared configuration with only technical overrides, so a production privacy regression also reaches the acceptance run

#### Scenario: Failing privacy test

- **WHEN** a privacy contract test fails
- **THEN** the expectation is changed only together with an intentional, reviewed change to the canonical spec
