## ADDED Requirements

### Requirement: Admin Workspace presentation stays isolated from public navigation

Admin authority changes SHALL stay inside the Workspace. The app SHALL preserve the four public branches, supported public destinations, public restoration and the existing Sync gate. Workspace landing Back SHALL follow `explicit-back-navigation`.

#### Scenario: Authority changes
- **WHEN** Admin authority changes
- **THEN** the app issues no auth-driven global navigation, refresh or public history repair
- **AND** unrelated public navigation and feedback remain independently owned

#### Scenario: Android predictive Back settles after private presentation removal
- **WHEN** an Editor or terminal Progress admits an Android predictive Back gesture and its private presentation or enclosing Workspace retires before settlement
- **THEN** the gesture remains bound to its originating presentation through commit or cancellation without delaying retirement
- **AND** settlement leaves successor and public routes, modals, authority and feedback intact
- **AND** a later independent gesture or ordinary Back follows its own current route policy

#### Scenario: Android predictive Back settles after Dashboard retirement
- **WHEN** the enclosing Workspace page admits an Android predictive Back gesture from its Dashboard landing and the Dashboard or entry retires before settlement
- **THEN** settlement leaves the surviving Workspace, successor Dashboard or public navigation intact
- **AND** the Navigator can admit subsequent ordinary Back and predictive gestures

#### Scenario: Private surface composition preserves authorized visibility
- **WHEN** private dialogs, pickers, menus, recovery content or feedback move into the Workspace subtree
- **THEN** sensitive text, contributor and location information and private assets remain within their existing authorized presentation scope
- **AND** deliberately public content and approved administrator context retain their intended visibility

#### Scenario: Mandatory application Sync
- **WHEN** the existing Sync gate intercepts entry or replaces Workspace
- **THEN** fatal Retry and validated return follow the existing Sync policy
- **AND** a removed Workspace can return only through a fresh entry or ordinary fallback

## REMOVED Requirements

### Requirement: Admin presentation is isolated from public navigation

**Reason**
The replacement keeps the routing contract and names the private surface scenario for its authorized visibility behavior.

**Migration**
Use the replacement Admin Workspace presentation requirement. Existing navigation, restoration, Sync and authorization rules continue to apply.
