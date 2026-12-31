# Spec Delta

## ADDED Requirements

### Requirement: An external event is proposed once

The first valid observation of an external event SHALL create its source record and one pending submission in one transaction. A later observation of the same identity SHALL create no submission and SHALL change neither the submission nor the record, whatever the source now says and whatever happened to the submission. It SHALL return the submission while it is still pending. The database SHALL refuse a second submission for the same record.

#### Scenario: First observation
- **WHEN** the importer observes an identity that has no record
- **THEN** one record and one pending submission with the observed values exist after the transaction

#### Scenario: Pending submission is observed again
- **GIVEN** an operator edited the pending submission
- **WHEN** the importer observes the same identity with the same or different values
- **THEN** the submission keeps the operator's values and its version, and the record is unchanged
- **AND** the importer receives the identity of that pending submission, for its first image only

#### Scenario: Handled event is observed again
- **GIVEN** the submission was published or rejected, or the published event was later deleted
- **WHEN** the importer observes the same identity, also with changed values
- **THEN** no submission is created and nothing is changed

#### Scenario: Record without a submission is observed again
- **GIVEN** a record that the cut-over created for an event handled earlier, without a submission
- **WHEN** the importer observes its identity
- **THEN** no submission is created

#### Scenario: First observation cannot be saved
- **WHEN** the submitted observation has no valid start, ends before it starts, or cannot be inserted
- **THEN** the database refuses all of it: neither a record nor a submission exists for it, the other observations of the run are still processed, and a later valid observation can create both

### Requirement: Source dates are checked before submission

An observation is what the source adapter submits, not the raw data of the source. The EventiMolise adapter SHALL NOT submit an event whose start is not valid. It SHALL leave out an end that it cannot use and submit the event without it. The database SHALL still refuse a submitted interval that is not valid, and SHALL NOT correct it.

#### Scenario: Source end is not after the start
- **WHEN** EventiMolise gives a valid start with an end that is equal to it or before it
- **THEN** the event is proposed without an end, and the notes of the submission say so

#### Scenario: Source end is missing or cannot be read
- **WHEN** EventiMolise gives a valid start with an end whose date or time is missing or cannot be read
- **THEN** the event is proposed without an end, as if the source gave none

### Requirement: Imported submissions keep their origin

A submission created by the importer SHALL keep the identity of its source record for its whole life, and no write SHALL change or clear it. Apart from its origin, its fixed event type and its image budget, an imported submission SHALL be edited, published and rejected by the same rules as any other submission.

#### Scenario: Operator edits an imported submission
- **WHEN** the operator saves changed fields of a pending imported submission
- **THEN** the submission has the new values and the same source record

#### Scenario: A write changes the origin
- **WHEN** any write tries to change or clear the source record of an imported submission
- **THEN** the database refuses it

#### Scenario: Operator rejects an imported submission
- **WHEN** the operator rejects a pending imported submission
- **THEN** it becomes rejected with the operator recorded, and its source record is unchanged

### Requirement: Importer identity and client closure are enforced

Ingest, asset-claim and promotion RPCs SHALL be service-role-only. The importer SHALL own new submissions with the configured technical `user_id`, whose existence SHALL be checked without reading contributor email or display name. Admin identity SHALL come from verified JWTs, never request-provided actor IDs.

#### Scenario: Anonymous or authenticated client accesses external records

- **WHEN** an anonymous or authenticated client attempts direct table access or service-role-only RPC execution
- **THEN** RLS/ACLs and RPC grants SHALL deny the operation

#### Scenario: Configured technical identity does not exist
- **WHEN** the importer creates a submission with a technical `user_id` that has no account
- **THEN** the creation fails and leaves neither a record nor a submission

### Requirement: Moderation decisions keep their admitted input

Reject and Promote SHALL preserve their distinct semantics and capture the submission identity and the publication target for the admitted attempt. Existing Pending, loaded, clean, category and temporal guards SHALL remain. Backend locks, authorization, idempotency and validation SHALL remain authoritative.

#### Scenario: Distinct mutation semantics
- **WHEN** Reject or Promote succeeds, or Promote returns an earlier publication with the same target
- **THEN** the editor preserves its exact result and respective rejected or promoted meaning
- **AND** it does not replay the mutation or fabricate Event/media writes in Flutter

## MODIFIED Requirements

### Requirement: External event identity is stable and provider-scoped

