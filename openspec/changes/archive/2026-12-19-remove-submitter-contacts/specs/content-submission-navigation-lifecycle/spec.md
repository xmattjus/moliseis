# Spec Delta

## MODIFIED Requirements

### Requirement: The Public form presents its authoritative session
On a logical submission identity change, the form SHALL rebuild its controls from its authoritative in-memory snapshot or authorized Android restoration. Presentation SHALL preserve exact values, including nullable and temporal fields, without replaying old edits. Dirty state SHALL reflect the open form's fields and selected images.

#### Scenario: Late empty restoration leaves the form clean
- **GIVEN** the screen is mounted while Android restoration is pending with an initial identity
- **WHEN** valid restoration adopts an empty form snapshot with absent nullable fields
- **THEN** the empty snapshot remains clean, absent values remain absent and Back exits without confirmation

#### Scenario: Mixed recovered values remain exact
- **WHEN** recovery adopts a different identity containing both populated and absent fields
- **THEN** the form presents those values exactly without synthesizing edits, replacing absent values, or writing a durable copy

#### Scenario: Retirement beneath progress preserves the fresh snapshot
- **GIVEN** the real form screen remains mounted beneath progress
- **WHEN** submit is acknowledged and the live form resets
- **THEN** the new identity's canonical fresh snapshot remains empty and clean before navigation, without values or edits replayed from the submitted session

#### Scenario: Successful Home uses the clean exit policy
- **WHEN** the user activates `Torna alla home` after the in-memory reset
- **THEN** Home is reached without an unsaved-changes dialog or another identity rotation

#### Scenario: Back and new suggestion reveal only the fresh session
- **WHEN** Back or `Nuovo suggerimento` removes progress after the in-memory reset
- **THEN** the revealed form presents the fresh session, including empty content fields, unchecked terms and fresh temporal controls, without an unsaved-changes indicator or additional lifecycle work

#### Scenario: Recovered content values cannot return after retirement
- **GIVEN** a recovered session originally has populated content fields
- **WHEN** that session is submitted successfully and retired
- **THEN** neither the next form nor its presentation reintroduces those original values

#### Scenario: Real same-session edits remain observable
- **WHEN** the user changes a field while the active identity is unchanged
- **THEN** the existing edit updates the live form and structural difference from its initial in-memory state continues to control dirty state and exit confirmation
