## MODIFIED Requirements

### Requirement: Auth revocation withdraws the editor and its exit decision

Authority loss SHALL immediately revoke private effects. The authorized subtree and its private surfaces SHALL retire together on reconciliation or mandatory removal. Withdrawal SHALL never wait for consent, persistence or physical work. The retired editor SHALL discard unsaved state without saving a local copy.

#### Scenario: Private Flutter surface belongs to its originating presentation
- **WHEN** a private Admin presentation opens a Flutter modal route, dialog, picker, popup, menu or overlay
- **THEN** it belongs to the appropriate private presentation owner and retires with that owner without exposing content, input, focus, semantics or obsolete effects
- **AND** route-backed surfaces dismiss through their actual owning route or dialog context, and other surfaces dismiss through their presentation owner
- **AND** this includes location/coordinate, Material date/time pickers, and moderation, photo removal and dirty-exit dialogs
- **AND** shared public callers retain their presentation and Navigator ownership, and the external native image picker retains its separate request and settlement contract

#### Scenario: Logout with an open exit dialog or entered work
- **WHEN** retirement overtakes an open modal, pending exit decision, gesture or admitted operation
- **THEN** old callbacks have no authority and outgoing layers expose no retired content, controls or feedback after reconciliation
- **AND** already-entered work follows its original settlement contract. Removal of only a child surface keeps the live editor and its work under the existing rules
- **AND** recapturing Admin authority opens a fresh editor from remote state without restoring discarded local work
