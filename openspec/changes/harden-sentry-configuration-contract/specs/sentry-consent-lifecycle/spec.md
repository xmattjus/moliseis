# Spec Delta

## MODIFIED Requirements

### Requirement: Consent acceptance follows supported SDK lifecycle boundaries

Acceptance SHALL verify the forward-only consent property replacement and deferred opt-in alongside bounded public SDK shutdown observation and independent application networking. Acceptance SHALL distinguish saved preference, application forwarding, process-latch decisions, observable close settlement and unverified native internal state. Android acceptance SHALL use observed process and engine identity for real replacement transitions, one bounded observation per scenario.

#### Scenario: Startup consent controls initialization

- **WHEN** a fresh process reads stored opt-out or unreadable consent
- **THEN** telemetry is not initialized and application networking remains usable
- **AND** fresh and upgraded settings default to OFF and later opt-in uses the existing consent store
- **AND** Debug-only Talker diagnostics and explicit developer export remain consent-independent; Profile and Release provide no Talker capabilities

#### Scenario: Runtime opt-out is observed

- **WHEN** opt-out persists while the SDK is active
- **THEN** custom forwarding stops and callers share bounded observation of the public SDK close operation
- **AND** previously acquired buffered delivery is distinguished from new work; immediate zero traffic and independently verified native shutdown are not promised
- **AND** a rejection or timeout retains saved opt-out and unconfirmed-shutdown feedback
- **AND** an interrupted close that cannot be observed is recorded as inconclusive residual risk, not as success

#### Scenario: Acceptance identifies specific events under production sanitization

- **GIVEN** native acceptance initializes the SDK with the production privacy configuration, overriding only technical values
- **WHEN** it raises a synthetic error before revocation and another after revocation while the production `beforeSend` removes exception text
- **THEN** each synthetic event is identified by non-sensitive technical information that survives sanitization, without changing the sanitizer for the test
- **AND** the pre-revocation event is delivered, the post-revocation event is absent, and the private synthetic text is absent from every payload
- **AND** unrelated or previously acquired events cannot satisfy or fail either check, while an event that cannot be classified against the revocation instants fails the post-revocation check instead of passing it

#### Scenario: Acceptance launched with persisted consent OFF stays silent

- **GIVEN** native acceptance launches a process with persisted consent OFF
- **WHEN** it raises an automatic and an explicit synthetic report and observes the isolated transport for a bounded window
- **THEN** the explicit capture is not accepted and no request reaches the isolated transport's Sentry endpoint, whatever its content, otherwise the acceptance fails
- **AND** acquisition that is not observable on that transport, such as native caching or another endpoint, is not claimed as verified