Each imported logical Event SHALL be represented by exactly one `public.external_event_records` row identified by `UNIQUE NULLS NOT DISTINCT (provider, external_id, occurrence_key)`. `provider` SHALL match `^[a-z0-9_]+$`; `external_id` and any non-null `occurrence_key` SHALL be non-empty after trim. Semantic title/city/date similarity SHALL NOT define external identity. An adapter's occurrence-key strategy SHALL be stable; changing it for an existing provider SHALL require an explicit data migration.

The record SHALL retain the provider identity, a nullable source URL, a nullable canonical `event_id`, and creation and modification timestamps. `event_id` SHALL reference `events(id) ON DELETE RESTRICT`. RLS and ACLs SHALL deny anonymous and authenticated clients direct reads and mutations of this table; privileged operations SHALL use controlled service-role-only access.

#### Scenario: Two providers describe the same event

- **WHEN** EventiMolise and another provider describe the same canonical event
- **THEN** each provider obtains its own external record
- **AND** each record receives its own submission

#### Scenario: Concurrent first observation converges

- **WHEN** two ingest invocations observe the same previously unseen strong source identity concurrently
- **THEN** one external record SHALL exist after both transactions
- **AND** at most one imported pending submission SHALL exist for it

### Requirement: Semantic dedup is advisory only

The city/name/day similarity of two events SHALL NOT suppress their import, including duplicate listing appearances within a provider. The importer SHALL issue one transactional call per external event, with no transaction for the whole batch. The response SHALL say whether a submission was created and SHALL give the pending submission ID when there is one.

#### Scenario: Second provider matches an existing source semantically

- **WHEN** a second provider supplies an event matching an existing EventiMolise submission by city, normalized name, and Rome day
- **THEN** its strong source identity SHALL still be persisted
- **AND** it SHALL receive its own pending submission

### Requirement: Every merge-content write invalidates the submission token

A database trigger SHALL cover real semantic changes to `name`, `category`, `description`, `description_delta`, `start_date`, `end_date`, `all_day`, `city`, `latitude`, and `longitude`, regardless of writer. It SHALL set the new `modified_at` to a value equivalent to `greatest(clock_timestamp(), OLD.modified_at + interval '1 microsecond')`, using wall-clock time and guaranteeing a token distinct from OLD even for repeated updates in one transaction. Admin field saves SHALL NOT be the sole token owner. Existing status/finalization writes MAY retain explicit timestamp behavior. Exact equality SHALL remain the only concurrency interpretation.

#### Scenario: Direct SQL writer changes a merge group

- **WHEN** a merge-content column is updated without using the Admin Edge Function
- **THEN** `content_submissions.modified_at` SHALL change
- **AND** a Save that carries the earlier token SHALL be refused

#### Scenario: Repeated semantic writes produce distinct equality tokens

- **WHEN** merge content is changed twice in one database transaction, including calls observing the same clock precision
- **THEN** each trigger-generated submission token SHALL differ from its prior value by at least one microsecond
- **AND** earlier tokens SHALL fail exact equality validation

### Requirement: Source image import is at-most-once per submission

After ingest the Edge importer SHALL check an eligible current source image exists in the provider observation AND ingest returned an unlinked pending; only then SHALL it call the claim RPC. Without a source image it SHALL make no claim call. The service-role-only atomic RPC SHALL lock submission then external record and verify exclusively persisted state: imported provenance, pending status, record.event_id IS NULL, null prior source_asset_import_claimed_at, and zero submission assets. The RPC SHALL NOT receive or validate image_available, source image URL, or provider observation data. It SHALL atomically persist irreversible source_asset_import_claimed_at as the claim timestamp; only the claim winner SHALL use the Edge-owned URL to upload and associate the image. The claim SHALL remain after success or failure, and later observations SHALL NOT retry after upload failure or moderator removal.

For migrated legacy imported pending rows, backfill SHALL initialize a non-null claim unless audit positively verifies no prior automatic image attempt. Zero current assets SHALL NOT imply fresh eligibility. A conservative backfill claim SHALL represent migration-time consumption of the attempt budget without fabricating a historical upload time.

Existing `add_submission_assets` SHALL remain authoritative for association. A valid association response SHALL be an error-free array containing exactly one object row. A confirmed `created` response SHALL include a positive safe-integer asset ID and URL/width/height matching the upload receipt. A confirmed rejection SHALL include `id`, `url`, `width`, and `height`, all explicitly null; missing fields or populated asset fields SHALL make it indeterminate. When association returns a valid singleton, error-free `not_found`, `not_pending`, or `limit_reached` rejection, the importer SHALL attempt cleanup of the image freshly uploaded by this invocation, including when finalization wins before association. If association succeeds, or its outcome is indeterminate, the importer SHALL NOT delete the uploaded image. A failed or negative subsequent read SHALL NOT authorize deletion. Linked records SHALL never receive automatic image import, because source media updates are outside Workstream A. Current provider imagery SHALL be best-effort decoration rather than versioned moderation state.

