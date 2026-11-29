# Canonical App Routing Delta

## ADDED Requirements

### Requirement: One global Admin Workspace entry

The app SHALL expose only `/admin` for Admin. Settings SHALL push it through ordinary navigation. Login and private destinations SHALL belong to the entry. Dashboard SHALL own Editor opening. Editor SHALL own Progress opening. Private destinations SHALL have no global addresses, legacy aliases or compatibility redirects.

#### Scenario: Settings opens Admin
- **WHEN** a user selects Admin from Settings
- **THEN** one Workspace opens and retains the actual Settings predecessor, regardless of auth state
- **AND** private navigation and auth changes occur inside the entry

#### Scenario: Obsolete destination
- **WHEN** an old Admin Login, Editor or Progress path is requested
- **THEN** ordinary unknown-route behavior applies and private parameters confer no access or work admission

### Requirement: Admin presentation is isolated from public navigation

Admin authority changes SHALL stay inside the Workspace. The app SHALL preserve the four public branches, supported public destinations, public restoration and the existing Sync gate. Workspace landing Back SHALL follow `explicit-back-navigation`.

#### Scenario: Authority changes
- **WHEN** Admin authority changes
- **THEN** the app issues no auth-driven global navigation, refresh or public history repair
- **AND** unrelated public navigation and feedback remain independently owned

#### Scenario: Mandatory application Sync
- **WHEN** the existing Sync gate intercepts entry or replaces Workspace
- **THEN** fatal Retry and validated return follow the existing Sync policy
- **AND** a removed Workspace can return only through a fresh entry or ordinary fallback

### Requirement: Restart recovers work through a fresh Admin presentation

Restoration of a previous Admin presentation SHALL recover through Home (Explore root) or the stock `/admin` entry with fresh authorization and a fresh Dashboard. Private routes, modals, decisions, execution presentation and authority SHALL stay out of restoration. Supported public startup, deep links, shell, branch and Gallery restoration, and existing Sync interception and validated return SHALL remain unchanged.

#### Scenario: Process restarts after private work
- **WHEN** stock startup would restore a previous Admin Editor or Progress presentation
- **THEN** only Home or the ordinary Workspace entry is used, subject to existing Sync behavior, without reopening private history or replaying work
- **AND** durable recovery remains available to the original account after authorization

#### Scenario: Supported public startup and restoration
- **WHEN** startup receives a supported public deep link or restores supported shell, branch or Gallery state
- **THEN** the public destination and its supported ancestry and state remain governed by the existing routing contracts, including Sync interception and validated return

#### Scenario: Process remains alive
- **WHEN** the app resumes with Workspace present and valid authority continuous
- **THEN** its eligible presentation remains available
