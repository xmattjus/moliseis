## MODIFIED Requirements

### Requirement: Startup resolves consent before telemetry initialization

The application SHALL resolve existing local consent before initializing telemetry. Missing settings SHALL retain the first-install default. An unreadable preference SHALL leave telemetry inactive independently of ordinary settings fallback. No duplicate persistent consent store SHALL be introduced.

#### Scenario: Stored opt-out
- **WHEN** a fresh process reads stored consent as disabled
- **THEN** telemetry is never initialized and normal application startup proceeds without reporting integrations

#### Scenario: Stored opt-in or first installation
- **WHEN** local settings load successfully with consent enabled, including the existing default for a missing row
- **THEN** telemetry initializes once before normal application work and the reporting-enabled root is mounted

#### Scenario: Settings cannot be read
- **WHEN** local settings return a read failure
- **THEN** ordinary settings defaults remain available but telemetry and custom forwarding remain inactive for that process
- **AND** a later successful opt-in only schedules activation for the next process start

#### Scenario: Local store cannot initialize
- **WHEN** local database initialization fails before consent can be resolved
- **THEN** the existing setup-error fallback remains usable and no telemetry initializes to report that failure

#### Scenario: Android starts a replacement Flutter engine in the same process
- **WHEN** Android replaces the Activity and its Flutter engine while the previous engine's Store is still open
- **THEN** startup obtains a usable handle to the same local database and reads committed settings before telemetry initialization
- **AND** releasing the previous engine's handle leaves the replacement engine's handle and committed data usable
