# Proposal

## Why

Molise Is creates an anonymous Supabase account at a person's first contribution, and that account owns suggestions, contact details and images. App Store guideline 5.1.1(v) requires in-app deletion of such accounts and their data, and the GDPR grants erasure. [TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe) asks for it while keeping published places and events readable.

## What Changes

- Add «Elimina i miei dati» to the privacy section of Settings on Android and iOS, with confirmation and a link to the web help page. A permanent session gets an explanation instead.
- One service-role transaction, serialized with submit and promotion through an identity lock and the submission locks, deletes the account's suggestions, asset rows and quota row and records a review entry with minimal evidence for each accepted suggestion, with a reference when it carries a promotion link. A refused submit never leaves a row behind.
- The same transaction writes a deletion record that makes submission persistence and upload preparation refuse the identity. An Edge Function then hard-deletes the Auth user; a retry or the operator tool completes an interrupted deletion from the record.
- The app persists a random recovery token before sending, binds the request to the identity confirmed by the user, and recovers a lost response through a token-only status request. Repeats reuse the same token; the record keeps one digest.
- An existing draft is discarded with the form's discard operation before the request. After a confirmed deletion, the device ends the local session, leaving any successor session untouched.
- A web help page explains in-app deletion, account deletion requests by email and the outcome when the guest identity cannot be verified. In-app deletion text on the website and in the stores is published only when the app version offering it is available.

Related work is split into independent changes: `clean-up-orphan-images` removes images left without references, `review-published-contributions` resolves review entries on published entries, and `assist-privacy-requests` handles requests made without the app. The public Edge Function is deployed only after the first two are operational, and the Android release waits for the web procedure.

## Capabilities

### New Capabilities

- `guest-account-deletion`: in-app deletion of the anonymous account and its submission data, recoverable outcome, the end of the local session and the web help page.

### Modified Capabilities

- `content-submission-server-idempotency`: atomic submission persistence refuses identities pending deletion without leaving rows behind.

## Impact

- Supabase: a migration adding the deletion operation, the deletion record, the review entries table and the identity lock in `submit_content`; a check in `prepare-cloudinary-upload`; a new Edge Function; a `supabase/tools` command that completes pending Auth deletions.
- Flutter: Settings entry, deletion repository and use case bound to the confirmed identity, recovery marker and session end.
- Dependency: `guest-identity-lifecycle` (#61) provides on-demand guest creation, the shared Auth admission and `boundAuthorization`.
- Website [`xmattjus/molise-is-webpage`](https://github.com/xmattjus/molise-is-webpage): the help route and the in-app deletion text. TASK-60's §11 text ships independently.
- External: Google Play Data safety and App Store Connect declarations.