#### Scenario: Two importer runs race for one image

- **WHEN** two runs attempt the same unclaimed imported pending concurrently
- **THEN** at most one SHALL receive the asset-import claim

#### Scenario: Linked record cannot receive an asset claim

- **GIVEN** the source record already links to an Event
- **WHEN** an atomic claim is attempted directly
- **THEN** persisted-state validation SHALL reject the claim without changing its timestamp

#### Scenario: Existing submission assets block an asset claim

- **GIVEN** an otherwise eligible imported pending already has assets
- **WHEN** an atomic claim is attempted
- **THEN** it SHALL be rejected without timestamp or asset mutation

#### Scenario: Edge observation without image does not claim

- **GIVEN** ingest returned an unlinked pending but the current observation has no eligible source image
- **WHEN** Edge orchestrates source assets
- **THEN** it SHALL call neither claim RPC nor upload

#### Scenario: Edge claims before uploading an eligible image

- **GIVEN** an eligible current source image and an unlinked pending returned by ingest
- **WHEN** Edge orchestrates the import
- **THEN** it SHALL call the persisted-state claim RPC before upload
- **AND** only its successful winner SHALL upload using the Edge-owned URL

#### Scenario: Moderator removes imported image

- **GIVEN** a source image was imported and the claim remains recorded
- **WHEN** a moderator removes the asset
- **THEN** later ingest observations SHALL NOT restore it automatically

#### Scenario: Upload fails after claim

- **WHEN** source-image upload fails after a successful claim
- **THEN** the claim SHALL remain recorded
- **AND** later observations SHALL not retry automatically

#### Scenario: Backfill preserves a legacy moderator image removal

- **GIVEN** a legacy pending had a source image imported and subsequently removed, or its prior automatic attempt history is unverifiable
- **WHEN** verified provenance is backfilled on that pending
- **THEN** its automatic image attempt budget SHALL be consumed with a non-null migration claim
- **AND** later ingest SHALL NOT restore the image even though current assets are empty

#### Scenario: Association commits but its response is lost

- **GIVEN** the claim was consumed and the newly uploaded image was associated through a committed database transaction
- **WHEN** the importer receives a network failure or cannot decode the association response
- **THEN** the importer SHALL NOT invoke Cloudinary destruction for that image
- **AND** the claim SHALL remain consumed

#### Scenario: Promotion races with lost association response

- **GIVEN** the association committed and the submission was promoted, copying the image URL to published media
- **WHEN** the importer receives an indeterminate association result
- **THEN** the uploaded image SHALL be retained without a destruction attempt

#### Scenario: Confirmed association rejection permits cleanup

- **GIVEN** this importer invocation freshly uploaded one image and issued one non-retried association request
- **WHEN** the association returns a valid singleton error-free `not_found`, `not_pending`, or `limit_reached` outcome
- **THEN** the importer SHALL attempt cleanup of this invocation's image
- **AND** the claim SHALL remain consumed

#### Scenario: Invalid or contradictory association response

- **WHEN** the association call throws, reports an error, returns no rows, multiple rows, malformed data, an unknown outcome, a rejection with missing or populated asset fields, mismatched success fields, or both data and an error
- **THEN** the importer SHALL treat association as indeterminate
- **AND** it SHALL NOT destroy the uploaded image
- **AND** it SHALL NOT retry the non-idempotent association write

#### Scenario: Reconciliation read cannot establish non-association

- **WHEN** any optional follow-up database read fails or returns no matching association
- **THEN** the importer SHALL NOT use that result as permission to delete an uploaded image whose association outcome is indeterminate

#### Scenario: Existing pending receives its first eligible image

- **GIVEN** an unlinked pending submission has no assets and no consumed claim because earlier observations had no eligible source image
- **WHEN** a later observation contains an eligible image and ingest returns the same pending with `created=false`
- **THEN** the importer SHALL permit its first claim and, if it wins, one upload and one association attempt

### Requirement: Moderation operations preserve global lock order

Operations that own both a submission and its external record SHALL lock `content_submissions → external_event_records`. Ingest SHALL insert the record before its submission and SHALL NOT lock an existing submission. Overlaps of ingest, promotion, rejection and image claim SHALL cause neither a second submission nor a deadlock.

#### Scenario: Concurrent ingest and handling preserve one pending

- **WHEN** ingest overlaps the publication, the rejection or the image claim of the same imported submission
- **THEN** both complete without a deadlock and the record still has one submission

