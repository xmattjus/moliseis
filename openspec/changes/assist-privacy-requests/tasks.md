# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 1. Notifications

- [ ] 1.1 In `notify-submission-status`, add the recipient read with the submission to the send admission's conditions and build the payload from the admitted row. Handler test: suspend after the read, anonymize the contact, resume; the send is not admitted and Brevo is not called.

## 2. Tool and procedure

- [ ] 2.1 Add the `supabase/tools` assistance command: given an address verified by challenge, under the identity lock it deletes the account through the `delete-guest-account-data` operation when exactly one guest account carries the address in all of its suggestions; otherwise it anonymizes the contact name and email of matching suggestions and suppresses their notifications in one transaction. Deno and DB tests: a single-address account deleted; account A with B's address and another address only anonymized; an address in two accounts only anonymized; a suggestion with another address committed during the check leading to anonymization.
- [ ] 2.2 Write the assistance section of the operator runbook: the email challenge; the evidence levels and their actions, including the single-address deletion rule; which non-public evidence justifies acting on one suggestion, since public title, date and photos only locate it; no routine identity document; the reply when a request cannot be linked to an account, including the limit on notifications already admitted; no third-party data in replies.

## 3. Acceptance

- [ ] 3.1 Exercise the web path on a local Supabase stack with the app uninstalled: a test account deleted on its single verified address, and a refusal to delete when the address belongs to another account that also used other addresses. Record the evidence.
