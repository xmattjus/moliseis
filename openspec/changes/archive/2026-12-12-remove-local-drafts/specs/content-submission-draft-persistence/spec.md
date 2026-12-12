## REMOVED Requirements

### Requirement: Draft mutations require an explicit checkpoint to persist
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Dirty state is derived from structural draft snapshots
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Each logical local submission has a stable client identity
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Valid persisted draft state and identity recover together
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Explicit discard retires a session only after persisted clear succeeds
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Supported draft recovery preserves temporal mode and civil dates
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: Temporal edits participate in structural checkpoint and captured submission
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: A submit attempt stays bound to its starting identity
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: The binding is durable before upload preparation or submission
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).

### Requirement: A draft bound to an unavailable identity can be explicitly abandoned
**Reason**: The public form no longer persists drafts locally; its work lives in memory for the editor's lifetime.
**Migration**: Unsaved work is protected by the exit confirmation and, on Android, by state restoration across activity recreation (`editor-session-state`).
