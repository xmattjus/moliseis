# Explicit Back Navigation Delta

## ADDED Requirements

### Requirement: Eligible standalone Back requests Home at Explore root

An eligible ordinary source without a predecessor SHALL request Home (Explore root), subject to existing router admission and redirects. A source
already at Home (Explore root) SHALL make no request.

#### Scenario: The visible Back control is tapped on a standalone Workspace landing

- **WHEN** the Admin Workspace landing is the only page and explicit Back is used
- **THEN** the app reaches Home (Explore root) without an empty navigation
  configuration or a navigation assertion

#### Scenario: The Workspace was pushed above Settings

- **WHEN** eligible Back is activated on the Workspace landing, whether it shows Login or Dashboard
- **THEN** it returns to the exact retained Settings Route and state

#### Scenario: A standalone ordinary source has a retained Explore detail

- **WHEN** the source makes an eligible fallback request
- **THEN** it reaches Explore root even if Explore retains a deeper page,
  subject to the normal router admission and redirects

#### Scenario: Explore is already displayed at its root

- **WHEN** the ordinary decision is evaluated at Home (Explore root) with
  no predecessor
- **THEN** it leaves Explore and its navigation state in place

### Requirement: Error companion controls share ordinary departure

Leading and text Back controls on the same error SHALL use the same
departure policy. Matched ordinary errors SHALL follow their owning routes.
Unmatched errors SHALL require the current displayed root error source.

#### Scenario: An ordinary unmatched error is shown

- **WHEN** the eligible error is shown as an imperative Page above a
  predecessor or as a standalone first root Page
- **THEN** either control returns to the actual predecessor or requests
  Home (Explore root) according to the ordinary policy
- **AND** a covered or obsolete error activation makes no request

### Requirement: Feature and platform Back retain independent ownership

A supplied feature callback SHALL fully replace the ordinary decision and
remain callable without GoRouter where supported. Existing feature policies,
visibility and results, Gallery presentation lifecycle and platform Back
ownership SHALL be preserved.

#### Scenario: A feature uses an override

- **WHEN** a protected or local feature activates its custom Back
- **THEN** only that callback runs and its existing departure policy applies

#### Scenario: Gallery closes through ordinary Back

- **WHEN** eligible ordinary Back closes Gallery and reveals its predecessor
- **THEN** Gallery's existing presentation owner decides reservation release
  and autoplay based on the physical lifecycle

#### Scenario: System Back or a native gesture runs

- **WHEN** the platform requests or cancels Back
- **THEN** existing eligibility and behavior apply without the ordinary
  explicit Home (Explore root) fallback

## REMOVED Requirements

### Requirement: Eligible standalone Back requests canonical Explore

**Reason**: The Workspace landing replaces both global Login cases.
**Migration**: Apply the Eligible standalone Back requests Home at Explore root requirement.

### Requirement: Error companion controls use the same departure policy

**Reason**: The global Admin diagnostic and protected replacement cases are retired.
**Migration**: Apply the Error companion controls share ordinary departure requirement.

### Requirement: Feature and platform departures retain ownership

**Reason**: The former global Dashboard source qualification no longer applies.
**Migration**: Apply the Feature and platform Back retain independent ownership requirement.
