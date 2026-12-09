## MODIFIED Requirements

### Requirement: Startup resolves consent before telemetry initialization

The application SHALL resolve trusted persisted consent before SDK initialization or acquisition. Fresh installations and missing settings SHALL default to OFF. Forward upgrade SHALL retire the legacy ObjectBox consent property UID and read consent from one distinct new Boolean property defaulting to OFF, so legacy ON or OFF rows begin OFF without rewriting the settings row. The AppSettings entity identity, unrelated settings and cached content SHALL be preserved. Explicit opt-ins written to the new property SHALL survive later startups. Unreadable consent SHALL fail closed for telemetry independently of ordinary settings fallback. No consent revision, reset transaction or additional persistent consent store SHALL be introduced.

#### Scenario: Stored opt-out

- **WHEN** a fresh process resolves persisted consent as OFF
- **THEN** telemetry is never initialized and normal application startup proceeds without reporting integrations

#### Scenario: Stored opt-in or first installation

- **WHEN** a fresh process successfully resolves stored consent or starts with missing settings
- **THEN** trusted ON can initialize reporting before normal application work, and missing settings start OFF without SDK initialization

#### Scenario: Legacy consent property is retired on forward upgrade

- **WHEN** an upgraded build opens a genuine legacy settings row containing the old ON or OFF consent value
- **THEN** the old ObjectBox property UID is retired and the new distinct consent property defaults to OFF before any telemetry initialization, without an upgrade write
- **AND** unrelated settings, sync cursors, cached content and their relationships remain usable
- **AND** later explicit ON through the existing settings repository persists on the new property and survives a fresh-process reopen

#### Scenario: Settings cannot be read

- **WHEN** persisted settings cannot be read
- **THEN** available application fallback continues with telemetry and custom forwarding inactive
- **AND** no failed read is treated as trusted ON
- **AND** a later explicit opt-in saved successfully establishes a current durable preference for a future fresh process

#### Scenario: Local store cannot initialize

- **WHEN** database initialization fails before consent can be resolved
- **THEN** the existing setup-error fallback remains usable without telemetry

#### Scenario: Android starts a replacement Flutter engine in the same process

- **WHEN** Android replaces the Activity and its Flutter engine while the previous engine's Store is still open
- **THEN** startup obtains a usable handle to the same local database and resolves committed settings before telemetry initialization
- **AND** releasing the previous engine's handle leaves the replacement engine's handle and committed data usable

### Requirement: Committed opt-out initiates one current-session shutdown

For an explicit opt-out, consent persistence SHALL precede terminal revocation and SDK shutdown. An Android opt-out in an eligible process SHALL confirm a hold on new forwarding and SDK initialization admissions before the preference write. Committed opt-out SHALL deny new application forwarding in every live or later engine of that process and initiate one application-owned shutdown for the active SDK work. Disable success SHALL require applicable observations covering all admitted SDK work that can still initialize or requires shutdown, within a bounded observation period. Repeat reconciliation SHALL share the applicable close without overlapping native shutdown. The application SHALL use public `Sentry.close` without native customization and stop new application forwarding. Successful shutdown observation SHALL mean settlement of that supported SDK operation, not independent proof of inaccessible native internal state. SDK draining of previously acquired telemetry is permitted; zero traffic immediately after the tap SHALL NOT be promised.

#### Scenario: Active SDK receives opt-out
- **WHEN** opt-out persists and remains the currently committed preference at reconciliation
- **THEN** custom forwarding stops, SDK shutdown starts, and disable success waits for shutdown settlement
- **AND** the switch's optimistic value alone does not establish observed SDK shutdown

#### Scenario: Opt-out commits after a live engine passes its startup check

- **GIVEN** two Android engines overlap and one has passed its last startup authorization check
- **WHEN** the other engine commits opt-out while the first is still setting up or running
- **THEN** no new application breadcrumb or report is admitted in either engine, even while local revocation notification is pending
- **AND** finishing application setup or saving ON cannot restore forwarding in that process

#### Scenario: Hold confirmation is unavailable before the OFF write

