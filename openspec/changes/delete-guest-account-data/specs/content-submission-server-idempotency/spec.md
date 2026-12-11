## ADDED Requirements

### Requirement: Submission persistence refuses identities pending deletion
Atomic submission persistence SHALL refuse a new submission from an identity whose deletion has been recorded, without consuming quota and without leaving any row of that identity committed. The refusal SHALL use an established failure outcome.

#### Scenario: Submit after deletion started
- **WHEN** an identity submits after its deletion data transaction committed
- **THEN** no submission, asset row or quota row of that identity exists afterwards
