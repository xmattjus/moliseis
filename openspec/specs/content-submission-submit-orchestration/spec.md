# content-submission-submit-orchestration Specification

## Purpose

Define how a Public submit uses an immutable snapshot captured from the open form, uploads its images in order, and validates the server acknowledgement.

## Requirements

### Requirement: Explicit final submission contract
The public Content Submission contract SHALL name the final whole-submission operation `submit` and SHALL accept the stable client submission identity, immutable submission content, and ordered uploaded asset metadata as distinct inputs. Binary asset upload SHALL remain separately exposed as `uploadImageTask`. Final submission SHALL report success or failure without exposing the backend row identifier as a new domain result. The former final whole-submission name `upload` SHALL not be retained unless an external compatibility obligation is verified.

#### Scenario: Caller submits one logical attempt
- **WHEN** a caller invokes final submission with a client identity, immutable content, and ordered uploaded assets
- **THEN** the final Content Submission boundary uses those three inputs and reports success or failure without returning a backend row identifier

#### Scenario: Binary upload remains independently addressable
- **WHEN** a caller needs to upload one local asset to Cloudinary
- **THEN** it continues to use `uploadImageTask` without invoking or depending on final whole-submission

#### Scenario: Old final-operation name is not retained speculatively
- **WHEN** every verified production consumer is migrated to `submit`
- **THEN** the public repository exposes no final whole-submission `upload` alias

### Requirement: Public submit wire envelope
The current Public form's final `submit-content` request SHALL contain exactly the top-level keys `client_submission_id`, `category`, `city`, `name`, `description`, `description_delta`, `latitude`, `longitude`, `address`, `start_date`, `end_date`, `all_day`, `start_calendar_date`, `end_calendar_date`, and `assets`. It SHALL carry the supplied client identity unchanged; represent nullable content values as null; send false and null civil fields for timed/non-event content and serialize every non-null timed instant as a UTC ISO-8601 string; send true, null request timestamps, and exact Rome Gregorian civil-date strings for all-day content; preserve the existing immutable JSON-compatible description Delta structure; and preserve uploaded asset order. Each nested asset SHALL use the existing wire fields `url`, `width`, `height`, nullable `mime_type`, and nullable `duration_seconds`. Authenticated database ownership SHALL continue to be derived server-side from the request's bearer identity rather than from a client-supplied `user_id`.

#### Scenario: Complete request uses the public wire contract
- **WHEN** final submission is invoked with content, timed event instants, and uploaded assets
- **THEN** exactly one `submit-content` request carries every allowlisted top-level field, false mode, null civil-date fields, UTC temporal values, the unchanged description Delta, and asset metadata in supplied order

#### Scenario: Nullable values remain explicit
- **WHEN** an optional content, temporal, location, MIME, or duration value is absent
- **THEN** its corresponding allowlisted wire field is null rather than synthesized from unrelated local state

#### Scenario: Persistence and lifecycle fields are excluded
- **WHEN** the final request body is constructed
- **THEN** it contains no `user_id`, `user_name`, `user_email`, `created_at`, `modified_at`, `accepted_terms`, ObjectBox entity ID, checkpoint metadata, or other local lifecycle state

#### Scenario: Date-only attempt carries civil input from the captured draft
- **WHEN** final submission sends an all-day immutable attempt with uploaded assets
- **THEN** the same exact envelope contains true, null timestamps, the captured initial civil date and optional final civil date, and the unchanged identity and ordered assets

#### Scenario: Non-event attempt has no temporal values
- **WHEN** final submission sends non-event content
- **THEN** the envelope contains false and null in all four temporal input fields

### Requirement: Submit acknowledgement and errors
Each final-submission call SHALL make exactly one `submit-content` request and SHALL report success only when the response is an object containing a positive integer `submission_id`; additional response keys SHALL be accepted. A missing, non-integer, zero, negative, or otherwise invalid identifier SHALL be reported as a response-format failure. A backend Function failure SHALL be surfaced as a public Content Submission-specific error that always preserves the HTTP status. When failure details are a map, a non-empty `code` SHALL be preserved and a non-empty `message` SHALL be used. When failure details are instead a non-empty string, that string SHALL be used as the message. Otherwise, a non-empty reason phrase SHALL be used, followed by a stable public Content Submission fallback message. Other client or transport failures SHALL be reported as errors. No failure or malformed response SHALL trigger an automatic second request.

