## REMOVED Requirements

### Requirement: Asset picking starts only for a durably identified draft
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Local asset lifecycle mutations are serialized across Commands
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Picker results cannot cross a draft-session rotation
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Accepted assets transfer to private session-owned staging
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Deduplication and capacity include durable session state
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Initialization restores one coordinated durable session
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Filesystem and descriptor state reconcile deterministically
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Android lost data is acquired early and processed after restoration
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Disposed ViewModels do not publish late local asset mutations
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Final rename without descriptor is an accepted narrow loss window
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Removal and discard clean persistent staged ownership
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Remote failures preserve the staged upload source
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Subplan completion is not release readiness
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Asset requests retain their admission target
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Rendered removal callbacks validate before admission
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Loading requests bind one initialization outcome
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Recovery eligibility cannot migrate between sessions
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Admission does not add another lifecycle queue
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Admin local storage does not consume Public picker recovery
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.

### Requirement: Public local cleanup excludes Admin owned storage
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are deleted once at upgrade.
