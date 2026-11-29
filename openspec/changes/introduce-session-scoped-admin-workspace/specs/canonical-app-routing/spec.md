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

A new process SHALL start at Home (Explore root) or restore the ordinary `/admin` entry through stock restoration. The restored entry SHALL require fresh authorization and start at a fresh Dashboard. Private routes, modals, decisions, execution presentation and authority SHALL stay out of restoration.

#### Scenario: Process restarts after private work
- **WHEN** the app starts in a new process after Editor or Progress was visible
- **THEN** it starts safely without reopening private history or replaying work
- **AND** durable recovery remains available to the original account after authorization

#### Scenario: Process remains alive
- **WHEN** the app resumes with Workspace present and valid authority continuous
- **THEN** its eligible presentation remains available
