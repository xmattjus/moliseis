# Canonical App Routing Delta

## ADDED Requirements

### Requirement: One global Admin Workspace entry

The app SHALL expose only `/admin` for Admin. Settings SHALL push it through ordinary navigation. Login and private destinations SHALL belong to the entry. Dashboard SHALL own Editor opening. Editor SHALL own Progress opening. Private destinations SHALL have no global addresses, legacy aliases or compatibility redirects.

#### Scenario: Settings opens Admin
- **WHEN** a user selects Admin from Settings
- **THEN** one Workspace opens and retains the actual Settings predecessor, regardless of auth state
- **AND** private navigation and auth changes occur inside the entry

#### Scenario: Obsolete destination
- **WHEN** startup receives an obsolete serialized Admin Login, Editor or Progress destination from an older build, or a retired path is requested directly
- **THEN** ordinary unknown-route behavior applies and private parameters confer no access or work admission

### Requirement: Admin presentation is isolated from public navigation

Admin authority changes SHALL stay inside the Workspace. The app SHALL preserve the four public branches, supported public destinations, public restoration and the existing Sync gate. Workspace landing Back SHALL follow `explicit-back-navigation`.

#### Scenario: Authority changes
- **WHEN** Admin authority changes
- **THEN** the app issues no auth-driven global navigation, refresh or public history repair
- **AND** unrelated public navigation and feedback remain independently owned

#### Scenario: Android predictive Back settles after private presentation removal
- **WHEN** an Editor or terminal Progress admits an Android predictive Back gesture and its private presentation or enclosing Workspace retires before settlement
- **THEN** the gesture remains bound to its originating presentation through commit or cancellation without delaying retirement
- **AND** settlement leaves successor and public routes, modals, authority and feedback intact
- **AND** a later independent gesture or ordinary Back follows its own current route policy

#### Scenario: Android predictive Back settles after Dashboard retirement
- **WHEN** the enclosing Workspace page admits an Android predictive Back gesture from its Dashboard landing and the Dashboard or entry retires before settlement
- **THEN** settlement leaves the surviving Workspace, successor Dashboard or public navigation intact
- **AND** the Navigator can admit subsequent ordinary Back and predictive gestures

#### Scenario: Private surface composition and Replay masking
- **WHEN** private dialogs, pickers, menus, recovery content or feedback move into the Workspace subtree
- **THEN** the existing `session-replay-privacy` classification and masking ancestors are preserved for sensitive text, contributor and location information and private assets
- **AND** deliberately public content and approved administrator context remain visible without masking the whole Workspace or changing global Replay settings

#### Scenario: Mandatory application Sync
- **WHEN** the existing Sync gate intercepts entry or replaces Workspace
- **THEN** fatal Retry and validated return follow the existing Sync policy
- **AND** a removed Workspace can return only through a fresh entry or ordinary fallback

### Requirement: Restart recovers work through a fresh Admin presentation

Workspace-era restoration SHALL recover Admin only through Home (Explore root) or the ordinary `/admin` entry with fresh authorization before a fresh Dashboard. Private routes, modals, decisions, execution and authority SHALL stay out of restoration. Obsolete serialized Admin destinations SHALL follow ordinary unknown-route behavior. Supported public startup and restoration and existing Sync interception and validated return SHALL remain unchanged.

#### Scenario: Process restarts after private work
- **WHEN** the app restarts after private work with supported restoration state produced by Workspace
- **THEN** only Home or the ordinary Workspace entry is used, subject to existing Sync behavior, without reopening private history or replaying work
- **AND** durable recovery remains available to the original account after authorization

#### Scenario: Supported public startup and restoration
- **WHEN** startup receives a supported public deep link or restores supported shell, branch or Gallery state
- **THEN** the public destination and its supported ancestry and state remain governed by the existing routing contracts, including Sync interception and validated return

#### Scenario: Process remains alive
- **WHEN** the app resumes with Workspace present and valid authority continuous
- **THEN** its eligible presentation remains available
