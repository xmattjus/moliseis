## REMOVED Requirements

### Requirement: File intake requires an exact known durable owner
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Admin and Public storage roots remain isolated
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Publication follows verified file and descriptor commits
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Capacity deduplication and order include durable state
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Capacity context matches the accepted owner and remote context
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Reconciliation requires reliable owner knowledge
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Path and link validation preserves containment
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Exact-owner removal is idempotent and retains its parent
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Local lifecycle commits preserve retained owners
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Confirmed asset progress is durable and exact-owner
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Confirmed cleanup is item-specific and capacity remains accurate
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Field reconciliation preserves staged evidence independently
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Contradicted association confirmation cannot recreate deleted work
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).

### Requirement: Staged reconciliation failure permits exact draft recovery
**Reason**: Admin images are no longer staged durably with persisted upload and association receipts.
**Migration**: Receipts live in memory for the editor's lifetime so a Save retry skips confirmed work; legacy staged files are deleted once at upgrade (`editor-session-state`).
