# Proposal

## Why

Molise Is automatically creates an anonymous Supabase account that can own suggestions, contact details and images. App Store guideline 5.1.1(v) explicitly requires in-app deletion of automatically generated ("guest") accounts and their data, the GDPR grants erasure, and the pending legal copy on the website release branch already promises «Elimina i miei dati» and a web assistance page. [TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe) asks for both paths while keeping published places and events readable.

## What Changes

- Add «Elimina i miei dati» to the privacy section of Settings on Android and iOS. It explains the effects and declared durations, asks for confirmation and links to web assistance.
- One service-role database operation runs in a single transaction under the locks that submit and promotion already use. It runs only for anonymous accounts and does three things:
  - records review and image work from the final submission rows;
  - deletes the account's suggestions and quota;
  - leaves the user foreign keys restrictive.
- The same transaction writes a service-role-only deletion record that makes submission persistence and upload preparation refuse the identity. The record keeps the plain user ID only until Auth deletion is confirmed, lasts until all cleanup closes, then stays 30 days as a minimal receipt. An authenticated Edge operation runs the transaction and then hard-deletes the Auth user. The operator tool resumes an interrupted Auth deletion from the record alone. The app reports "account deleted" and, separately, the cleanup still pending with its deadline.
- The app persists a random recovery token before the request. The backend stores only its digest and answers status requests carrying it, so a lost response is recovered without the access token. The function is reachable without a gateway JWT check; the deletion branch verifies the session itself.
- Published entries derived from the account enter a restricted review queue holding references, outcomes and, until resolution, the contributor's declared name, email and asset IDs as review evidence, without content copies. An operator resolves each entry within 30 days of the request, covering title, slug, descriptions, credits, photos and social metadata, then redeploys the website.
- Cloudinary images are destroyed only by one operator tool. Under a per-image lock shared with public submission and Admin association, it checks references and writes a tombstone, then destroys the image with CDN invalidation. Writers refuse every version of a retired image until its destruction is confirmed, and afterwards only accept newer uploads; upload preparation does not return an image being retired. Recorded images still referenced elsewhere are kept. The global `content_submissions/<sha256>` IDs are kept, because installed apps validate that format.
- Each weekly run first resolves unconfirmed tombstones and pending Auth deletions, then all open account images, then unreferenced `content_submissions/` images whose Cloudinary upload is more than 15 days old. The thresholds leave one weekly period of margin under the declared 30 days, and the report lists overdue and due-soon work for a named owner.
- The Admin editor treats a refused association as an invalidated upload receipt and lets its normal Save upload the same staged bytes again.
- After a confirmed deletion, the device discards the public draft and staged files and ends the local session; no new account is created until the next contribution. Favourites and settings are kept. This relies on `guest-identity-lifecycle` (#61), which must ship in the same app version or earlier.
- The website gets an assistance page. A verified email address locates suggestions and anonymizes their contact details. Deleting contributions or an account through assistance needs further proof that the operator evaluates.
- The Terms are updated so the licence on contributed photos survives deletion. The Privacy Policy and store declarations are aligned with the released behaviour.

## Capabilities

### New Capabilities

- `guest-account-deletion`: in-app and assisted deletion of the anonymous account and its data, remote image cleanup, treatment of published entries and device state.

### Modified Capabilities

- `admin-submission-save-idempotency`: adds a requirement that a new staged association refuses an image retired by cleanup.
- `admin-local-asset-staging`: an upload receipt refused as retired is invalidated and the normal Save uploads the staged bytes again.
- `content-submission-server-idempotency`: adds requirements that atomic submission persistence refuses images retired by cleanup and identities pending deletion.

## Impact

- Supabase: a migration adding the deletion operation, the private review and image queues, the deletion record and the image tombstones. The shared `add_submission_assets` insertion gains the per-image lock and tombstone check, and `prepare-cloudinary-upload` refuses deleted identities and images being retired. One new Edge Function is added, a Cloudinary helper deletes by `asset_id` with invalidation, and `supabase/tools` gains the image cleanup and assistance tools.
- Flutter: Settings, a deletion repository and use case with the recovery token, public draft retirement and the Admin staged-asset retry path.
- Dependency: the `guest-identity-lifecycle` capability (#61) provides on-demand guest creation and the shared Auth admission used by the local session end.
- Website [`xmattjus/molise-is-webpage`](https://github.com/xmattjus/molise-is-webpage): the assistance route, the Terms and Privacy Policy updates, and the corrective redeploy procedure.
- External: Google Play Data safety and App Store Connect declarations. The website publication is shared with [TASK-60](https://app.notion.com/p/42c1b5e75aa781cf8a98ebae4f35821c), whose §11 diagnostics text must ship in the same deploy. TASK-61 owns the deletion wording.