#### Scenario: Positive acknowledgement succeeds
- **WHEN** the Edge Function responds with a positive integer `submission_id`, with or without additional metadata
- **THEN** final submission returns success without exposing the identifier through the domain result

#### Scenario: Malformed success envelope fails closed
- **WHEN** the response is not an object or its `submission_id` is missing, non-integer, zero, or negative
- **THEN** final submission reports a response-format failure and performs no hidden retry

#### Scenario: Map Function details preserve fields
- **WHEN** the Edge Function responds with an HTTP failure carrying non-empty `code` and `message` details
- **THEN** the returned public API exception preserves the HTTP status, code, and message and the failure is logged once

#### Scenario: String Function details provide the message
- **WHEN** the Edge Function responds with an HTTP failure whose details are a non-empty string rather than a map
- **THEN** the returned public API exception preserves the HTTP status and uses that string as its message

#### Scenario: Missing details use stable fallbacks
- **WHEN** Function failure details do not provide a usable message
- **THEN** final submission uses a non-empty reason phrase when available and otherwise uses the stable public Content Submission fallback message while preserving HTTP status

#### Scenario: Generic transport failure is not retried
- **WHEN** a non-Function client or transport exception occurs
- **THEN** that exception is logged and returned as an error after one invocation attempt

### Requirement: Client identity is authoritative server idempotency
The deployed `submit-content` boundary SHALL require the existing canonical UUID-v4-compatible `client_submission_id`, persist it under the authenticated user's ownership, and use it to identify one logical backend submission. The first committed request SHALL own the remote payload and asset set. A later or concurrent otherwise-valid authenticated request from the same user with the same identity SHALL return the original positive `submission_id` without duplicate rows, asset associations, or quota consumption. Reuse by a different authenticated user SHALL be independent. Sending this field SHALL NOT bypass request validation, alter the existing local session identity lifecycle, or expose the backend identifier through the domain result.

#### Scenario: Submission boundary consumes client identity
- **WHEN** an otherwise valid authenticated request includes the existing canonical client identity
- **THEN** the backend validates and persists it as the ownership-scoped idempotency key

#### Scenario: Backend replay resolves duplicate submission risk
- **WHEN** the same user retries with an otherwise-valid request after the original request may have committed without delivering its response
- **THEN** the boundary returns the original positive identifier without another submission, asset set, or quota charge

#### Scenario: Existing client remains API-compatible
- **WHEN** the boundary acknowledges either first creation or replay
- **THEN** the existing repository receives a positive `submission_id` and continues returning `Result<void>` without a new domain model, Command, Provider, or ViewModel state

### Requirement: Subplan completion is not release readiness
Completion of the client orchestration capability alone SHALL continue to be identified as Content Submission Hardening Subplan 4. When the separate server-idempotency capability is implemented and verified, ambiguous final-request acknowledgement and duplicate database submission for the current authenticated client path SHALL no longer be reported as open. Completion of both capabilities SHALL still not imply Cloudinary rollback/deletion, persistent background submission, multi-draft support, guaranteed propagation of every best-effort local staged-cleanup failure, or whole-feature release proof.

#### Scenario: Subplan verification passes
- **WHEN** only the requirements of this client orchestration capability are verified
- **THEN** the result remains Subplan 4 rather than whole-feature release readiness

#### Scenario: Server idempotency closes the deferred acknowledgement gap
- **WHEN** the server-idempotency capability and its database/Edge regressions also pass
- **THEN** retry of the same authenticated client identity can recover the original committed acknowledgement without duplicate database content or quota consumption

#### Scenario: Remaining limitations stay explicit
- **WHEN** Subplan 5 is reported complete
- **THEN** unrelated Cloudinary, background-work, multi-draft, and best-effort local-cleanup limitations are not represented as solved

### Requirement: Immediate manual retry requires safe replay across the supported rollout
The Content Submission immediate-retry semantic SHALL mean that the user may safely execute the current manual retry action now. It SHALL NOT mean only that the technical cause may be transient or eventually recoverable. A structured error SHALL permit immediate retry only when the currently observable contract proves both that repeating the operation is appropriate and that repeating it is safe under every server generation supported by the released client.

