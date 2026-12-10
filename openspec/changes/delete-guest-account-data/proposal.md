# Proposal

## Why

Molise Is automatically creates an anonymous Supabase account that can own suggestions, contact details and images. App Store guideline 5.1.1(v) explicitly requires in-app deletion of automatically generated ("guest") accounts and their data, the GDPR grants erasure, and the pending legal copy on the website release branch already promises «Elimina i miei dati» and a web assistance page. [TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe) asks for both paths while keeping published places and events readable.

## What Changes

- Add «Elimina i miei dati» to the privacy section of Settings on Android and iOS. It explains the effects and declared durations, asks for confirmation and links to web assistance.
- One service-role database operation runs in a single transaction under the locks that submit and promotion already use. It runs only for anonymous accounts and does three things:
  - records review and image work from the final submission rows;
  - deletes the account's suggestions and quota;
  - leaves the user foreign keys restrictive.
- The same transaction keeps a service-role-only deletion record, with a hashed user ID, until its pending work closes, marks the Auth deletion pending and makes submission persistence refuse the identity. An authenticated Edge operation runs it and then hard-deletes the Auth user. The operator tool resumes an interrupted Auth deletion. It reports "account deleted" and, separately, the cleanup still pending with its deadline.
- Published entries derived from the account enter a restricted review queue with a minimal content snapshot. An operator resolves each entry within 30 days of the request, covering title, slug, descriptions, credits, photos and social metadata, then redeploys the website.
- Cloudinary images are destroyed only by one operator tool. Under a per-image lock shared with public submission and Admin association, it checks references and writes a tombstone, then destroys the image with CDN invalidation. Writers refuse every version of a retired image until its destruction is confirmed, and afterwards only accept newer uploads. Recorded images still referenced elsewhere are kept.
- The tool processes account images from the queue by the request deadline. It also processes unreferenced `content_submissions/` images older than 23 days, so that a weekly run keeps them under 30 days.
- The Admin editor treats a refused association as an invalidated upload receipt and lets its normal Save upload the same staged bytes again.
- The app no longer creates an anonymous account at startup or after an Admin logout. Each public submit attempt obtains one at its entry and stays bound to that identity across retries. After deletion, the device discards the public draft and staged files and ends the local session. Favourites and settings are kept.
- The website gets an assistance page. A verified email address locates suggestions and anonymizes their contact details. Deleting contributions or an account through assistance needs further proof that the operator evaluates.
- The Terms are updated so the licence on contributed photos survives deletion. The Privacy Policy and store declarations are aligned with the released behaviour.

## Capabilities

### New Capabilities

- `guest-account-deletion`: in-app and assisted deletion of the anonymous account and its data, remote image cleanup, treatment of published entries and device state.

### Modified Capabilities

- `admin-submission-save-idempotency`: adds a requirement that a new staged association refuses an image retired by cleanup.
- `admin-local-asset-staging`: an upload receipt refused as retired is invalidated and the normal Save uploads the staged bytes again.
- `content-submission-server-idempotency`: adds requirements that atomic submission persistence refuses images retired by cleanup and identities pending deletion.
- `content-submission-draft-persistence`: a submit attempt stays bound to the identity it started with.
- `command-execution-concurrency`: Admin logout and rejected-login cleanup end with no session instead of restoring an anonymous one.

## Impact

- Supabase: a migration adding the deletion operation, the private review and image queues, and the image tombstones. The shared `add_submission_assets` insertion gains the per-image lock and tombstone check, and the existing Auth admission moves to an application-scoped boundary that also covers guest sign-in. One new Edge Function is added, a Cloudinary helper deletes by `asset_id` with invalidation, and `supabase/tools` gains the image cleanup and assistance tools.
- Flutter: Settings, a deletion repository and use case, public draft retirement, lazy guest creation at the public submit attempt with bootstrap and Admin logout no longer signing in anonymously, and the Admin staged-asset retry path.
- Website [`xmattjus/molise-is-webpage`](https://github.com/xmattjus/molise-is-webpage): the assistance route, the Terms and Privacy Policy updates, and the corrective redeploy procedure.
- External: Google Play Data safety and App Store Connect declarations. The website publication is shared with [TASK-60](https://app.notion.com/p/42c1b5e75aa781cf8a98ebae4f35821c), whose §11 diagnostics text must ship in the same deploy. TASK-61 owns the deletion wording.
