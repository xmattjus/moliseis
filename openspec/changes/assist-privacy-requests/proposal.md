# Proposal

## Why

People without the app, or who lost the guest session, can only ask for their data by email. Guest accounts are pseudonymous, so an operator must act in proportion to what the requester can prove, without deleting someone else's data or revealing it. Today a status notification can also still reach an address just anonymized.

## What Changes

- Evidence levels decide the action: a verified email address deletes the guest account when it is the only address of exactly one account, so a person who uninstalled the app can still delete it, and otherwise only anonymizes the contacts of suggestions carrying it and stops their notifications; verifiable evidence about one suggestion allows a manual evaluation of that suggestion only; in other cases deleting an account needs proof tied to that guest identity.
- No deletion beyond the single-address rule, no routine identity document, an explicit reply when a request cannot be linked to an account, and no third-party data in replies.
- A `supabase/tools` command, after the email challenge, deletes under the single-address rule through the operation of `delete-guest-account-data`, or anonymizes contacts and suppresses notifications.
- `notify-submission-status` admits a send only while the recipient is unchanged and builds the payload from the admitted row.

## Capabilities

### New Capabilities

- `privacy-assistance`: handling of privacy requests made without the app, proportional to verifiable evidence.

### Modified Capabilities

None.

## Impact

- Dependency: the deletion operation and scheduled completion of `delete-guest-account-data`.
- Supabase: the assistance command and a change to the send admission in `notify-submission-status`.
- Operator runbook: the assistance section.
- Website: the help page of `delete-guest-account-data` links to this procedure.