The released client SHALL remain compatible with both the legacy non-idempotent `submit-content` implementation and the hardened idempotent implementation during the client-first rollout. While the client cannot determine which generation served a final request, it SHALL NOT expose immediate remote retry for any failure whose safety depends on hardened server-side idempotency. This includes `INTERNAL_ERROR`/500, legacy 500 outcomes, final-submit timeouts or other ambiguous transport failures, malformed acknowledgements, and unknown or mismatched outcomes. Classification SHALL NOT use `message`, `reasonPhrase`, `toString()`, raw response bodies, or localized text. No classification SHALL add an automatic request, a 409 category, a capability probe, or version negotiation.

#### Scenario: Legacy-compatible rollout blocks ambiguous remote replay
- **GIVEN** the client cannot determine whether the serving `submit-content` implementation is legacy or hardened
- **WHEN** a final remote request ends in a server or transport failure that does not prove whether remote commit occurred
- **THEN** immediate remote `Riprova` is unavailable, the current submission session remains intact, and the user can return to the form without executing another remote request

#### Scenario: Validation failure is not immediately repeated
- **WHEN** final submission returns `VALIDATION_ERROR` with HTTP 400
- **THEN** the structured API fields remain preserved and immediate manual retry is unavailable

#### Scenario: Authentication failure requires another recovery path
- **WHEN** final submission returns `UNAUTHORIZED` with HTTP 401
- **THEN** the structured API fields remain preserved and immediate manual retry is unavailable

#### Scenario: Method contract failure is not immediately repeated
- **WHEN** final submission returns `METHOD_NOT_ALLOWED` with HTTP 405
- **THEN** the structured API fields remain preserved and immediate manual retry is unavailable

#### Scenario: Rate limit does not create an immediate loop
- **WHEN** final submission returns `RATE_LIMIT_EXCEEDED` with HTTP 429
- **THEN** immediate manual retry is unavailable even though the condition may recover later, because the current action has no delay, cooldown, or `Retry-After` contract

#### Scenario: Current internal error is unsafe during coexistence
- **WHEN** final submission returns `INTERNAL_ERROR` with HTTP 500 while the released client must support the legacy server
- **THEN** immediate remote retry is unavailable because the pair does not identify the serving generation or prove that the legacy path did not commit

#### Scenario: Legacy persistence errors are unsafe to replay immediately
- **WHEN** final submission returns a legacy `RATE_LIMIT_READ_FAILED`, `RATE_LIMIT_UPDATE_FAILED`, `SUBMISSION_INSERT_FAILED`, `ASSET_INSERT_FAILED`, or `INTERNAL_ERROR` outcome
- **THEN** immediate remote retry is unavailable because legacy quota, submission, and asset effects are separate and the client identity is not an authoritative replay key

#### Scenario: Final-submit transport failure remains conservative
- **WHEN** `submit-content` ends with a timeout, client exception, socket exception, or equivalent ambiguous transport failure
- **THEN** immediate remote retry is unavailable because the client cannot distinguish failure before receipt from failure after legacy remote commit

#### Scenario: Malformed acknowledgement fails closed
- **WHEN** a successful final-submit status carries a missing, non-integer, zero, negative, or otherwise invalid `submission_id`
- **THEN** the response-format failure exposes no immediate retry and performs no hidden request

#### Scenario: Unknown final-submit outcome fails closed
- **WHEN** a final-submit API failure has a missing or unknown code, a mismatched status/code pair, or another unrecognized result
- **THEN** immediate manual retry is unavailable even if its message appears temporary

### Requirement: Preparation and upload failures remain boundary-specific and fail closed
Cloudinary preparation, direct binary upload, and final `submit-content` transport SHALL remain separate failure boundaries. The client SHALL NOT infer one boundary's retry policy from another boundary's exception classes.

Every current `prepare-cloudinary-upload` failure SHALL be non-retryable for the immediate submission action. This includes validation, authentication, method, request-size, configuration, unknown/mismatched failures, and `CLOUDINARY_PREPARATION_ERROR`/502. The 502 pair SHALL NOT be treated as transient evidence because the current server maps both operational failures and deterministic invalid prepared fields to it.

