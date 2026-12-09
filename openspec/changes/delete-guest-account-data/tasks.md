# Tasks

## 1. Database and deletion function

- [ ] 1.1 Add a migration that recreates the `content_submissions.user_id` and `submission_rate_limits.user_id` foreign keys with `ON DELETE CASCADE`. In the same migration, add a private review queue with only place or event ID, creation and resolution timestamps, RLS enabled and no `anon` or `authenticated` access. Add a `supabase/tests` DB test and runner. The test verifies that deleting an Auth user removes its suggestions in every status, their asset rows and its quota record while leaving another account's data intact. Cover both commit orders for submit-versus-deletion and promotion-versus-deletion. Then run the existing submission idempotency, promotion and asset-invariant DB suites.
- [ ] 1.2 Add the authenticated deletion Edge Function, reusing the `submit-content` authentication pattern. It refuses non-anonymous and identifier-bearing requests. In order, it collects promoted IDs and candidate `public_id`s, queues the review, hard-deletes the Auth user, then rechecks references and destroys images. It answers `deleted` when the validly signed token's user no longer exists. Verify with Deno handler tests:
  - anonymous success;
  - permanent-account and missing-session rejection;
  - lost-response retry;
  - Auth failure leaving the account intact;
  - a destroy failure still reporting `deleted`;
  - an image referenced by another suggestion or by `media` being kept.
- [ ] 1.3 Add signed CDN invalidation to the shared Cloudinary destroy helper and check the signed fields in its existing tests. Make `admin-content-submissions` look up the remote image before inserting a new staged association, returning a distinct missing-image outcome. Exact replay keeps returning the existing association first. Verify with Deno tests for a missing image, an existing image and an exact replay of a destroyed image.

## 2. Cloudinary cleanup and operations

- [ ] 2.1 Add a `supabase/tools` cleanup tool. It lists images under `content_submissions/`, compares their `public_id`s with `media` and `submissions_assets` URLs ignoring version and extension, and destroys with invalidation those older than 30 days and unreferenced. It defaults to a report-only mode. Verify with a Deno test using fake Cloudinary and database clients for the age threshold, the reference matching, report-only mode and partial destroy failures. Document the cadence and owner in the tools README.
- [ ] 2.2 Add a `supabase/tools` assisted-deletion tool that takes a verified email address. It deletes suggestions with that contact email and deletes anonymous accounts whose suggestions all match through the same function logic. It refuses staff and importer accounts and prints an outcome with no unrelated data. Verify with a Deno test for full match, mixed ownership and staff or importer refusal.
- [ ] 2.3 Write the operator runbook in `supabase/tools`. It covers:
  - the email challenge;
  - processing the review queue within 30 days, including redacting plain and rich text, `media.description` and `media.author`;
  - replacing identifying photos with a new `public_id` and destroying the old one;
  - advancing `modified_at`;
  - the website redeploy, closing queue rows only after the deploy;
  - the rule against manually deleting staff or importer accounts.

  Verify by running the procedure once on a disposable entry in a local Supabase stack.

## 3. App

- [ ] 3.1 Add a domain-facing deletion repository and use case, plus a `createResultCommandNoParam` in the Settings ViewModel. Add the «Elimina i miei dati» entry in the Settings privacy section with confirmation text stating effects, durations and the web assistance link. Persist the "deletion requested" marker and reuse the original access token on retry. Verify with ViewModel and widget tests for:
  - cancel with no effect;
  - `deleted`;
  - a lost response followed by a retry reporting completion;
  - an expired token reported as unconfirmed;
  - a backend error with nothing claimed.
- [ ] 3.2 After `deleted`, discard the public draft and staged files through the existing explicit discard boundary, end the local session and run `ensureAnonymousSupabaseSession`. Resume pending cleanup at startup before the contribution form is available. Verify with tests for interrupted cleanup resumed at restart, preservation of favourites and settings, catalog sync with the fresh identity and no reuse of the old session.
- [ ] 3.3 In the Admin editor, map the missing-image association outcome to retiring the upload receipt and uploading the staged bytes again. Verify with the existing Admin staged-save tests extended by a draft whose receipt points to a destroyed image. Also confirm that ambiguous association outcomes still keep the receipt.
- [ ] 3.4 Check that app catalog rendering tolerates absent `media.author` and other author fields with a focused widget test.

## 4. Website, legal and store

- [ ] 4.1 On `xmattjus/molise-is-webpage`, add the static assistance route using the legal layout, linked from the Privacy Policy and Terms. Update:
  - Terms §8 so the licence survives deletion of the technical identity;
  - Privacy Policy §§19–20 with the immediate deletion, the 30-day review and image cleanup, and residual provider retention.

  Deploy together with the TASK-60 §11 text. Verify the signed-out route and the links on the built site, and that `ContentDetail` renders media without an author.
- [ ] 4.2 Update Google Play Data safety (account deletion URL) and App Store Connect App Privacy with owner approval. Verify that the published listings, legal pages and released app describe the same paths and durations.

## 5. End-to-end acceptance

- [ ] 5.1 On a local or disposable Supabase and Cloudinary setup, use two guest accounts with a shared image, an exclusive image and a published entry with identifying text and a photo. Delete one account from the app. Verify that:
  - the old token cannot submit;
  - the other account and the shared image remain;
  - the exclusive image is destroyed;
  - the entry is queued;
  - after review it is corrected in app sync and on a website build.
- [ ] 5.2 Verify on Android and iOS a dropped response followed by a successful retry and a restart during local cleanup. Exercise the web path once with a verified address owning one account and once with mixed ownership. Record evidence before enabling the Settings entry in a production release.