- **WHEN** an eligible Android opt-out cannot confirm its hold within the bounded request deadline
- **THEN** the operation makes no preference write, preserves the committed preference and returns a retryable failure
- **AND** the requester fails closed for forwarding while its authorization is uncertain, and any installed hold continues to deny admissions process-wide until safely reconciled

#### Scenario: Replacement encounters an unmatched hold

- **GIVEN** a hold was installed, the opt-out timed out before writing OFF, and its engine detached
- **WHEN** a replacement engine in the same OS process cannot safely match the hold to a confirmed non-write or rollback
- **THEN** the hold continues to deny forwarding and new initialization without changing the saved preference or disrupting app networking or local Debug diagnostics
- **AND** a later OFF attempt can write only after independently confirming protection within its deadline and cannot release the older unmatched hold on failure
- **AND** a late reply cannot start the abandoned write, clear another hold or grant authorization
- **AND** a fresh OS process has no inherited hold and evaluates trusted stored consent normally

#### Scenario: Already inactive process
- **WHEN** opt-out persists while telemetry was never initialized or has already shut down successfully
- **THEN** reporting remains inactive without redundant SDK initialization or shutdown

#### Scenario: Pre-revocation buffer
- **WHEN** shutdown drains telemetry acquired before effective revocation
- **THEN** that delivery is distinguished from new acquisition after effective revocation and does not by itself fail acceptance

### Requirement: Opt-in is deferred until a fresh process

Runtime opt-in SHALL persist the preference without granting new telemetry authorization to the current process. Android engine replacement SHALL honor the original process authorization, current trusted persisted consent and any revocation before publishing active reporting or enabling forwarding. A process denied at startup or retired after shutdown begins SHALL stay ineligible. Navigation, resume and hot reload SHALL NOT count as a fresh process start. Opt-in alone SHALL NOT shut down an already active process.

#### Scenario: Enable from an opted-out process

- **WHEN** an inactive process saves ON
- **THEN** no telemetry starts in that process and a genuinely fresh process may initialize after reading that trusted ON
- **AND** an Android engine replacement in the same process reads saved ON without initializing telemetry or enabling forwarding

#### Scenario: Authorized Android process replaces its engine

- **WHEN** a process authorized at startup replaces its Flutter engine while consent remains trustworthy and ON and shutdown has not begun
- **THEN** the replacement restores effective Dart and native reporting through supported SDK integration, including after the previous engine detaches
- **AND** authorized reporting and subsequent opt-out remain usable

#### Scenario: Opt-out commits during authorized replacement initialization

- **GIVEN** a previously authorized Android process has a replacement engine initializing from trusted ON while the previous engine is retiring
- **WHEN** opt-out commits before the replacement finishes initialization
- **THEN** completion keeps application forwarding disabled and does not publish an active reporting state
- **AND** initialized SDK work is reconciled through the supported shutdown path, with success requiring an applicable close observation under the existing bounded shutdown contract

#### Scenario: Enable races shutdown

- **WHEN** enabled consent commits after valid shutdown has begun
- **THEN** shutdown continues and reporting remains ineligible for the rest of the process, including Android replacement
- **AND** the latest saved preference governs the next fresh start

### Requirement: Shutdown uncertainty does not undo persisted consent

Shutdown observation SHALL be bounded. A detected failure, timeout or unconfirmed shutdown SHALL retain saved opt-out and disabled custom forwarding, without claiming disable success or reverting persistence. Repeated callers SHALL share the original SDK close Future rather than interpret a later no-op close as proof of completion. Late settlement SHALL NOT replay UI feedback. Android replacement SHALL NOT convert an outstanding or lost observation into confirmed shutdown.

#### Scenario: Earlier close settles while replacement work remains unresolved

- **WHEN** the retiring engine’s close settles after committed OFF and admitted replacement SDK work is still pending or outside that close
- **THEN** the originating Settings operation cannot report disable success from the earlier close
- **AND** unresolved or lost shutdown observations at the deadline yield shutdown unconfirmed

