# submission-contact-data Specification

## Purpose

Defines the treatment of submission-specific contributor contacts: the Public form collects none, installed clients may still send ignored values, and no contributor moderation email is sent. Historical contacts and removable copies are erased; unavoidable residual copies have documented expiry dates. Supabase Auth email addresses and unrelated legitimate email workflows are outside this capability.

## Requirements

### Requirement: The Public form collects no contact data
The Public form SHALL NOT show, require, validate or keep a contributor name or email address. Its Android restoration snapshot and its submit request SHALL NOT carry them.

#### Scenario: A user completes the form
- **WHEN** a user fills in the Public form and submits it
- **THEN** no contributor name or email field is shown at any point
- **AND** the submit request contains neither `user_name` nor `user_email`

#### Scenario: A form is restored after the picker
- **WHEN** Android recreates the activity while the image picker is open and the form is restored
- **THEN** the snapshot and the restored form contain no contributor name or email

#### Scenario: An earlier Android snapshot contains legacy contacts
- **WHEN** Android loads a snapshot written by an earlier version with either or both of the `author` and `email` keys
- **THEN** the stored entry is rewritten without those keys, and an eligible restoration preserves its other supported fields under the existing session and authorization rules

### Requirement: Installed clients can still send contacts
`submit-content` SHALL accept an otherwise-valid request that also contains `user_name` and `user_email`, whatever their values, and SHALL respond exactly as it does without them. The existing request body-size limit still applies to the whole request, contacts included, before they are ignored. The server SHALL NOT validate, store, forward, log or report these values. A request without them SHALL be valid when its remaining fields and authentication satisfy the existing submission contract.

#### Scenario: An installed app sends the previous payload
- **WHEN** an app released before this change sends an otherwise-valid submission with `user_name` and `user_email`
- **THEN** the submission is accepted with the same response as an equivalent request without those keys
- **AND** neither value is stored in the database or written to function logs or error reports

#### Scenario: An installed app retries after the update
- **WHEN** an installed app sends an otherwise-valid retry of a committed submission with the same authenticated user and client identity and includes contacts
- **THEN** the response replays the committed submission and no duplicate is created

### Requirement: No moderation result email is sent
Molise Is SHALL NOT send contributor status emails as a consequence of submission moderation, including acceptance, rejection, linking and promotion. No database change on a submission SHALL enqueue a request to send one. The retired status-email trigger, webhook function and `notify-submission-status` endpoint SHALL remain absent.

#### Scenario: Admin moderates a submission
- **WHEN** a submission is accepted, rejected, linked, promoted or otherwise moderated
- **THEN** no contributor status email is sent and no corresponding outbound notification request is created

#### Scenario: A notification is still queued at retirement
- **WHEN** a pre-cutover status notification request is still queued when the notification function is retired
- **THEN** it is not delivered, and the migration removes any remaining queued notification requests

### Requirement: Stored contacts are removed
Submissions SHALL NOT store a contributor name or email. Admin reads, Admin create and imported proposals SHALL work without them. Historical contacts and notification state SHALL be erased: `content_submissions` SHALL have no `user_name`, `user_email` or `status_email_*` columns, and `public.submit_content` SHALL expose one contact-free signature with neither `p_user_name` nor `p_user_email`. Authenticated ownership SHALL remain based on technical `user_id`.

#### Scenario: Admin opens a submission
- **WHEN** an operator opens any submission, Public, Admin-created or imported
- **THEN** the detail contains no contributor name or email and no status email state

#### Scenario: Submission persistence uses the final schema and RPC
- **WHEN** the final database contract and Public persistence path are inspected
- **THEN** no removed contact or status email column exists, exactly one 14-input `public.submit_content` signature exists, and the Public persistence RPC is called without either legacy contact parameter
- **AND** authenticated ownership and the existing idempotency and authorization guarantees remain effective

#### Scenario: Admin creates a submission
- **WHEN** an authorized operator creates a submission
- **THEN** persistence and the returned detail succeed without contributor name, email or status email state

#### Scenario: An external event is imported
- **WHEN** ingest creates or follows up an imported proposal
- **THEN** it reads no email or display name from the importer's account

### Requirement: Provider copies of contacts are removed
Before the email provider's credentials are revoked, all removable copies of stored contacts under Molise Is control SHALL be removed, including provider transactional logs and previews and the monitoring mailbox. Any unavoidable residual copy that cannot be removed SHALL have a documented expiry; retention of such a copy SHALL NOT authorize any new submission contact processing.

#### Scenario: Cleanup is completed
- **WHEN** the operator completes the cleanup
- **THEN** the operator verifies removal of all removable copies by searching the provider's transactional logs for each stored address and message ID and checking the monitoring mailbox and trash
- **AND** every residual copy that cannot be removed is recorded with its applicable expiry date, including residual provider logs, previews or backups
