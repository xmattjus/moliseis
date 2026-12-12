## REMOVED Requirements

### Requirement: Local persistence remains separate from editor integrations
**Reason**: The delivery boundary describes the retired local draft store and its durable owners.
**Migration**: The application still owns Auth, picker, navigation and Save. The live Editor retains its operation authority, and `admin-submission-save-idempotency` still defines replay and conditional Update.

### Requirement: Local identity binds exact account session and target
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Incomplete fields are immutable and losslessly checkpointed
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Effective local baseline is separate from physical durability
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Checkpoint completion confirms only its captured snapshot
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Hydration preserves unconfirmed local intent
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Hydration publication follows latest request admission
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Initialization preserves absent valid and unknown ownership
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Local actions retain activation authority
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Field persistence never retires recoverable ownership
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Confirmed identity adoption is atomic locally
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Unresolved field-write intent survives later local checkpoints
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Remote confirmation preserves newer local work
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Save and staging retain owners
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Exact field-intent settlement preserves local work
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Explicit corrected Create retains uncertain server identity
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Explicit reconciliation preserves baseline distinctions
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Reconciliation requires exact serialized local authority
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Discard cannot overwrite superseding field intent
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Explicit local selections and resume identities agree
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Auth retirement checkpoints only stable editing contexts
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Authoritative session reopen follows local persistence ordering
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Explicit Accept confirms a durable local checkpoint
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.

### Requirement: Field discard restores the current effective baseline
**Reason**: The Admin editor no longer persists drafts locally; remote Save is its only persistence.
**Migration**: Unsaved Admin work is protected only by the exit confirmation (`editor-session-state`); it is not restored after activity recreation or process death.
