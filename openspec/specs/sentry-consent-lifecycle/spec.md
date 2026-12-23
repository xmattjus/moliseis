# sentry-consent-lifecycle Specification

## Purpose

Make telemetry follow durable consent without disrupting normal application networking or misrepresenting deferred activation and shutdown outcomes.

## Requirements

### Requirement: Startup resolves consent before telemetry initialization

The application SHALL resolve trusted persisted consent before SDK initialization or acquisition, and on Android SHALL also require an authorizing process-latch decision. Fresh installations and missing settings SHALL default to OFF. Forward upgrade SHALL read consent from one new Boolean property with a distinct ObjectBox UID, retiring the legacy UID. Unreadable consent SHALL fail closed for telemetry independently of ordinary settings fallback.

#### Scenario: Single consent store without migration protocol
- **WHEN** consent is read or written after the forward upgrade
- **THEN** the AppSettings entity identity, unrelated settings and cached content are preserved, explicit opt-ins on the new property survive later startups, and no consent revision, reset transaction or additional persistent consent store exists

#### Scenario: Stored opt-out

- **WHEN** a fresh process resolves persisted consent as OFF
- **THEN** telemetry is never initialized and normal application startup proceeds without reporting integrations

#### Scenario: Stored opt-in or first installation

- **WHEN** a fresh process successfully resolves stored consent or starts with missing settings
- **THEN** trusted ON can initialize reporting before normal application work, on Android only after the process latch authorizes it, and missing settings start OFF without SDK initialization

#### Scenario: Legacy consent property is retired on forward upgrade

- **WHEN** an upgraded build opens a genuine legacy settings row containing the old ON or OFF consent value
- **THEN** the old ObjectBox property UID is retired and the new distinct consent property defaults to OFF before any telemetry initialization, without an upgrade write
- **AND** unrelated settings, sync cursors, cached content and their relationships remain usable
- **AND** later explicit ON through the existing settings repository persists on the new property and survives a fresh-process reopen

#### Scenario: Settings cannot be read

- **WHEN** persisted settings cannot be read
- **THEN** available application fallback continues with telemetry and custom forwarding inactive
- **AND** no failed read is treated as trusted ON
- **AND** on Android the engine still calls `decide(false)`, so a delivered denial makes the process latch denied and a later same-process engine stays inactive even after ON is saved
- **AND** a later explicit opt-in saved successfully establishes a current durable preference for a future fresh process

#### Scenario: Local store cannot initialize

- **WHEN** database initialization fails before consent can be resolved
- **THEN** the existing setup-error fallback remains usable without telemetry

#### Scenario: Android starts a replacement Flutter engine in the same process

- **WHEN** Android replaces the Activity and its Flutter engine while the previous engine's Store is still open
- **THEN** startup obtains a usable handle to the same local database and resolves committed settings before telemetry initialization
- **AND** releasing the previous engine's handle leaves the replacement engine's handle and committed data usable

### Requirement: Unrelated settings writes preserve committed consent

An update to another setting SHALL NOT restore an older consent value through a stale full-settings snapshot. Expected persistence failure SHALL retain the previously committed consent, without imposing a global preference write queue or changing independent command admission.

#### Scenario: Theme write overlaps confirmed opt-out
- **WHEN** a theme update overlaps a successful opt-out
- **THEN** the updated theme and disabled consent both remain in persistent storage and committed repository state

#### Scenario: Unrelated update fails
- **WHEN** an unrelated settings update fails after opt-out was committed
- **THEN** disabled consent remains committed and durable

### Requirement: Telemetry shutdown preserves application networking

Telemetry SHALL own transport resources independently of application networking, including underlying fallback socket resources. Shutting down telemetry SHALL NOT close application-owned clients, cancel their requests or prevent subsequent Supabase, authentication, weather, image or other application HTTP operations.

#### Scenario: Runtime shutdown with application traffic
- **WHEN** telemetry closes while an application HTTP request is pending
- **THEN** that request is not cancelled by telemetry resource disposal and later application requests remain operational

#### Scenario: Fallback transport ownership
- **WHEN** telemetry and application networking use fallback HTTP transports
- **THEN** closing telemetry leaves the application's underlying socket client usable, even when the transports were created through the same factory

#### Scenario: Startup without telemetry
- **WHEN** startup resolves disabled or unreadable consent
- **THEN** application clients remain open and normal Supabase initialization and anonymous-session behavior remain available

### Requirement: Committed opt-out initiates one current-session shutdown

For an explicit opt-out, the existing local settings write SHALL persist OFF without depending on any Android channel or native latch state. After OFF commits, the application SHALL disable local forwarding, request best-effort Android latch retirement without awaiting it, and initiate one application-owned public `Sentry.close` for active SDK work, shared by repeat reconciliation. Revocation SHALL NOT be described as atomic across overlapping engines or native SDK operations.