#### Scenario: Retirement acknowledgement is unavailable after OFF commits

- **WHEN** Android opt-out commits OFF under a confirmed hold but terminal revocation is not acknowledged within the bounded observation
- **THEN** OFF remains saved, the hold keeps forwarding and new initialization denied, and applicable public shutdown proceeds without waiting for that acknowledgement
- **AND** the operation returns shutdown unconfirmed when retirement or applicable shutdown cannot be confirmed by the deadline
- **AND** late replies and subsequent ON cannot reopen process eligibility

#### Scenario: Shutdown rejects or times out
- **WHEN** opt-out saved successfully but shutdown rejects with an `Exception` or exceeds its observation deadline
- **THEN** the operation reports saved preference with shutdown unconfirmed, the switch remains off and the user can continue using the application

#### Scenario: Shutdown rejects with an unexpected raw Error
- **WHEN** opt-out saved successfully but shutdown rejects with an unexpected raw `Error`
- **THEN** the error SHALL retain unexpected command-error reporting rather than being normalized into `shutdownUnconfirmed`
- **AND** when committed opt-out and unconfirmed shutdown remain current, eligible Settings feedback SHALL still distinguish the saved preference from the unconfirmed observed SDK shutdown through its existing fallback

#### Scenario: Repeated close while the first is pending
- **WHEN** another reconciliation observes opt-out during pending shutdown
- **THEN** no overlapping shutdown starts and the second caller cannot report success merely because a separate close call would return immediately or a replacement isolate has no observation of the original close

#### Scenario: Late settlement after timeout
- **WHEN** a timed-out shutdown later settles
- **THEN** application lifecycle state can reconcile without reviving the timed-out caller's notification or re-enabling telemetry

### Requirement: Settings feedback distinguishes preference and effective state

Enable feedback and persistent Settings status SHALL describe activation at the next full process start when reporting is deferred. Enable and disable success SHALL use the existing Snackbar component with identical styling and eligibility rules. Feedback SHALL belong to the caller's admitted operation and still-current mounted owner and committed intent. Persistence failure SHALL restore presentation from committed preference; shutdown uncertainty SHALL instead retain saved opt-out and show error feedback. Unexpected failures SHALL retain existing reporting semantics.

#### Scenario: Enable succeeds
- **WHEN** the current admitted opt-in persists successfully
- **THEN** one success Snackbar says "La segnalazione degli errori sarà attivata al prossimo avvio completo dell’app."

#### Scenario: Disable succeeds
- **WHEN** the current admitted opt-out persists and required shutdown settles successfully through the supported SDK close observation
- **THEN** one success Snackbar says "La segnalazione di nuovi errori è stata disattivata."

#### Scenario: Persistence fails
- **WHEN** either preference write returns an expected persistence failure
- **THEN** committed consent is retained, no shutdown starts and reporting continues under the prior eligibility once any hold for the confirmed failed write is released
- **AND** optimistic presentation is restored and an eligible current caller receives error feedback without a success Snackbar

#### Scenario: Preference saved but shutdown unconfirmed
- **WHEN** opt-out persists but shutdown cannot be confirmed within the bounded observation
- **THEN** an eligible current caller receives a Snackbar explaining that the preference was saved, current shutdown was not confirmed and opt-out applies at the next full app start
- **AND** the saved preference is not rolled back or represented as a persistence failure

#### Scenario: Superseded or revoked feedback owner
- **WHEN** a caller is disposed, unmounted, replaced, refused admission or superseded before feedback authorization
- **THEN** it displays no stale success or error Snackbar while application-owned consent reconciliation remains eligible

### Requirement: Consent acceptance follows supported SDK lifecycle boundaries

Acceptance SHALL verify the forward-only consent property replacement and deferred opt-in alongside bounded public SDK shutdown observation and independent application networking. Acceptance SHALL distinguish saved preference, application forwarding, observable close settlement and unverified native internal state. Android acceptance SHALL use observed process and engine identity for real replacement transitions.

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
- **AND** a replacement without an owned shutdown observation does not report success
