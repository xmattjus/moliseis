# Design

## Context

- **Help page.** `delete-guest-account-data` publishes a signed-out page explaining how to write to `privacy@moliseis.it` without the app, with the 30-day handling time.
- **Pseudonymous accounts.** A guest account has no credential outside the app. Submission validation accepts any contact name and email, so an address in a suggestion proves nothing about who submitted it.
- **Status notifications.** `notify-submission-status` reads the submission, builds the Brevo payload, then admits the send with a conditional update on `id`, `status` and `handled_at`. The admission does not check the recipient.

## Goals / Non-Goals

**Goals.**
- Requests without the app handled within 30 days, with actions proportional to what the requester can prove.
- No notification sent to an address after its anonymization is confirmed.

**Non-Goals.**
- A credential proving a guest identity after its session is lost.
- Deleting suggestions or accounts on email evidence alone.

## Invariants

1. Email control alone never deletes a suggestion or an account.
2. Once anonymization commits, no send is admitted for that recipient.
3. A reply never reveals another person's data.

## Decisions

### Evidence and proportional action

Submitting a request does not identify the account: the action is proportional to the evidence the operator can verify.

| Evidence | Proportional action |
| --- | --- |
| Control of an email address, proved by a challenge | Anonymize the contact name and email of suggestions carrying that address and stop their notifications. The form accepts anyone's address, so nothing else follows from it |
| Verifiable evidence about one suggestion | Manual evaluation limited to that suggestion and to the data the evidence covers. Public details such as title, date and photos only help locate it; the runbook defines which further, non-public evidence justifies acting on it |
| Verifiable proof tied to the guest identity itself | Deletion of the account and its data. No such credential exists yet; a code issued while the original session is still authenticated is left to a separate change |

- The tool never deletes on email match alone.
- An identity document is not requested routinely: it shows who a person is, not which pseudonymous account is theirs. Under GDPR Articles 11 and 12 the operator may ask for the additional information needed when identification is uncertain.
- When the request cannot be linked to an account, the operator says so and applies the action the evidence supports.
- The reply never reveals other people's data.

### Tool

The challenge and the reply are handled by hand from the privacy mailbox: the operator writes to the address and acts after the requester answers from it. A `supabase/tools` command, run by the operator after the challenge succeeds, anonymizes the contact name and email of suggestions carrying the verified address and suppresses their notifications in the same transaction. It never deletes.

### Suppression races the send

The send admission adds the recipient read with the submission to its conditions, and the payload is built from the row the admission returns. Anonymization changes the recipient, so a send whose read preceded the anonymization is no longer admitted. A send already admitted before the anonymization committed may still go out; the reply to the requester states this limit.

## Risks / Trade-offs

- **Lost identities.** → Without proof tied to the guest identity, the account itself may stay undeleted; the operator tells the requester so and applies what the evidence supports.
- **Send admitted just before anonymization.** → At most one notification already admitted; declared in the reply.
