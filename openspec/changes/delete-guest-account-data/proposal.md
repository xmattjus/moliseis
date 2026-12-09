# Proposal

## Why

Molise Is automatically creates an anonymous Supabase account that can own suggestions, contact details and images. App Store guideline 5.1.1(v) explicitly requires in-app deletion of automatically generated ("guest") accounts and their data, the GDPR grants erasure, and the pending legal copy on the website release branch already promises «Elimina i miei dati» and a web assistance page. [TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe) asks for both paths while keeping published places and events readable.

## What Changes

- Add «Elimina i miei dati» to the privacy section of Settings on Android and iOS. It explains the effects and the declared durations, asks for confirmation and links to web assistance.
- Delete the calling anonymous account through one authenticated Edge operation. Supabase Auth hard-deletes the user. Its suggestions in any status, asset rows and quota record follow in the same database transaction through `ON DELETE CASCADE` on the two existing user foreign keys. Sessions and refresh tokens are revoked by Auth.
- Before deletion, record only the IDs of published places and events derived from the account's suggestions in a review queue without personal data. After deletion, destroy the account's Cloudinary images that no remaining row references, with CDN invalidation.
- Add a periodic cleanup that destroys `content_submissions/` Cloudinary images that are older than 30 days and unreferenced. It covers failed destroys, uploads never submitted and historical orphans.
- Make Admin staged association refuse a new association whose Cloudinary image no longer exists. The Admin editor then uploads the image again from its staged local bytes.
- Review queued published entries within 30 days. Redact identifying text, metadata and photos, keep factual content and non-identifying contributed photos, then redeploy the website.
- Publish a web assistance page that works without the app. An operator verifies control of an email address with a challenge and runs the same deletion for matching data.
- After a confirmed deletion, discard the device's public suggestion draft and staged files through the existing explicit discard boundary, end the local session and obtain a fresh guest identity. Favourites and general settings are kept.
- Align the Terms (licence on contributed photos surviving deletion), the Privacy Policy (durations and residual retention) and the store declarations with the released behaviour.

## Capabilities

### New Capabilities

- `guest-account-deletion`: in-app and assisted deletion of the anonymous account and its data, remote image cleanup, treatment of published entries and device state.

### Modified Capabilities

- `admin-submission-save-idempotency`: adds a requirement that a new staged association needs an existing remote image.
- `admin-local-asset-staging`: an upload receipt rejected as missing remotely is retired, and the staged bytes are uploaded again.

## Impact

- Supabase: a migration on `content_submissions` and `submission_rate_limits` foreign keys plus a private review queue. There is one new Edge Function, and `admin-content-submissions` association and the shared Cloudinary destroy helper change. New tools in `supabase/tools` cover cleanup and assisted deletion.
- Flutter: Settings, a deletion repository and use case, public draft retirement, and the Admin staged-asset retry path.
- Website [`xmattjus/molise-is-webpage`](https://github.com/xmattjus/molise-is-webpage): the assistance route, the Terms and Privacy Policy updates, and the corrective redeploy procedure.
- External: Google Play Data safety and App Store Connect declarations. The website publication is shared with [TASK-60](https://app.notion.com/p/42c1b5e75aa781cf8a98ebae4f35821c), whose §11 diagnostics text must ship in the same deploy. TASK-61 owns the deletion wording.
