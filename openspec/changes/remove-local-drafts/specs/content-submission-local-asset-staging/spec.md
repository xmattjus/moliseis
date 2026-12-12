## REMOVED Requirements

### Requirement: Asset picking starts only for a durably identified draft
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Local asset lifecycle mutations are serialized across Commands
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Picker results cannot cross a draft-session rotation
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Accepted assets transfer to private session-owned staging
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Deduplication and capacity include durable session state
**Reason**: Picked images stay referenced in memory for the editor's lifetime.
**Migration**: Live and eligible recovered images follow the same limits and deduplication in `submission-image-upload`.

### Requirement: Initialization restores one coordinated durable session
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Filesystem and descriptor state reconcile deterministically
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Android lost data is acquired early and processed after restoration
**Reason**: Recovery no longer waits for durable draft and staging initialization.
**Migration**: `editor-session-state` preserves Android startup acquisition and defers intake until the Public route and account qualify.

### Requirement: Disposed ViewModels do not publish late local asset mutations
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Final rename without descriptor is an accepted narrow loss window
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Removal and discard clean persistent staged ownership
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Remote failures preserve the staged upload source
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Subplan completion is not release readiness
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Asset requests retain their admission target
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: The exact live form and image digest remain bound to an admitted removal under `Public image removal retains its exact target` in `editor-session-state`.

### Requirement: Rendered removal callbacks validate before admission
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: The mounted consumer, ViewModel, form identity, rendered index and digest checks migrate to `Public image removal retains its exact target` in `editor-session-state`.

### Requirement: Loading requests bind one initialization outcome
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Recovery eligibility cannot migrate between sessions
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Admission does not add another lifecycle queue
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Admin local storage does not consume Public picker recovery
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.

### Requirement: Public local cleanup excludes Admin owned storage
**Reason**: Picked images are no longer copied into durable private staging; they stay referenced in memory for the editor's lifetime.
**Migration**: Images returned after an Android activity recreation are recovered through `editor-session-state`; legacy staged files are removed at upgrade.