## REMOVED Requirements

### Requirement: Technical identity and client closure remain enforced
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Importer identity and client closure are enforced" replaces it.

### Requirement: Admin editor resolution retains admission-time source evidence
**Reason**: Its scenarios on the removed functions go away. The rest continues under a new name, because a modified requirement cannot lose a scenario.
**Migration**: "Moderation decisions keep their admitted input" replaces it.

### Requirement: Canonical normalized state and hash are deterministic
**Reason**: Superseded by "An external event is proposed once": no later source state is compared, so nothing reads this data.
**Migration**: Remove the hash, the snapshots and their versions. The importer keeps its checks on name, city and dates, and the database keeps its constraints.

### Requirement: Proposal watermark advances only after moderation
**Reason**: Superseded by "An external event is proposed once": no later source state is compared, so nothing reads this data.
**Migration**: Drop the watermark columns.

### Requirement: Imported source snapshots are immutable
**Reason**: Superseded by "An external event is proposed once": no later source state is compared, so nothing reads this data.
**Migration**: Drop the snapshot columns and the link target. "Imported submissions keep their origin" keeps the record identity immutable. The image claim is still allowed only on imported submissions.

### Requirement: Source proposals use one database insertion path
**Reason**: Superseded by "An external event is proposed once": the first observation is the only insertion.
**Migration**: Remove the enqueue helper. A unique index on the source record replaces the partial one.

### Requirement: Existing Events may be linked without canonical mutation
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function. To correct a published event, publish the new one and remove the old one.

### Requirement: Apply uses a known source base and semantic groups
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function.

### Requirement: Preview warns before overwriting canonical editorial state
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function.

### Requirement: Apply uses preview concurrency tokens
**Reason**: The function was never used in production and is removed.
**Migration**: None. Save keeps its own exact version token.

### Requirement: Reject discards one complete source revision
**Reason**: Superseded by "An external event is proposed once": no later source state is compared, so nothing reads this data.
**Migration**: None. A rejected event is never proposed again.

### Requirement: Ignore suppresses proposals until explicitly reversed
**Reason**: The function was never used in production and is removed.
**Migration**: None. Without repeated proposals there is nothing to suppress, and no record is ignored.

### Requirement: EventiMolise cut-over is evidence-gated
**Reason**: The cut-over was completed in October 2026. This requirement governed only that operation.
**Migration**: Remove the cut-over tools and runbook. Git history keeps them.

### Requirement: Normalization versions are migrated explicitly
**Reason**: Superseded by "An external event is proposed once": no later source state is compared, so nothing reads this data.
**Migration**: Remove the version columns and the version migration tool.

### Requirement: Imported resolution columns are owned by authorized RPCs
**Reason**: The guard protected the watermark, which no longer exists. Imported submissions follow the same rules as the others.
**Migration**: Remove the guard and the reject RPC. Rejection uses the existing pending-only update. Promotion still links the record in its own transaction.

### Requirement: Resolution retries precede pending-only merge calculation
**Reason**: The function was never used in production and is removed.
**Migration**: None. Promotion keeps its own idempotent retry.

### Requirement: Special current-source acknowledgement is explicitly guarded
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function.

### Requirement: External Admin mode follows current record linkage
**Reason**: With one submission for each record, a pending submission never has a linked record.
**Migration**: Remove the mode from the Admin API and the app.

### Requirement: Soft-deleted linked Events suppress source proposals
**Reason**: Superseded by "An external event is proposed once", which covers deleted events. The restore-capable sync semantics are owned by `canonical-content-sync`.
**Migration**: None.

### Requirement: Migration classification completely explains watermark state
**Reason**: The cut-over was completed in October 2026. This requirement governed only that operation.
**Migration**: None. The migrated records stay, with their link to the published event.

### Requirement: Rollout provides complete Admin moderation before provenance cut-over
**Reason**: The cut-over was completed in October 2026. This requirement governed only that operation.
**Migration**: None.

### Requirement: EventiMolise freeze and legacy retirement have explicit boundaries
**Reason**: The cut-over was completed in October 2026. This requirement governed only that operation.
**Migration**: None. The legacy writer no longer exists.

### Requirement: Admin editor Apply retains exact preview evidence
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function.

### Requirement: Admin editor resolution refresh preserves original outcome and order
**Reason**: A decision never produces a follow-up submission, so there is nothing to read after it.
**Migration**: None. A successful decision closes its editor, and the Dashboard refreshes its list.

### Requirement: Admin editor KeepCurrent owns one atomic group workflow
**Reason**: The function was never used in production and is removed.
**Migration**: None. The migration checks that no row uses the function.