#### Scenario: Close observation semantics
- **WHEN** the public close settles or drains telemetry
- **THEN** success means settlement of that supported SDK operation, not proof of inaccessible native internal state, and SDK draining of previously acquired telemetry is permitted without promising zero traffic immediately after the tap

#### Scenario: Active SDK receives opt-out
- **WHEN** opt-out persists and remains the currently committed preference at reconciliation
- **THEN** custom forwarding stops, SDK shutdown starts, and disable success waits for shutdown settlement
- **AND** the switch's optimistic value alone does not establish observed SDK shutdown

#### Scenario: Android bridge is unavailable during opt-out
- **WHEN** an Android opt-out is requested while the process-latch channel is missing, throws or does not answer
- **THEN** OFF is persisted through the existing settings write, local forwarding stops and the applicable public close starts
- **AND** the retirement failure or timeout is handled without an unhandled asynchronous error and recorded only in local diagnostics
- **AND** the operation outcome depends only on persistence and the observed public close, never on the retirement acknowledgement

#### Scenario: Overlapping engine acting on stale ON
- **GIVEN** an Android engine read trusted ON before another engine committed OFF
- **WHEN** its authorization was granted before the commit, or its `decide(true)` reaches the latch after the commit but before the best-effort `retire()` takes effect
- **THEN** it may keep its cached ON and initial eligibility, initialize or remain active, and continue automatic SDK acquisition or application forwarding after OFF was persisted until its own SDK is shut down or the engine terminates
- **AND** the latch does not observe settings commits, so revocation is not atomic across overlapping engines
- **AND** this is an accepted limitation of the minimal process latch, reassessed only if a reachable production occurrence is demonstrated

#### Scenario: Already inactive process
- **WHEN** opt-out persists while telemetry was never initialized or has already shut down successfully
- **THEN** reporting remains inactive without redundant SDK initialization or shutdown

#### Scenario: Pre-revocation buffer
- **WHEN** shutdown drains telemetry acquired before effective revocation
- **THEN** that delivery is distinguished from new acquisition after effective revocation and does not by itself fail acceptance

### Requirement: Opt-in is deferred until a fresh process

Runtime opt-in SHALL persist ON without initializing telemetry in the running Flutter engine. A later engine SHALL initialize only after reading trusted ON and, on Android, receiving authorization from a native process-memory latch. Non-Android platforms SHALL NOT call the Android channel. Navigation, resume and hot reload SHALL NOT be treated as a fresh process start. Opt-in alone SHALL NOT shut down an active process.

#### Scenario: Process latch semantics
- **WHEN** an Android engine calls `decide(storedOn)` or committed OFF calls `retire()`
- **THEN** the latch has states undecided, authorized and denied, starts undecided in each new OS process and persists no process identity
- **AND** `decide` authorizes and records authorized only when the latch is undecided or authorized and `storedOn` is true, otherwise it records denied and denies
- **AND** `retire` records denied unconditionally and idempotently, and denied never becomes authorized in that process
- **AND** a missing, failed, timed-out or unusable decision fails closed for that engine without authorizing a later engine

#### Scenario: Enable from an opted-out process
- **WHEN** an Android process whose latch recorded denied saves ON
- **THEN** no telemetry starts in the running engine or any same-process replacement engine
- **AND** a new OS process may initialize after reading that trusted ON

#### Scenario: Authorized Android process replaces its engine
- **WHEN** a process whose latch is authorized starts a replacement engine that reads trusted ON
- **THEN** the replacement initializes reporting through the ordinary supported SDK path

#### Scenario: Replacement reads OFF after retirement failed
- **WHEN** OFF committed, `retire()` did not take effect and a replacement engine reads OFF
- **THEN** `decide(false)` denies the replacement and records denied for the rest of the process

#### Scenario: Android decision is unavailable
- **WHEN** the Android channel is missing, throws, times out or returns an unusable decision during bootstrap
- **THEN** that engine does not initialize telemetry while application startup, networking and settings remain usable
- **AND** the process is not described as denied unless the native latch recorded the denial

#### Scenario: Non-Android platform
- **WHEN** iOS or another non-Android platform bootstraps
- **THEN** no Android channel call is made and trusted persisted consent governs initialization as before

#### Scenario: Enable races shutdown
- **WHEN** enabled consent commits after valid shutdown has already begun
- **THEN** that shutdown continues and the running engine stays inactive
- **AND** on Android a same-process replacement stays inactive when `retire()` or an intervening `decide(false)` recorded denied
- **AND** if neither took effect, a same-process replacement reading the newly saved ON may initialize; this is an accepted early activation under newly saved consent, not collection against the saved preference
- **AND** the latest saved preference governs a new OS process

