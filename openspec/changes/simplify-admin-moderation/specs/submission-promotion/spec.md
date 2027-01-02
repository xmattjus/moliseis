# Spec Delta

## ADDED Requirements

### Requirement: Imported event promotion links its source record

Promotion of an imported external-event submission SHALL create one Event and link the external record to it in the same transaction. Existing successful promotion retries retain their current durable-link idempotency semantics. If the record already links to an Event, promotion SHALL fail without changing anything.

#### Scenario: Imported create proposal publishes a new Event

- **GIVEN** a pending imported event submission
- **AND** its external record has no canonical Event link
- **AND** all existing event publication readiness checks pass
- **WHEN** it is promoted as Event
- **THEN** exactly one Event SHALL be created
- **AND** existing source assets SHALL be copied according to current promotion behavior
- **AND** the external record SHALL link to the new Event in the same transaction
- **AND** the submission SHALL become accepted with its existing `promoted_event_id` semantics
- **AND** no other submission SHALL be created

#### Scenario: Existing promotion retry retains precedence

- **GIVEN** an imported submission already has a durable `promoted_event_id`
- **WHEN** Event promotion is retried
- **THEN** the existing `already_promoted` result SHALL be returned
- **AND** the link of the external record SHALL NOT replace that idempotent result

#### Scenario: Record is unexpectedly linked
- **GIVEN** a pending imported submission whose external record already links to an Event, which supported operations cannot produce
- **WHEN** Event promotion is requested
- **THEN** it fails as an internal error, the submission stays pending and no Event or media is created

### Requirement: Publication uses the reviewed photos

A publication request MAY name the photos that the administrator reviewed. When it does, the database SHALL compare them with the photos of the pending submission under the same lock that every photo change takes, and SHALL publish only if they are the same set. Otherwise it SHALL change nothing and answer `assets_changed`, which the Admin API SHALL expose as `PROMOTION_ASSETS_CHANGED` with HTTP 409. A request without the list SHALL keep its earlier behavior, for apps released before.

#### Scenario: A photo was added or deleted after the review
- **GIVEN** a pending submission that is ready for publication
- **WHEN** publication names other photos than the submission has, including none
- **THEN** the outcome is `assets_changed`, the submission stays pending, and no Place, Event or media is created

#### Scenario: A late photo commits before publication
- **WHEN** a photo change that holds the lock commits while publication waits for it
- **THEN** publication sees that change and answers `assets_changed`

#### Scenario: Reviewed photos are unchanged
- **WHEN** publication names exactly the photos of the submission, in any order
- **THEN** publication proceeds with the existing readiness checks

#### Scenario: Retry of a successful publication
- **WHEN** the submission already has a durable promotion link
- **THEN** the existing `already_promoted` result is returned, whatever photos the request names

## MODIFIED Requirements

### Requirement: Imported resolution remains Event-specific

An imported external-event submission SHALL preserve the Event discriminator and SHALL NOT create a Place through promotion. Existing temporal/category/coordinate/city/asset readiness and durable promotion-retry behavior SHALL remain authoritative.

#### Scenario: Imported content cannot publish as a Place

- **GIVEN** an imported submission with its required non-null Event start
- **WHEN** Place promotion is attempted without prior durable promotion linkage
- **THEN** existing place_has_event_dates readiness rejects publication without target/media creation or moderation-state mutation

#### Scenario: Promotion resolution columns are guarded

- **WHEN** imported Event promotion atomically records its Event linkage and accepted status
- **THEN** the RPC locks the submission before the record

## REMOVED Requirements

### Requirement: Imported event promotion respects existing canonical linkage
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Imported event promotion links its source record" replaces it.

### Requirement: Admin publication API exposes linked-source failure
**Reason**: With one submission for each record, a pending submission never has a linked record. The outcome cannot happen.
**Migration**: Remove the outcome, its HTTP code and its message in the app. An inconsistent record fails as an internal error.
