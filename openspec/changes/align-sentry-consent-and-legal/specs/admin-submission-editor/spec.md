## ADDED Requirements

### Requirement: Restructured surfaces preserve moderation privacy

Newly composed or moved editor surfaces SHALL preserve authorized readability and existing access boundaries for private or unpublished material. Deliberately public content and approved administrator account context SHALL retain their intended visibility.

#### Scenario: Private moderation evidence is rendered
- **WHEN** the editor renders private contributor details, unpublished material, comparison evidence, recovery details or private asset previews
- **THEN** those values remain readable only within their existing authorized scope
- **AND** Admin access, final status or publication of a related Event alone does not make the original private values public
- **AND** adjacent public content and approved administrator context retain their intended visibility

## MODIFIED Requirements

### Requirement: Verification emphasizes consequential source information
External submissions SHALL show recognizable provenance and stale-source state before resolution. Existing comparison groups SHALL emphasize meaningful differences and overwrite conflicts, with their complete underlying values accessible. Disclosure SHALL NOT conceal safety-critical warnings, required acknowledgement controls or their consequences.

#### Scenario: Stale source evidence is outside the viewport
- **WHEN** an external submission is stale and its current-source details are off-screen
- **THEN** both compact and expanded decision areas visibly indicate a newer source revision and offer a labeled accessible action "Esamina fonte aggiornata" to reveal/focus the current-source evidence
- **AND** complete displayed source values and the existing explicit acknowledgement checkbox remain accessible with acknowledgement bound to the displayed source hash
- **AND** navigation performs no mutation or automatic acknowledgement, and copy explains that resolving this proposal does not automatically acknowledge newer source revisions
- **AND** resolution without acknowledgement remains available under existing guards; no visit, reading, confirmation or acknowledgement gate is added

#### Scenario: Source context changes
- **WHEN** source state is reloaded or changes, or the activation is replaced
- **THEN** the stale indicator and navigation target reflect the current authorized source or disappear when no longer stale, without displaying a prior activation's evidence
- **AND** existing SOURCE_CHANGED refresh-and-review and explicit renewed acknowledgement rules remain effective; no checkbox selection is inferred from navigation or reload

#### Scenario: Merge preview contains an overwrite conflict
- **WHEN** a valid preview group would overwrite current editorial content
- **THEN** the persistent decision area shows an explicit accessible warning with the number of overwrite groups and an action labeled "Esamina sovrascritture" in both compact and expanded layouts
- **AND** overwrite groups appear first, prioritizing their warning and complete proposed moderated/current destination values without secondary disclosure
- **AND** complete base/source values and other comparison evidence remain accessible, and Keep Current retains its original merge-group identity and behavior
- **AND** the warning is informational: no new confirmation, per-group acknowledgement or requirement to visit conflicts changes Apply eligibility

#### Scenario: Long preview leaves overwrite evidence off-screen
- **GIVEN** a valid preview has enough comparison groups and content for an overwrite group to be outside the viewport
- **WHEN** Apply remains accessible in the persistent decision area while the conflicting comparison is off-screen
- **THEN** the overwrite-count warning and its evidence access remain visible independently of secondary-action disclosure in both layouts; when full messages cannot fit alongside usable actions, a labeled combined risk surface identifies the count and newer-source condition and immediately exposes "Esamina sovrascritture" and "Esamina fonte aggiornata"
- **AND** selecting that action reveals the current preview's first overwrite group, its warning and complete proposed moderated/current destination values for reading without secondary disclosure, with long values scrollable in full
- **AND** navigation executes neither Apply nor Keep Current and does not add an Apply admission requirement

#### Scenario: Preview invalidation or replacement changes overwrite navigation
- **WHEN** the current preview is invalidated or replaced, including replacement with no overwrite groups
- **THEN** the warning/count and navigation target update to the current valid preview or disappear when none contains overwrites
- **AND** obsolete navigation callbacks cannot reveal a retired preview or affect a replacement activation
- **AND** preview changes, rebuilds and layout changes do not automatically scroll or execute moderation

#### Scenario: Secondary metadata is disclosed
- **WHEN** the user opens contributor or technical details
- **THEN** existing available email, identifiers and timestamps remain accessible under the same authorization and private-data access rules
- **AND** disclosure does not grant editing, acknowledgement or mutation authority

### Requirement: Remediated presentation reflects current editorial meaning
The workspace SHALL render semantic comparisons and target identities from existing authorized state, without changing merge groups, command eligibility or validation ownership.

#### Scenario: Structured merge values are reviewed
- **WHEN** name, category, description, schedule or location groups contain structured, null or long values
- **THEN** proposed/current values use understandable Italian labels and complete evidence remains accessible
- **AND** differing rich and plain description representations remain distinguishable, and Keep Current receives the original group

#### Scenario: Failed Save feedback is corrected
- **WHEN** a relevant field changes after ordinary Save fails validation
- **THEN** outdated summary feedback is retired while unrelated notifications preserve meaningful feedback
- **AND** ordinary retry revalidates all existing requirements and captured continuation retains its bypass

#### Scenario: Selected Link identity changes
- **WHEN** an administrator taps a current Event candidate
- **THEN** its ID, name and municipality remain readable in verification and decision context after search-result invalidation and query changes
- **AND** manual entry, a different target or owner/activation replacement retire the captured identity; obsolete responses and callbacks cannot relabel the selected target
- **AND** the ViewModel's selected ID remains authoritative, with an unverified numeric fallback when no identity was explicitly selected, without a lookup or new eligibility condition

#### Scenario: Short decision viewport retains usable alternatives
- **WHEN** compact or expanded decisions coexist with keyboard insets and enlarged text
- **THEN** feasible layouts keep primary decisions and meaningful risks visible while reserving an editing viewport, with complete 48-pixel alternatives and isolated secondary scrolling
- **AND** when height is genuinely insufficient, a visible accessible "Decisioni" control identifies risks and opens the complete independently scrollable decision surface; primary, risk navigation and secondary targets remain sequentially reachable without requiring simultaneous visibility
- **AND** returning to content preserves form state, typed drafts and focus intent; evidence and invalid-Save navigation reveal actual reachable fields after closing that surface
- **AND** keyboard disappearance/reappearance does not unexpectedly close or reopen a deliberately selected surface

#### Scenario: Staged thumbnail rebuilds or changes owner
- **WHEN** ordinary edits, notifications or upload receipts rebuild the same selected-photo thumbnail
- **THEN** the rebuild performs no repeated file integrity I/O and retains the decode target adjusted to the device pixel ratio
- **AND** live selection, validation and upload behavior remain unchanged
- **AND** replacing the file, changing the owner or activation, or removing the photo invalidates the pending preview. An obsolete completion cannot expose another owner's media, and existing verification and private-media access boundaries continue to apply
- **AND** if the selected file is unavailable, the editor shows the error state and lets the operator replace the photo by picking again, as specified by `image-presentation`

#### Scenario: Finalized external update is reviewed
- **WHEN** an accepted or rejected external update has a missing start or comparison target
- **THEN** no instruction asks the administrator to correct its read-only fields; equivalent pending states retain their existing guidance and admission guards

## REMOVED Requirements

### Requirement: Restructured surfaces retain selective Replay classification

**Reason**
The selective masking and its widget ancestry checks served Session Replay recording, which this change retires.

**Migration**
Preserve private data handling and authorized readability under the replacement moderation privacy requirement and keep existing access and interaction tests.
