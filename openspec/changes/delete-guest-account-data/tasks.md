# Tasks

## 1. Request contract and concurrent writes

- [ ] 1.1 Add private request storage and the transactional acceptance and status contract, with guest/session verification, hashed receipt, bounded status and retention. Add DB and Deno tests for role isolation, permanent or retired sessions, account override rejection, duplicate acceptance, lost acknowledgement and status after Auth retirement.
- [ ] 1.2 Coordinate acceptance with submit, upload preparation and Admin mutation boundaries. Capture authoritative submission and publication references under the established locks. Run the existing promotion and submission-idempotency DB suites and test both commit orders for new submission, upload preparation, promotion and asset edits competing with acceptance.
- [ ] 1.3 Add the protected resume and settlement operation. Persist checkpoints before deleting staging, contact details, quota state and the guest through Auth Admin. Verify both recoverable and ambiguous Auth outcomes, session and refresh-token removal, and old-token rejection for protected writes. Verify restart recovery, repeat requests, concurrent processing, stable results and continued processing when new acceptance is paused.

## 2. Media and notification cleanup

- [ ] 2.1 Record upload preparations and their expiry, including returned duplicates, and coordinate cleanup claims with all verified asset-reference writers. Test uploads completed after acceptance, an unused signed authorization, a competing reference from another account, and a duplicate lookup followed by association during cleanup. Record legacy inventory coverage and the handling of unassignable assets.
- [ ] 2.2 Resolve staging and catalog references by trusted Cloudinary identity, preserve legitimate surviving uses, and persist the outcome of destruction and applicable invalidation. Test a shared image, an exclusive staging image, a provider timeout after remote deletion and the eventual reuse of a cleared asset identity.
- [ ] 2.3 Fence new notification work and reconcile already claimed deliveries. Verify Brevo delivery and the effective backup, logs and retention behavior in Supabase, Cloudinary, Brevo and Sentry. Document the concrete treatment and expiration of any retained data, and verify completion remains pending while a required outcome is unconfirmed.

## 3. Published content and device state

- [ ] 3.1 Document and exercise the authorized review and catalog-write procedure for plain and rich text, identifying photos, captions, embedded metadata and credits. Verify that staged identifiers are available through review and later removed, factual fields and entity identity survive, and app sync replaces old data on an installation that already cached the entry.
- [ ] 3.2 Add the Settings action, confirmation and truthful status feedback on Android and iOS. Use a protected recovery receipt and verify cancel, acceptance, network ambiguity, still-pending work, resumed status and completed state in focused tests.
- [ ] 3.3 Integrate local retirement with the existing public draft and submission owner. Verify restart after a failed cleanup, in-flight persistence, removal of restoration state and staged files, preservation of favourites and settings, public catalog sync without a guest session and creation of a fresh guest on the next new contribution.

## 4. Web and operational delivery

- [ ] 4.1 On the designated website release branch, coordinate delivery of a static assistance route with the existing legal layout and a verified mailbox. Verify the public page can be discovered and used signed out and without the app. Document operator identity verification, minimum information, the handoff to backend processing and the outcome for insufficient evidence. Test that an email match alone never authorizes whole-account deletion.
- [ ] 4.2 Document and exercise the website corrective rebuild, deploy and cache procedure. Verify an older deployed detail page, listing and social metadata are replaced with corrected content. Include a safe route for any identifying slug and check that attributable historical copies under project control are addressed.
- [ ] 4.3 Coordinate public legal copy and the Google Play and App Store disclosures with TASK-60. Verify the actual signed-out links, user-facing retention and completion wording and launch cadence. Assign an operator and verify the runbook can resume pending work after a rollback or interruption.

## 5. End-to-end acceptance

- [ ] 5.1 Use two disposable guest accounts to verify isolation through request, publication review, Auth retirement and Cloudinary cleanup. Include a shared asset, an exclusively staged asset and a published entry with identifying material. Verify the old session cannot write, the other account and its legitimate asset remain usable, and the same catalog entry is readable in app and web after propagation.
- [ ] 5.2 Verify the Android and iOS flow with a dropped response, an app restart and a later backend retry independent of the app. Exercise the signed-out web path with an identifiable contribution and with insufficient proof of the guest identity. Collect evidence for completed and pending requests before enabling production intake.
