## ADDED Requirements

### Requirement: Submission persistence refuses identities pending deletion
Atomic submission persistence SHALL refuse a new submission from an identity whose deletion has been recorded, without consuming quota and without leaving any row of that identity committed. The refusal SHALL be a distinct `deletion_pending` outcome, mapped explicitly by the submission store and the Edge Function to its own response, never to the generic error or to the rate-limit response.

#### Scenario: Submit after deletion started
- **WHEN** an identity submits after its deletion data transaction committed
- **THEN** no submission, asset row or quota row of that identity exists afterwards, and the client receives the `deletion_pending` response
