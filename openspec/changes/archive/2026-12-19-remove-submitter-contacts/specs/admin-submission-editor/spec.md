# Spec Delta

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
- **WHEN** the user opens technical details
- **THEN** existing available identifiers and timestamps remain accessible under the same authorization and private-data access rules
- **AND** no contributor name or email is shown, because submissions no longer hold them
- **AND** disclosure does not grant editing, acknowledgement or mutation authority

