# Spec Delta

## MODIFIED Requirements

### Requirement: Source proposals use one database insertion path

Every automatic imported pending SHALL be created by one private database helper, conceptually `enqueue_external_event_proposal_if_needed`, while its external record row lock is held. A partial unique index SHALL enforce at most one pending per non-null `external_event_record_id` as structural fallback. The helper SHALL mechanically project already-canonical record state without recanonicalizing or uploading media; store current normalized/hash/version as immutable submission provenance; set `client_submission_id = NULL`; and provide the required non-null `user_id`.

For every supported normalized-v1 fixture, TypeScript canonicalizeSubmission of the persisted enqueue-created row SHALL reproduce normalized exactly before any Admin load/Save, including microseconds, temporal mode/range, coordinate string/double round-trip, nulls, category, description/delta, city and name. This SHALL be verified separately from the Admin no-op Save regression.

The helper SHALL return without insertion for ignored records, linked soft-deleted Events, or equal current/proposed hash and version; SHALL return an existing pending if present; and otherwise SHALL insert exactly one current-state pending and return its ID.

Ingest SHALL seed a new source workflow using configured `EXTERNAL_EVENTS_IMPORTER_USER_ID`; its service-role-only RPC SHALL use that user ID without reading an email or display name from `auth.users`. Admin request bodies SHALL NOT supply importer identity. Follow-up proposals after reject/link/apply/promotion SHALL copy `user_id` from the imported submission just handled. Changing importer configuration SHALL NOT rewrite historical identities.

#### Scenario: Follow-up proposal after rejection

- **GIVEN** an imported pending is rejected while a newer source state already exists
- **WHEN** enqueue creates the newer pending
- **THEN** it SHALL have the same required database shape as a proposal created by ingest
- **AND** its `user_id` SHALL be inherited from the handled imported submission

#### Scenario: SQL enqueue projection reproduces normalized v1 before Admin edits

- **GIVEN** each supported normalized-v1 fixture covering timestamp microseconds, all_day, start/end, canonical coordinate strings → SQL double precision → canonical strings, nulls, category, description/description_delta, city and name
- **WHEN** the private enqueue boundary creates a persisted content_submissions row and the shared TypeScript canonicalizeSubmission reads that row before any Admin load/Save
- **THEN** canonicalizeSubmission(persisted row) SHALL equal the original normalized fixture in every field
- **AND** this regression SHALL remain separate from the Admin no-op Save regression

### Requirement: Rollout provides complete Admin moderation before provenance cut-over

The original provenance rollout SHALL proceed in this order: (1) additive schema and DB guards; (2) compatible Admin Edge/backend; (3) updated Admin Flutter client; (4) legacy EventiMolise freeze, quiescence and T0; (5) identity audit/shadow/classification/remediation; (6) verified backfill and final gates; (7) provenance cut-over and permanent legacy-writer retirement; (8) provenance-aware EventiMolise importer activation. The updated client with normal update-mode Link/Apply and ignore/stale paths SHALL be available before any external update-mode pending can appear in production, including via backfill. Legacy Promote conflict handling protects integrity but SHALL NOT substitute for rollout readiness. Existing same-Rome-date and irreversible legacy retirement constraints SHALL remain authoritative.

#### Scenario: Updated Admin client is unavailable before backfill

- **WHEN** rollout readiness is checked and the updated client is not yet available for ordinary external update moderation
- **THEN** legacy freeze/backfill/cut-over and new ingest activation SHALL not proceed
- **AND** serving PROMOTION_SOURCE_ALREADY_LINKED to legacy clients SHALL not satisfy the readiness gate

#### Scenario: Earlier rollout notification compatibility is superseded

- **GIVEN** the original provenance rollout included notification compatibility in its additive-schema step
- **WHEN** later work changes the provenance or moderation workflow after submitter-contact removal
- **THEN** the historical compatibility step SHALL NOT authorize restoration of contributor status email processing

### Requirement: Technical identity and client closure remain enforced

Ingest, asset-claim, and resolution RPCs SHALL be service-role-only; the private enqueue helper SHALL be tightly permissioned and inaccessible to direct client execution. Importer identity SHALL use the configured or historical technical `user_id` without looking up contributor email or display name. Admin identity SHALL come from verified JWTs, never request-provided actor IDs. Un-ignore SHALL preserve historical imported identity selection rather than use newly configured identity.

#### Scenario: Un-ignore has no usable historical identity

- **GIVEN** an ignored record has no usable prior imported submission `user_id`
- **WHEN** un-ignore requests immediate enqueue
- **THEN** the operation SHALL fail without manufacturing a technical user identity

#### Scenario: Anonymous or authenticated client accesses external records

- **WHEN** an anonymous or authenticated client attempts direct table access or service-role-only RPC execution
- **THEN** RLS/ACLs and RPC grants SHALL deny the operation

## REMOVED Requirements

### Requirement: Imported submissions do not emit contributor status email
**Reason**: Molise Is no longer sends moderation result emails for any submission, so a filter for imported ones is no longer needed.
**Migration**: `submission-contact-data` forbids status emails for every submission. The status trigger, its function and `notify-submission-status` are removed.

### Requirement: Human Event link retains accepted notification behavior
**Reason**: Linking a human proposal to an existing Event no longer sends an accepted email, and submissions no longer hold the contributor's name and email.
**Migration**: Linking keeps its moderation and canonical Event behavior. `submission-contact-data` defines that no email is sent.

