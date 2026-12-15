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

## REMOVED Requirements

### Requirement: Imported submissions do not emit contributor status email
**Reason**: Molise Is no longer sends moderation result emails for any submission, so a filter for imported ones is no longer needed.
**Migration**: `submission-contact-data` forbids status emails for every submission. The status trigger, its function and `notify-submission-status` are removed.

### Requirement: Human Event link retains accepted notification behavior
**Reason**: Linking a human proposal to an existing Event no longer sends an accepted email, and submissions no longer hold the contributor's name and email.
**Migration**: Linking keeps its moderation and canonical Event behavior. `submission-contact-data` defines that no email is sent.

