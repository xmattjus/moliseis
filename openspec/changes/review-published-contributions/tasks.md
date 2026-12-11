# Tasks

Tests listed under a task are written before its code. Each one targets an invariant of the design.

## 0. Decision

- [ ] 0.1 Record the owner's decision on contributors' original photos (design, Open Questions) and update the spec before implementing 2.1.

## 1. Database

- [ ] 1.1 Add the service-role resolution operation: it records outcome and reason and clears the evidence and search hints in one update. DB tests: a resolved entry has no evidence, hints or content copy; an entry without a reference resolved as uncertain leaves the catalog unchanged.
- [ ] 1.2 Add the service-role photo removal operation: `deleted_at`, neutral placeholder URL, cleared description and author in one update. DB tests: `modified_at` advances; an anonymous read of the removed row returns no old URL; a restore brings back the placeholder; with the same image on two entries, removing it from one leaves the other row intact and the image referenced until the last reference goes.

## 2. Procedure

- [ ] 2.1 Write the review section of the operator runbook: comparing the current entry with the evidence, treating evidence as unverified, checking or recording unresolved identifying material, removing personal data from title, plain and rich descriptions, `media.description` and `media.author`, locating entries without a reference through their hints and recording uncertain matches, removing photos with the operation of 1.2 (no replacement), advancing `modified_at`, redeploying the website and checking detail and list pages, slug, social metadata and that an identifying old URL is no longer served.
- [ ] 2.2 Report review entries overdue or due within the next 8 days, in the operator report of `clean-up-orphan-images` or as its own command.

## 3. Acceptance

- [ ] 3.1 On a local Supabase stack, publish an entry whose title names the contributor and whose text also names a third-party organizer, a photo credit and a contact address; delete the contributor; resolve the entry following only the runbook. Verify that title, slug and social metadata are corrected in app sync, with a cache populated beforehand, and in a website build; that third-party data remain; that the removed photo's URL is not publicly readable; and that the resolved entry holds no evidence.
