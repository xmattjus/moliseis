# Design

## Context

- **Review entries.** `delete-guest-account-data` records, for each published place or event derived from a deleted account, the entry's reference, `requested_at` and, as evidence, the declared contact name and email and the submission's asset `public_id`s. Entries are service-role-only.
- **Declared data are unverified.** Submission validation accepts any name and email, so a guest may have used a pseudonym or someone else's address.
- **Sync.** Canonical sync propagates `deleted_at` transitions as tombstones and stays restore-capable; `media.url`, `description`, `author` and `deleted_at` are semantic columns that advance `modified_at`.
- **Public reads.** The `media` SELECT policy is open to everyone, including rows with `deleted_at` set.
- **Image cleanup.** `clean-up-orphan-images` treats any `media` row whose URL carries a `public_id` as a reference.
- **Website.** A static build; slugs derive from `name`, and titles feed social metadata.

## Goals / Non-Goals

**Goals.**
- Each review entry resolved within 30 days of the request.
- No identifying URL readable or restorable after a photo's removal.
- Corrections converge in cached installations and on the website.

**Non-Goals.**
- Automated redaction or an Admin catalog editor.
- Author attribution.

## Invariants

1. A resolved entry holds no evidence and no copy of contributed content.
2. A removed photo's old URL is readable from no public row and cannot return through a restore.
3. A removed photo no longer counts as a reference for image cleanup.

## Decisions

### Resolving an entry

The operator compares the evidence with the current published entry and removes the contributor's personal data still carried by it: the evidenced name or email in title or descriptions, contact details, identifying credits and contributed photos showing the contributor. Evidence is unverified, so a name that does not match is not assumed to be a third party's. Identifying material that the operator cannot attribute is checked before closing, for example by asking the requester through the help channel when one exists; when it remains unresolved, the outcome records it. Objective information, the entry's identity, legitimate third-party credits and contributed photos without personal data remain.

Resolution runs through a service-role operation that records the outcome and a short reason and clears the evidence columns in the same update.

*Alternatives considered:* reviewing before the deletion removes the submissions, which would hold the deletion open for operator work; and a full submission snapshot, which keeps far more than the review needs.

### Removing or replacing a photo

- **With a replacement**, the `media` row's URL and metadata are updated in place to the new upload, so sync and the website show the new photo.
- **Without a replacement**, a service-role operation sets `deleted_at` and, in the same update, replaces `url` with a fixed neutral placeholder URL and clears `description` and `author`.

In both cases the old `public_id` no longer appears in any `media` row, so the old image becomes unreferenced and `clean-up-orphan-images` destroys it within its deadline. Sync propagates the change through the advanced `modified_at`, public reads expose only the placeholder, and a later restore of the row brings back the placeholder, not the retired URL.

### Distributing corrections

After editing, the operator advances `modified_at` through the normal semantic update, redeploys the website and checks detail and list pages, slug, social metadata and that a renamed entry's old URL is no longer served.

## Open Questions

- **Original photos.** The plan keeps contributed photos without personal data under the licence that survives deletion. Apple's guidance on account deletion may count shared photos among the content to remove. The owner decides before implementation whether original photos are kept, removed, or kept only when they show no person and carry no identifying metadata.

## Risks / Trade-offs

- **Pseudonyms and borrowed addresses.** → Evidence is treated as unverified; unresolved identifying material is checked or recorded.
- **Operator lag.** → The 30-day deadline is tracked from `requested_at` and overdue entries appear in the operator report.
