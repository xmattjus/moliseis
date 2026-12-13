## MODIFIED Requirements

### Requirement: Post-upload association diagnostics require authoritative confirmation

Post-upload diagnostics SHALL distinguish a valid backend acknowledgement from an explicit rejection or unconfirmed request outcome at both public submission and Admin image association boundaries. An upload success SHALL NOT be logged as database persistence, and diagnostic ambiguity SHALL NOT change retry or receipt rules.

#### Scenario: Public submission acknowledges associated assets

- **WHEN** public `submit-content` returns a validated successful or replay acknowledgement after asset preparation
- **THEN** the final submission is reported as backend-confirmed separately from Cloudinary upload or reuse
- **AND** the diagnostic does not claim one server transaction per asset or create a new backend contract

#### Scenario: Public final request is rejected or unconfirmed

- **WHEN** public submission returns an explicit rejection, a transport failure, or an invalid or missing acknowledgement after any uploaded assets
- **THEN** the diagnostic distinguishes explicit rejection from an unconfirmed remote outcome where evidence permits
- **AND** it does not claim a definite orphan, roll back Cloudinary assets, or report backend association as confirmed

#### Scenario: Admin association is confirmed or replayed

- **WHEN** an Admin image's exact-receipt association returns a valid confirmed or replayed asset response
- **THEN** the association is reported as confirmed separately from the preceding Cloudinary upload
- **AND** the in-memory receipt and exact-replay rules remain governed by the open editor

#### Scenario: Admin association response fails or is ambiguous

- **WHEN** an Admin association is explicitly rejected or its response cannot prove whether a write committed
- **THEN** the diagnostic distinguishes a confirmed rejection from an unconfirmed remote outcome without announcing association success
- **AND** the in-memory receipt and selected image remain subject to the open editor’s recovery rules

### Requirement: Logging failures do not modify application outcomes

Application logging SHALL be best effort and SHALL NOT change business return values, exception identity/stack propagation, persistence, retry decisions, or mutation sequencing. This obligation SHALL cover diagnostic arguments evaluated before calling `Logger.log`, synchronous logger/transport invocation and asynchronous diagnostic work. An isolated failure in one sink SHALL NOT suppress an otherwise eligible independent sink when the required data remain available.

#### Scenario: Diagnostic construction before persistence fails

- **WHEN** an optional diagnostic argument or rendering operation fails before a remote editor Save
- **THEN** the diagnostic failure does not prevent the business write from executing or replace its original result
- **AND** the implementation does not blanket-catch business failures merely to conceal logging errors

#### Scenario: Diagnostic construction after durable write fails

- **WHEN** a persistence operation succeeds but a later diagnostic expression, event getter, or output sink fails
- **THEN** the already successful operation does not return `Result.error` solely because logging failed
- **AND** local and remote logging sink failures neither undo the durable write nor cause an extra business attempt

#### Scenario: Diagnostic Future or sink fails

- **WHEN** an event accessor, local Talker sink, Sentry API invocation, or asynchronously completed remote logging Future fails
- **THEN** the logger does not throw that diagnostic failure into business code or leave a new unhandled diagnostic error
- **AND** a failed local sink does not prevent a safe remote capture whose data are independently available, without recursive logging, speculative retry or a global queue

## REMOVED Requirements

### Requirement: Handled upload and association connectivity failures preserve diagnostics without initiating exception capture
**Reason**: Admin associations now use receipts owned by the live editor. Existing reporting boundaries apply to the same connectivity failures.
**Migration**: See `Handled upload and association connectivity failures retain diagnostics without exception capture` in this capability.

## ADDED Requirements

### Requirement: Handled upload and association connectivity failures retain diagnostics without exception capture

For terminal Cloudinary upload, public submission and Admin image association failures, the application SHALL initiate zero Sentry exception captures for a handled cause recognized as connectivity. The existing owner SHALL preserve the business result, original available local cause and stack in Debug, and the consent- and level-eligible sanitized breadcrumb. Eligibility for other failures SHALL remain governed by their existing ownership and field policies.

#### Scenario: Terminal socket failure or exhausted upload timeout

- **GIVEN** reporting consent and an eligible logging level
- **WHEN** a Cloudinary upload ends with a socket failure or exhausts its permitted timeout attempts
- **THEN** the original terminal result and one classified terminal diagnostic remain, with zero application exception captures across attempts and request completion observers
- **AND** the approved breadcrumb carries the existing stage, category and bounded status when applicable, without asserting whether the remote asset exists.

#### Scenario: Public submission loses its acknowledgement

- **GIVEN** a public submission with its existing idempotency key
- **WHEN** the final request fails with a recognized socket, timeout or HTTP client transport exception, including one recovered from typed fetch-wrapper details
- **THEN** the repository returns the same recovered exception, the outcome remains unconfirmed and the owner initiates zero application exception captures
- **AND** consent permits the existing bounded outcome breadcrumb without initiating another request.

#### Scenario: Admin image association loses its acknowledgement

- **GIVEN** an in-memory upload receipt and active reporting consent
- **WHEN** its association request encounters a handled typed connectivity failure
- **THEN** the error result retains the cause, the existing receipt recovery and exact-replay rules apply, and the owner initiates zero application exception captures
- **AND** the approved breadcrumb identifies the operation and unconfirmed outcome.

#### Scenario: A failure lacks trustworthy evidence of connectivity

- **GIVEN** active consent and an otherwise reportable terminal failure
- **WHEN** the owner receives an opaque fetch wrapper, an ordinary HTTP exception, a server rejection, a malformed acknowledgement or an unexpected exception
- **THEN** exactly one sanitized application report retains the approved technical context and causal breadcrumb
- **AND** rejected and unconfirmed outcomes continue to follow the available backend evidence. Private error text, request bodies, credentials, URLs and raw stacks stay out of the application report envelope.

#### Scenario: Consent disables application forwarding

- **GIVEN** application reporting consent is disabled
- **WHEN** an eligible local failure is logged in any of the three paths
- **THEN** Debug diagnostics retain the attached cause and available stack, and the application adds zero Sentry breadcrumbs and initiates zero exception captures for that failure.

#### Scenario: An automatic network exception reaches the SDK

- **GIVEN** an SDK-owned automatic error
- **WHEN** its cause resembles an expected connectivity failure from a handled operation
- **THEN** existing automatic Dart projection and native SDK ownership continue to apply independently, without an extra application capture or a global connectivity suppression.
