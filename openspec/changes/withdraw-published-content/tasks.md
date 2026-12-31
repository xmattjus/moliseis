# Tasks

Groups 1 to 3 are one PR that deploys nothing and changes no production data. Record only counts, codes and times in the repository, the PR and #69.

## 1. Inspect and withdraw

- [ ] 1.1 Write `inspect` in `supabase/tools/withdraw_published_content.ts`, for a submission, an entry or a photo, with the private decision file. Verify with tests: the three links, a recorded line in the notes, uncertain matches by text and by image, a pending submission with a published photo, a submission without attachments, a change after the attestation, "nothing found", and that nothing is written to the database.
- [ ] 1.2 Write the transaction of `withdraw`, with the recording of images and URLs before the commit. Verify with tests: no write without `--execute` and the named project; an undecided photo of a hidden entry, a visible entry without a name, or a replacement whose plain and formatted texts differ is refused; and an image that cannot be recorded stops the withdrawal before any write.
- [ ] 1.3 Add `supabase/tests/run_published_content_withdrawal_db_test.sh` and run the real transaction there, with the existing fixtures. Verify each row of the table of the design, and:
  - an anonymous client reads nothing withdrawn, before and after `deleted_at` is cleared, on a visible entry, a hidden one and one hidden before;
  - with two connections, a promotion that commits first and one that waits, for a photo in one submission and in two;
  - a promotion after the withdrawal publishes no row for the photo, and a public replay changes nothing;
  - a stale `modified_at`, a new link and a new photo each write nothing;
  - a link in a description to the last reference of an image rolls everything back;
  - a second run changes no row, and `modified_at` stays;
  - an imported event keeps its link and is not proposed again.

## 2. Retire and check

- [ ] 2.1 Write `retire` with its gate. Verify with tests: each part of the gate refuses on its own, a managed name and another site included; an import in each state; another `asset_id` under the name; a lost answer followed by an absent, an unchanged and a different image; an interruption between the intention and the answer; and that no path sends a second destroy without a new gate.
- [ ] 2.2 Write `check`, with separate results for withdrawn, retained, waiting, verified and unresolved. Verify with tests: one network that still serves the image, or does not answer; a retained image without the confirmation of a person; a managed image before its age, after its run and after two missed runs; a pending submission that still holds the withdrawn text or photo; and an image that got a reference again.
- [ ] 2.3 Verify, with a test that captures the output of every command, errors included, that no text, URL, name, row ID, credit or credential is printed. Verify that the tests of the 2B, repair and audit tools pass without changes.

## 3. Sync and runbook

- [ ] 3.1 Extend the repository tests of places, events and media with a row withdrawn as in the design, over an older local one. Verify that no old text, credit or URL is left, that a second delivery changes nothing, that a hidden entry leaves the saved list, and that the other saved entries stay. No code of the app is expected to change; if a test fails, stop and review the design.
- [ ] 3.2 Write `supabase/tools/published_content_withdrawal_runbook.md`: authorizations, commands in order, the line in the notes with its SQL, what each result means, resuming, no manual catalog change during a retirement, how to restore an entry without its withdrawn rows, the restored database, limits on devices, and what is deleted when. Link it from the README and from the 2B runbook, and add the exclusion of the neutral URL. Verify the SQL and the restored database in the suite of 1.3: a dump from before a withdrawal, with a retained image, ends without the withdrawn material.
- [ ] 3.3 Run formatting, type checks, the suites of `supabase/functions`, `supabase/tools` and `supabase/tests` for images and promotion, and the Flutter tests of 3.1. Verify that the diff has no migration, no deployed function and no private data.

## 4. Acceptance

- [ ] 4.1 On a local stack, with a synthetic entry and two test images made for this purpose on the real account, one with a managed name and one with another name, go through the runbook. Get the authorization of the owner first for the uploads and for their destruction. Verify that a device that holds the entry loses the text and the photos after a Sync, that the unmanaged image is verified as destroyed on the three networks, and that the managed one, which no production row references, is verified after a scheduled cleanup.
- [ ] 4.2 In production, run `inspect` and a dry run of `withdraw` on one promoted submission chosen by the owner. Verify that access and counts are right and that no row changed.

## 5. Handoff

- [ ] 5.1 Update #69 with the state of change 3, and with what it leaves to the others: change 4 runs `inspect` and settles its results before it deletes private rows, sets the life of the backups and of the records, and owns the deadline; change 5 keeps the line of the notes while the material is published; change 6 can withdraw one entry or photo. Verify that it holds no private data.
- [ ] 5.2 Record in #69 that the attestation settles the 71 originals of 2B, and the owner and last date for deleting the extract from both folders (31 March 2027, or earlier when no backup from before the closure of 2B is left). The deletion does not hold back the archive.

## Workflow follow-up

- Archive this change in its own PR, after `replace-historical-images` is archived.