The shared uploader SHALL follow `submission-image-upload`. A terminal direct-upload failure SHALL fail closed for the progress-screen retry decision because the public task result does not expose a simple Content Submission-owned discriminator proving safe immediate replay. This change SHALL NOT make shared Cloudinary exceptions implement a Content Submission-specific contract and SHALL NOT wrap or refactor `ImageUploadTask` solely to classify a terminal failure.

#### Scenario: Preparation contract failures are not immediately retried
- **WHEN** preparation returns `VALIDATION_ERROR`/400, `UNAUTHORIZED`/401, `METHOD_NOT_ALLOWED`/405, `REQUEST_TOO_LARGE`/413, or `CLOUDINARY_CONFIGURATION_ERROR`/500
- **THEN** the submission operation reports an ordinary non-retryable failure

#### Scenario: Ambiguous preparation 502 fails closed
- **WHEN** preparation returns `CLOUDINARY_PREPARATION_ERROR` with HTTP 502
- **THEN** immediate manual retry is unavailable because the observable pair does not distinguish an operational failure from deterministic invalid prepared fields

#### Scenario: Unknown preparation outcome fails closed
- **WHEN** preparation returns a missing, unknown, mismatched, malformed, or transport failure
- **THEN** immediate manual retry is unavailable without message or exception-string parsing

#### Scenario: Existing direct-upload handling remains internal
- **WHEN** the shared Cloudinary client encounters a direct-upload HTTP 5xx or streaming/body timeout
- **THEN** the shared upload policy applies without a Public Progress retry classification or task wrapper

#### Scenario: Terminal direct-upload failure is not elevated
- **WHEN** direct upload still returns an error after its existing internal handling, or terminates with another upload, socket, filesystem, format, validation, or cancellation error
- **THEN** the Content Submission progress flow fails closed without coupling shared Cloudinary infrastructure to feature-specific retry semantics

### Requirement: Final-submit retry relaxation is a separate future decision
The client SHALL retain the fail-closed final-submit policy after the hardened server is deployed until a separate reviewed change establishes that the hardened idempotent implementation is guaranteed for all supported clients or defines another reliable capability signal. This change SHALL NOT automatically enable retry based on deployment timing or repository source state.

#### Scenario: Hardened deployment does not silently change released-client policy
- **WHEN** the hardened idempotent server becomes deployed after client adoption
- **THEN** this client's `INTERNAL_ERROR`/500 and ambiguous final-submit transport outcomes remain non-retryable until a separate specification and implementation deliberately relax them

### Requirement: Remote work uses the admitted snapshot
At admission, capture immutable fields and the form identity, and reserve the image-list position in the existing arbitration. Include successful image mutations registered earlier and exclude later ones. Remote work SHALL use only the captured fields, binding and ordered images. Upload one image at a time and retain successful asset metadata in that order. An upload error SHALL stop before final submit. Failure SHALL preserve the live form and perform no Cloudinary rollback.

#### Scenario: Fields change after admission
- **WHEN** the form has A when submit is admitted, then changes to B before its image snapshot settles
- **THEN** remote work uses A and its captured identity. On failure B remains available in the live form without a checkpoint

#### Scenario: Earlier and later image intake straddle admission
- **WHEN** intake of X is registered before submit admission but finishes after it, and intake of Y is registered after admission
- **THEN** this attempt includes X if accepted and excludes Y. Rejected candidates do not enter the captured list

#### Scenario: Fields change during Cloudinary upload
- **WHEN** an upload is pending and the live form is edited
- **THEN** the final request still uses the fields captured at admission

#### Scenario: Asset membership changes during remote work
- **WHEN** the live image list changes after the membership snapshot is sealed
- **THEN** the attempt keeps its captured list and order, and reports the normal upload error if a captured source becomes unavailable

#### Scenario: First asset failure stops final submission
- **WHEN** an upload fails
- **THEN** the attempt reports the error, sends no final request and preserves the live images and identity

#### Scenario: Final request failure preserves retryable session
- **WHEN** uploads succeed but the final request fails
- **THEN** the form keeps its live fields, images, bound account and key. Progress offers return without sending another request
