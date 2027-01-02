# Proposal

## Why

The Admin carries a moderation model for a case that does not happen: several sources that describe the same event, and a source that keeps correcting an event after its import. EventiMolise is the only source. Production, read on 2026-12-30, shows that in three months:

| Function | Use in production |
| --- | --- |
| Link to an existing event, Apply an update | 0 of 25 accepted event submissions |
| Ignored sources | 0 of 331 source records |
| Proposal made again because the source changed | 0: every record has at most one submission, and every stored snapshot still equals its record |

When an event changes, the operator publishes a new one and removes the old one. The unused model still has a cost: it reaches from the database to the widgets, and it owns 5 of the 12 operations of the editor ViewModel. That class has 3,081 lines and holds the same state in several forms, so any change to it is hard. Later changes of issue #69, and the planned management of published content, would have to be built on top of it.

## What Changes

- **BREAKING** Remove from the Admin: link to an event (by search or by ID), merge preview, Apply, "Mantieni valore attuale", "Fonti ignorate" and "Riattiva fonte", and "Considera valutata anche la versione corrente della fonte". Moderation is Save, Publish and Reject. The Admin API operations and database functions behind these functions are removed with them.
- **BREAKING** The importer proposes each external event once. A later run never changes, replaces or repeats that proposal, whatever its status and whatever the source says. It can still add the first image to a proposal that never had one.
- An imported submission is rejected through the same path as any other submission.
- Remove the stored data that only served the removed functions: source snapshots, hashes, watermarks, the ignore flag and the link target. The identity of each external event and its link to the published event stay.
- Remove the one-off tools of the EventiMolise cut-over, which was completed in October 2026 and which use that data.
- Split the editor ViewModel into parts with one responsibility each, and keep each fact about the remote submission in one place. The behavior stays the same, with two corrections. First, when the editor blocks changes, it always says why. Today a block after a refused photo can appear without its message. Second, only photos that the operator reviewed are published. Today a photo change whose answer is lost can be forgotten, and then published without having been seen.

What the operator gives up: no notice when EventiMolise changes an event that was already imported. The source address stays in the submission notes.

Not in this change: editing and removing published places, events and photos in the app, cleaning the queue of expired proposals, grouping the daily copies of an event, and PR #97. They come after it.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `external-event-provenance-moderation`: each external event is proposed once. The requirements on snapshots, hashes, watermarks, linking, merge, ignore, acknowledgement and cut-over are removed.
- `submission-promotion`: publication names the reviewed photos, and is refused if the submission has others. Publishing an imported submission links its source record. The outcomes for linked sources and for acknowledgement are removed.
- `admin-submission-editor`: decisions are Save, Publish and Reject. Verification and comparison of source versions are removed. A blocked editor always explains the block.
- `command-execution-concurrency`: the Dashboard has one read and no reactivation. The editor has seven operations instead of twelve.
- `canonical-content-sync`: a future restore of an event no longer has to propose its sources again.

## Impact

- App: `lib/ui/admin/submissions/`, `lib/domain/` and `lib/data/` files of the Admin submissions, the operation names in `AppLogger`, and their tests. Nothing changes for the public app.
- Server: `admin-content-submissions`, `import-external-events`, shared modules, two migrations and the database tests. `submit-content` and the image cleanup are not affected.
- Data: the migration deletes columns. The operator exports them before it.
- Compatibility: an app without this change cannot read the Admin list of the new server. Only the operator uses the Admin, so the operator updates the app first. The photo check of the second pull request goes the other way: migration, `admin-content-submissions`, then the app.
- Dependencies: none added.
