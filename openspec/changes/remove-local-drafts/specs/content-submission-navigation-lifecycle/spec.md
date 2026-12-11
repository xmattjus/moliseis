## REMOVED Requirements

### Requirement: Removing a dirty form route requires one explicit exit decision
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Dirty state excludes durable staged assets
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: External form boundaries checkpoint current dirty data
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: A validated submission crosses one durable single-flight transition
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Confirmed remote success retires the local session before normal success
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.

### Requirement: Subplan 3 reuses earlier hardening without claiming release readiness
**Reason**: These requirements depend on durable checkpoints, `Salva ed esci` and persisted staged assets, which no longer exist.
**Migration**: Exit confirmation, single-flight submission and in-memory reset after success are defined in `editor-session-state`.
