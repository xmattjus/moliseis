# Spec Delta

## MODIFIED Requirements

### Requirement: Admin editor hydration cannot erase accepted work

Public detail loading SHALL be exclusive with other operations. Unsaved fields alone SHALL NOT refuse an explicit Load. While the originating editor stays current and authorized, a Load SHALL NOT replace unsaved local fields or report them as saved. A detail response SHALL hydrate only the still-current owner and the draft revision its read began with. Internal resolution refresh SHALL retain the outer operation's authority without requiring public Load admission.

#### Scenario: Public load conflicts with work

- **WHEN** Load is reserved or another editor operation is reserved
- **THEN** overlapping public Load and editor work are refused in both admission orders

#### Scenario: Draft changes during load

- **WHEN** local fields change after the detail read has begun but before its response
- **THEN** the response cannot replace the newer draft or publish a current hydration success

#### Scenario: Load is requested with unsaved fields

- **WHEN** the operator explicitly requests a Load while the editor holds unsaved fields and nothing else blocks admission
- **THEN** the Load is admitted once
- **AND** its outcome follows the scenarios below while the same editor remains current and authorized

#### Scenario: Compatible response with earlier unsaved fields

- **WHEN** fields are already unsaved when the detail read begins, including edits made after Load admission, do not change during the read, and the response is a usable detail with an exact field token, compatible with the accepted baseline, with no unresolved write or field decision
- **THEN** the response becomes the qualifying observation and the Load succeeds
- **AND** the local fields remain in the editor as unsaved work

#### Scenario: Incompatible response with earlier unsaved fields

- **WHEN** fields are already unsaved when the detail read begins, including edits made after Load admission, do not change during the read, and the response is a usable detail with an exact field token, incompatible with the accepted baseline
- **THEN** the local fields remain unsaved and the Load does not succeed
- **AND** a pending remote submission follows `Admin conflict comparison allows a later versioned Save` in `admin-submission-editor`

#### Scenario: Load fails with unsaved fields

- **WHEN** a Load ends with an expected failure or a handled unexpected runtime failure while the editor holds unsaved fields
- **THEN** the fields remain unsaved, the failure keeps its existing kind and reporting, and only an explicit request reads again

#### Scenario: Editor retires with unsaved fields and a pending Load

- **WHEN** authority is lost or the editor is disposed while it holds unsaved fields and a Load is pending
- **THEN** the unsaved fields are discarded as `Authority loss closes editors without local preservation` in `editor-session-state` and the existing disposal rules require
- **AND** the late completion restores nothing and changes no later editor
