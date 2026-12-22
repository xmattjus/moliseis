# Spec Delta

## MODIFIED Requirements

### Requirement: Admin editor hydration cannot erase accepted work

Public detail loading SHALL be exclusive with other operations and SHALL NOT replace unsaved local fields. Unsaved fields alone SHALL NOT refuse an explicit Load. A detail response SHALL hydrate only the still-current owner and draft revision. Internal resolution refresh SHALL retain the outer operation's authority without requiring public Load admission.

#### Scenario: Public load conflicts with work

- **WHEN** Load is reserved or another editor operation is reserved
- **THEN** overlapping public Load and editor work are refused in both admission orders

#### Scenario: Draft changes during load

- **WHEN** local fields change after a detail request was admitted but before its response
- **THEN** the response cannot replace the newer draft or publish a current hydration success

#### Scenario: Load is requested with unsaved fields

- **WHEN** the operator explicitly requests a Load while the editor holds unsaved fields and nothing else blocks admission
- **THEN** the Load is admitted once and the unsaved fields remain in the editor whatever its outcome
- **AND** a successful response follows `Admin hydration preserves newer live edits` in `editor-session-state`
