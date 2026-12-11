# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 1. Notifications

- [ ] 1.1 In `notify-submission-status`, add the recipient read with the submission to the send admission's conditions and build the payload from the admitted row. Handler test: suspend after the read, anonymize the contact, resume; the send is not admitted and Brevo is not called.

## 2. Tool and procedure

- [ ] 2.1 Add the `supabase/tools` assistance command: given an address verified by challenge, it anonymizes the contact name and email of matching suggestions and suppresses their notifications in one transaction, and never deletes. Deno test where account A used B's address: A's contact fields are anonymized while A and its contributions remain.
- [ ] 2.2 Write the assistance section of the operator runbook: the email challenge; the three evidence levels and their actions; which non-public evidence justifies acting on one suggestion, since public title, date and photos only locate it; no routine identity document; the reply when a request cannot be linked to an account, including the limit on notifications already admitted; no third-party data in replies.

## 3. Acceptance

- [ ] 3.1 Exercise the web path once with an address used by another account, on a local Supabase stack, and record the evidence.
