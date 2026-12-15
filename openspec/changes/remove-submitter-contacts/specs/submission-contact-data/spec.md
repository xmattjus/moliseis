# Spec Delta

## Purpose

Defines which contributor contact data content submissions hold. Molise Is collects no name or email with a submission, sends no moderation result email, and keeps no copies of contacts collected in the past.

## ADDED Requirements

### Requirement: The Public form collects no contact data
The Public form SHALL NOT show, require, validate or keep a contributor name or email address. Its Android restoration snapshot and its submit request SHALL NOT carry them.

#### Scenario: A user completes the form
- **WHEN** a user fills in the Public form and submits it
- **THEN** no name or email field is shown at any point
- **AND** the submit request contains neither `user_name` nor `user_email`

#### Scenario: A form is restored after the picker
- **WHEN** Android recreates the activity while the image picker is open and the form is restored
- **THEN** the snapshot and the restored form contain no name or email

### Requirement: Installed clients can still send contacts
`submit-content` SHALL accept a request that also contains `user_name` and `user_email`, whatever their values, and SHALL respond exactly as it does without them. The server SHALL NOT validate, store, log or report these values. A request without them SHALL be valid.

#### Scenario: An installed app sends the previous payload
- **WHEN** an app released before this change submits with `user_name` and `user_email`
- **THEN** the submission is accepted with the same response as an equivalent request without those keys
- **AND** neither value is stored in the database or written to function logs or error reports

#### Scenario: An installed app retries after the update
- **WHEN** an installed app retries a submission already committed, sending the same client identity with contacts
- **THEN** the response replays the committed submission and no duplicate is created

### Requirement: No moderation result email is sent
Molise Is SHALL NOT send an email when a submission is accepted, rejected or otherwise moderated. No database change on a submission SHALL enqueue a request to send one.

#### Scenario: Admin accepts a submission
- **WHEN** a pending submission becomes accepted or rejected
- **THEN** no email is sent and no outbound notification request is created

#### Scenario: A notification was queued before the change
- **WHEN** a status notification request was enqueued before the change but not yet sent
- **THEN** it is not delivered

### Requirement: Stored contacts are removed
Submissions SHALL NOT store a contributor name or email. Admin reads, Admin create and imported proposals SHALL work without them. Contacts stored before this change SHALL be erased together with the status email tracking data.

#### Scenario: Admin opens a submission
- **WHEN** an operator opens any submission, Public, Admin-created or imported
- **THEN** the detail contains no contributor name or email and no status email state

#### Scenario: An external event is imported
- **WHEN** ingest creates or follows up an imported proposal
- **THEN** it reads no email or display name from the importer's account

### Requirement: Provider copies of contacts are removed
Before the email provider's credentials are revoked, the copies of stored contacts that Molise Is controls SHALL be removed. These include the provider's transactional logs and the monitoring mailbox. A copy that cannot be removed SHALL have a documented expiry.

#### Scenario: Cleanup is completed
- **WHEN** the operator completes the cleanup
- **THEN** a search of the provider's transactional logs and of the monitoring mailbox finds no message sent to a stored contact
- **AND** any copy that remains, such as a database backup, is recorded with the date when it expires
