# Proposal

## Why

TASK-60 resets remote diagnostics to OFF and gives users accurate legal links and explanations of optional reporting. At baseline `5d7e15429d7ce9a355cf50de9dd921723f9daf34`, missing settings default to ON, release builds sample Session Replay, and historical Android device logs show that a real same-process engine replacement can activate reporting after a runtime opt-in.

## What Changes

- Retire the legacy ObjectBox consent property UID and use a distinct new Boolean property defaulting to OFF, without a startup reset transaction or revision marker. Existing ON/OFF rows and fresh installs start OFF; later explicit opt-ins remain durable.
- Enforce deferred activation across Android engine replacements with a minimal native process latch (`decide`/`retire`) and preserve reporting for a process already authorized at startup. OFF persistence stays independent of native communication; the existing opt-out, shutdown feedback, and application networking guarantees are preserved. Non-atomic revocation across overlapping engines and interrupted native close are documented limitations.
- End new ordinary and error-triggered Session Replay collection on Android and iOS. Remove app masking that serves only Replay and preserve protections for remaining diagnostics and contributor data.
- Distinguish Terms acceptance from acknowledgment of reading the policy in Settings and public contribution, keeping the existing published documents. Moving the links to the production routes and coordinating the owner-approved legal text and store declarations continue in #69 (change 7).
- Keep the existing SDK and ObjectBox versions. TASK-61 account/data deletion, TASK-62 ObjectBox lifecycle reassessment, and unrelated website, tracking, and attribution changes are outside this change.

## Capabilities

### New Capabilities

- `public-legal-documents` owns public legal destinations and wording in the application and alignment with release disclosures.

### Modified Capabilities

- `sentry-consent-lifecycle` establishes defaults, the forward-only consent property replacement, the Android process latch and its accepted limitations.
- `session-replay-privacy` replaces recording and masking requirements with a prohibition on new recording.
- `application-observability` updates SDK boundaries and remaining diagnostic contracts affected by Replay removal.
- `admin-submission-editor` and `canonical-app-routing` retire Replay-only masking obligations while retaining private-data and authorized presentation boundaries.

## Impact

App surfaces are ObjectBox settings initialization, shared bootstrap, the Android host, consent reconciliation and feedback, Sentry configuration and Replay-only UI, and shared legal URL consumers. External work requires approved final text on two production routes that currently serve placeholders and owner verification of provider settings and store disclosures. Historical and follow-up Android probes establish real engine replacement and eligible Dart/native delivery after the old engine detaches. Ordinary opt-out close completed before detach; interrupted native shutdown remains an unverified residual risk assessed during bounded release acceptance.
