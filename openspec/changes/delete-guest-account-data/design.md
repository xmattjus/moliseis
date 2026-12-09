# Design

## Context

The public submit and upload-preparation Edge Functions verify the Supabase user. Submission and quota foreign keys block deletion of that user. The Admin promotion RPC locks the source submission and copies catalog fields and media URLs in the same transaction. The database cascades deletion of submission asset rows. Cloudinary identities are global by digest and the same remote image can appear in the catalog or another submission.

Flutter bootstraps a guest session and stores the public draft and its local images separately. The app already syncs changes using catalog modification cursors. The [website release branch](https://github.com/xmattjus/molise-is-webpage/tree/claude/clever-babbage-o3gu21) reads the catalog at build time and emits static page content, photo credits and social metadata. A database correction alone leaves the previous deployed website serving its old snapshot.

## Goals / Non-Goals

**Goals.** Make acceptance durable, protect other accounts and shared media, and give the backend an independently recoverable path to completion. Use one backend workflow for verified in-app and assisted account requests.

**Non-Goals.** A new user login system, an author attribution feature, a general-purpose workflow engine, changes to external-import ownership, and a reset of device preferences.

## Decisions

### Accept and fence the request before retiring the identity

Use an authenticated Edge operation and a private durable request record. Derive account ownership from the live Auth user and validate guest-session eligibility, including against session retirement. A supplied receipt is a request correlation secret only. The client stores a high-entropy receipt in protected local storage before attempting acceptance. Store its digest server-side in the acceptance transaction. The status path accepts proof of that receipt and returns only coarse status, with bounded retention, abuse controls and no logging of receipt material. An unknown receipt after a transport error leaves the client unconfirmed. Reconcile or retry the same request only while the original identity is available. The status path cannot start, change or authorize an account deletion.

Use the private request state as the fence at the privileged boundaries. Serialize acceptance with submission persistence and upload intent issuance for the account. Acquire the affected submission locks before settling linkage so promotion or moderation that wins first is included in the review. Recheck deletion eligibility under the authoritative locks in mutating paths, including edits and asset associations. Define one lock order compatible with existing moderation paths and test it. Existing idempotency behavior applies to admissible requests. Keep direct table access denied and exclude permanent users and import-owned work from this guest flow.

Persist affected submission, publication and asset references before removing any source data. Review published entries and apply corrections through authorized catalog writes. Use the existing Supabase Auth Admin hard-delete boundary after the blocking application dependencies are resolved and the work record is independently recoverable. Keep retryable checkpoints before and after each external effect and reconcile an ambiguous Auth outcome through the privileged boundary. Keep the minimum support data for a bounded period, with disposal of temporary review and linkage data. An authorized operator can process pending requests, retry failures and confirm completion independently of the app. Use a protected operational entry point with a named owner and documented processing cadence for the initial release.

### Serialize Cloudinary reference creation against destruction

Persist a bounded record of successful upload preparations keyed to the guest and canonical Cloudinary identity, including duplicate lookups. Register it before returning usable upload information and use the same account fence as submit. Treat unexpired preparations as potential references. Include preexisting staged references and known in-flight preparations in cleanup, and wait through the provider's acceptance and upload-finalization window before verifying absence. Audit any previously untracked uploads separately. Global digest and timestamp alone provide insufficient evidence to assign legacy orphan ownership.

Resolve candidates by trusted Cloudinary identity across staging, active catalog media and other verified publication references. Establish a durable per-asset cleanup claim under the same asset coordination used by all relevant reference writers and upload preparation. Recheck references under that claim before Remote Destroy. Hold the claim across ambiguous remote outcomes and prevent creation of new references during that interval. Release the claim only after the outcome is resolved, so unrelated future uploads can proceed. Preserve legitimate surviving references. For identifying published media, coordinate replacement or remediation of every affected reference within the authorized scope before removing the old asset. Request applicable Cloudinary delivery invalidation, verify the resulting state, and account for configured backups and residual propagation in the completion policy.

### Correct publication in place and verify its distributed copies

Use an authorized editorial review of the linked catalog entries before discarding the information needed to identify the affected publication. Keep the place or event identity and its factual fields. Correct identifying fields including both plain and rich text, media descriptions, embedded metadata and any contributor credit. Replace the identifying image or publish a redacted version. Review licensing and third-party credits separately. Use the established modified-at and deletion markers for catalog/media changes, and use corrected media versions or URLs so a still-cached original cannot be selected by a current entry.

Record website delivery as required work for a request affected by the published site. Rebuild and deploy from the supported website branch, then verify the affected detail, list and social metadata surfaces against the corrected data. Preserve existing non-identifying public routes. Where an old slug itself identifies the person, use the same catalog identity on a safe route and remove the identifying static artifact. Include applicable cache invalidation; devices with no connection converge after successful sync.

### Retire Flutter state and provide a separate public intake

Reuse Settings and the existing submission ownership and draft cleanup boundaries. Checkpoint local retirement, wait for the local submission owner to settle or retire safely, and invalidate restorable draft state as well as ObjectBox and staged files. After acceptance, block contribution access from the retiring session even if local cleanup fails. Resume cleanup on restart. Provision a guest session on the next new contribution, and verify catalog sync, including the cursor RPC, under the public client role. Keep favourites and general settings.

For the first web release, reuse the site's legal layout and a verified assistance mailbox. Publish a direct route and link it from applicable legal and store surfaces. A privileged operator verifies the requester and records the approved scope before starting the same deletion workflow. Control of a submission email can support a request concerning verified contribution data. Full account deletion requires evidence that also binds the request to that specific guest identity. Provide a limited-scope outcome or a request for proportionate evidence when that link cannot be made. A submission ID, technical UUID or receipt used for status is insufficient by itself. The public website uses its existing read-only catalog access.

## Risks / Trade-offs

- **Notification already in delivery** → Fence new notifications, reconcile previously claimed Brevo sends, and verify applicable provider-side handling before completion.
- **Legacy orphan images** → Record the coverage gap, verify any available authoritative inventory, and handle unassignable assets through a separate review with explicit disposition. Avoid inferring ownership from an asset path.
- **Unverified provider retention** → Establish the effective Supabase, Cloudinary, Brevo and Sentry retention and recovery behavior before finalizing completion claims. Record only supported exceptions, their scope and how they expire.
- **Operational delay** → Keep pending work visible to the authorized operator, provide a recovery runbook and agree a processing cadence before release. If fulfillment cannot meet that cadence, reassess automation before exposing the action.

## Migration Plan

Deploy compatible request storage, access controls and write fencing before exposing initiation. Verify legacy app clients can still submit in the ordinary case and established admin and importer workflows retain their ownership. Stage provider and end-to-end proofs with disposable identities and images. Coordinate the production app, website and store updates with TASK-60 legal publication. If new requests must be paused, keep already-accepted requests, status and processing available until settlement. Treat account removal and public redaction as irreversible effects, including when rolling code back.
