# Spec Delta

## RENAMED Requirements

- FROM: `### Requirement: Restart recovers work through a fresh Admin presentation`
- TO: `### Requirement: Restart reaches Admin through a fresh presentation`

## MODIFIED Requirements

### Requirement: Restart reaches Admin through a fresh presentation

Workspace-era restoration SHALL reach Admin only through Home (Explore root) or the ordinary `/admin` entry with fresh authorization before a fresh Dashboard. Private routes, modals, decisions, execution and authority SHALL stay out of restoration. Obsolete serialized Admin destinations SHALL follow ordinary unknown-route behavior. Supported public startup and restoration and existing Sync interception and validated return SHALL remain unchanged.

#### Scenario: Process restarts after private work
- **WHEN** the app restarts after private work with supported restoration state produced by Workspace
- **THEN** only Home or the ordinary Workspace entry is used, subject to existing Sync behavior, without reopening private history or replaying work
- **AND** unsaved Admin work is lost, as defined in `editor-session-state`, and no recovery is offered

#### Scenario: Admin access cannot be verified
- **WHEN** fresh authorization fails without a definitive answer
- **THEN** the entry offers Retry and logout without stating or implying that local Admin work is kept

#### Scenario: Supported public startup and restoration
- **WHEN** startup receives a supported public deep link or restores supported shell, branch or Gallery state
- **THEN** the public destination and its supported ancestry and state remain governed by the existing routing contracts, including Sync interception and validated return

#### Scenario: Process remains alive
- **WHEN** the app resumes with Workspace present and valid authority continuous
- **THEN** its eligible presentation remains available
