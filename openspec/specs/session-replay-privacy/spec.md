# session-replay-privacy Specification

## Purpose

Prevent Session Replay from collecting new recordings on Android and iOS, while remaining diagnostics keep their own privacy safeguards and previously acquired recordings are disclosed separately.

## Requirements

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

#### Scenario: Replay configuration regresses

- **WHEN** a change enables either the session or the error Replay sample rate in the shared production configuration, or overrides it in the native acceptance initialization
- **THEN** an automatic pre-merge check fails
- **AND** overrides elsewhere fail in representative cases, while deliberate workarounds of the automatic checks are left to review