#### Scenario: Failed initial denial followed by opt-in
- **WHEN** the first Android `decide(false)`, from stored OFF or an unreadable settings read, never reached the native latch and ON is later saved in the same process
- **THEN** a later same-process engine reading ON may receive authorization and initialize; this bounded exception to fresh-process activation is accepted under bridge failure

### Requirement: Shutdown uncertainty does not undo persisted consent

Shutdown observation SHALL be bounded. Failure, timeout or unconfirmed shutdown SHALL retain saved opt-out and disabled forwarding without claiming disable success. Repeated callers SHALL share the original close Future. Late settlement SHALL NOT replay UI feedback. Android latch retirement SHALL NOT be represented as SDK shutdown. A native SDK whose close was interrupted before native dispatch MAY remain active after detach; this residual risk SHALL remain explicit.

#### Scenario: Shutdown rejects or times out
- **WHEN** opt-out saved successfully but shutdown rejects with an `Exception` or exceeds its observation deadline
- **THEN** the operation reports saved preference with shutdown unconfirmed, the switch remains off and the user can continue using the application

#### Scenario: Shutdown rejects with an unexpected raw Error
- **WHEN** opt-out saved successfully but shutdown rejects with an unexpected raw `Error`
- **THEN** the error SHALL retain unexpected command-error reporting rather than being normalized into `shutdownUnconfirmed`
- **AND** when committed opt-out and unconfirmed shutdown remain current, eligible Settings feedback SHALL still distinguish the saved preference from the unconfirmed observed SDK shutdown through its existing fallback

#### Scenario: Repeated close while the first is pending
- **WHEN** another reconciliation observes opt-out during pending shutdown
- **THEN** no overlapping shutdown starts and the second caller cannot report success merely because a separate close call would return immediately

#### Scenario: Late settlement after timeout
- **WHEN** a timed-out shutdown later settles
- **THEN** application lifecycle state can reconcile without reviving the timed-out caller's notification or re-enabling telemetry

#### Scenario: Retirement does not prove shutdown
- **WHEN** `retire()` succeeds, fails or times out after committed OFF
- **THEN** disable success still depends only on the observed public close or the existing never-active/already-inactive case

### Requirement: Settings feedback distinguishes preference and effective state

Enable feedback and persistent Settings status SHALL say reporting starts at a later app start, not immediately, without promising that a particular user action, resume or relaunch restarts the app. Success feedback SHALL use the existing Snackbar component and eligibility rules, owned by the caller's admitted operation, still-current mounted owner and committed intent. Persistence failure SHALL restore committed presentation; shutdown uncertainty SHALL retain saved opt-out with error feedback.

#### Scenario: Enable succeeds
- **WHEN** the current admitted opt-in persists successfully
- **THEN** one success Snackbar says "La segnalazione degli errori sarà attivata a un successivo avvio dell'app."

#### Scenario: Disable succeeds
- **WHEN** the current admitted opt-out persists and required shutdown settles successfully through the supported SDK close observation
- **THEN** one success Snackbar says "La segnalazione di nuovi errori è stata disattivata."

#### Scenario: Persistence fails
- **WHEN** either preference write returns an expected persistence failure
- **THEN** committed consent is retained, no shutdown or process-latch retirement starts and reporting continues under the prior eligibility
- **AND** optimistic presentation is restored and an eligible current caller receives error feedback without a success Snackbar

#### Scenario: Preference saved but shutdown unconfirmed
- **WHEN** opt-out persists but shutdown cannot be confirmed within the bounded observation
- **THEN** an eligible current caller receives a Snackbar explaining that the preference was saved, current shutdown was not confirmed and opt-out applies from the next app start
- **AND** the saved preference is not rolled back or represented as a persistence failure

#### Scenario: Unexpected failure during a consent change
- **WHEN** a consent change fails with an unexpected error
- **THEN** existing unexpected command-error reporting semantics are retained

#### Scenario: Superseded or revoked feedback owner
- **WHEN** a caller is disposed, unmounted, replaced, refused admission or superseded before feedback authorization
- **THEN** it displays no stale success or error Snackbar while application-owned consent reconciliation remains eligible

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
- **AND** unrelated or previously acquired events cannot satisfy or fail either check, while an event without a readable timestamp fails the post-revocation check instead of passing it

#### Scenario: Acceptance launched with persisted consent OFF stays silent

- **GIVEN** native acceptance launches a process with persisted consent OFF
- **WHEN** it raises an automatic and an explicit synthetic report and observes the isolated transport for a bounded window
- **THEN** the explicit capture is not accepted and no request reaches the isolated transport's Sentry endpoint, whatever its content, otherwise the acceptance fails
- **AND** acquisition that is not observable on that transport, such as native caching or another endpoint, is not claimed as verified
