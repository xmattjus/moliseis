## ADDED Requirements

### Requirement: Session Replay does not collect new recordings

The app SHALL disable both ordinary and error-triggered Session Replay on Android and iOS, including while optional Sentry diagnostics are active. An error, application opt-in or authorized engine replacement SHALL NOT enable Replay recording. Remaining diagnostics SHALL retain their privacy safeguards and contributor data SHALL remain subject to its existing access controls.

#### Scenario: Diagnostics enabled

- **WHEN** an opted-in app starts, displays a session and reports an error
- **THEN** eligible errors can be delivered without starting a session recorder, error Replay buffer or new Replay capture
- **AND** rendering and access to contribution and moderation data continue under their existing rules

#### Scenario: Historical Replay data

- **WHEN** the installed SDK or provider retains recordings acquired before the release
- **THEN** the new-capture prohibition does not establish historical deletion or prevent SDK-owned delivery of previously acquired artifacts
- **AND** release disclosures distinguish the two

## REMOVED Requirements

### Requirement: Contributor identity is selectively obscured in Replay

**Reason**

Session Replay collection is discontinued. Existing contributor data access controls continue to apply.

### Requirement: Public content and administrator context retain Replay visibility

**Reason**

The app no longer provides recordings for tourism or editorial review.

### Requirement: Private submission and diagnostic content is selectively protected

**Reason**

This requirement specifies masking for Replay capture. Other telemetry privacy and submission access contracts remain authoritative.

### Requirement: Application masking boundaries use official SDK mechanisms

**Reason**

The requirement to preserve sampling and selective masks conflicts with disabling new recording. Protections that apply to other diagnostics continue to apply.
