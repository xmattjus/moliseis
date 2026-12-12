## REMOVED Requirements

### Requirement: Durable submission attempt
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Submission attempt owns its session
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Finalization-only retry after success
**Reason**: A submission attempt no longer starts from a durable checkpoint and local finalization no longer clears persisted state, so it cannot fail and needs no retry.
**Migration**: Attempt capture and in-memory reset after success are defined in `editor-session-state`; captured remote work keeps the rules of `Remote work uses captured state`.

### Requirement: Immediate retry availability is derived from authoritative submission state
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.

### Requirement: Retry and recovery preserve submission lifecycle invariants
**Reason**: The old requirement includes durable finalization and a local-only retry that are removed.
**Migration**: The open form ends an acknowledged attempt with an in-memory reset. Progress observes the live attempt without owning form changes or offering an immediate retry, as defined in `editor-session-state`.
