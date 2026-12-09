# Proposal

## Why

Molise Is creates a technical Supabase account that can own suggestions, contact details and images. TASK-61 gives people a way to delete that account and its associated personal data while keeping already published places and events available in anonymized form.

## What Changes

- Add «Elimina i miei dati» to Android and iOS Settings, with confirmation, status and recovery after an interrupted request.
- Process deletion against the authenticated guest account through the backend. Retire its credentials and remove obsolete suggestions, contact details, quota records and eligible remote assets.
- Review already published contributions for identifying material. Preserve the published entries and their factual content, redact identifying text and metadata, and anonymize or replace identifying photos. Propagate changes through app sync and the static website.
- Provide a public assistance page that accepts requests without the app. Require evidence appropriate to the data being erased when the original session is unavailable.
- Clear the public suggestion draft and staged files from the initiating device. Keep device-local favourites and general settings.

## Capabilities

### New Capabilities

- `guest-account-deletion` — request and track guest-account deletion, account-data cleanup and anonymization of published contributions.

### Modified Capabilities

## Impact

- Flutter Settings, guest-session bootstrap, public submission admission and local draft storage.
- Supabase Auth, submission and moderation boundaries, media references and Cloudinary. Brevo notification delivery and provider retention need release verification.
- The [website release branch](https://github.com/xmattjus/molise-is-webpage/tree/claude/clever-babbage-o3gu21), legal copy and store disclosures are coordinated release deliverables.
- [TASK-61](https://app.notion.com/p/42c1b5e75aa781b8bcf2eb93320c93fe) defines the product scope. [TASK-60](https://app.notion.com/p/42c1b5e75aa781cf8a98ebae4f35821c) owns the pending legal-publication and diagnostics alignment.
