# editor-picker-restoration Specification

## Purpose

Define live Admin picker request authority and preserve media attribution across Android interruptions. Public form recovery is defined in `editor-session-state`.

## Requirements

### Requirement: Admin retains the pinned picker integration
Admin SHALL continue using the pinned image_picker gallery selection mechanism. New-target images SHALL be held in memory by the open editor as picker file references; eligible persisted pending submissions SHALL retain immediate add behavior. No second picker dependency, native fork/channel or global media framework SHALL be introduced.

#### Scenario: Valid normal Admin selection
- **GIVEN** the exact account/session/activation is authorized before launch
- **WHEN** its gallery picker returns an eligible image under the original live request
- **THEN** new-target intake adds the image to the open editor or persisted pending intake follows the existing immediate path
- **AND** subsequent phases recheck captured authority

### Requirement: Normal Admin resume preserves original request authority
An ordinary resumed or background lifecycle transition SHALL NOT invalidate a pending Admin picker request. While captured account/session/activation remain valid, any image, cancellation or error completion SHALL be processed normally even if resume happened first. Rebuilds retaining the same activation and presentation SHALL preserve it.

#### Scenario: Resume precedes valid image completion
- **WHEN** a valid Admin request resumes before its original Future returns an image
- **THEN** the eligible image is accepted through ordinary owner-checked intake

#### Scenario: Resume precedes cancellation completion
- **WHEN** a valid Admin request resumes before its Future returns cancellation
- **THEN** cancellation settles without an asset and a later selection can be admitted

#### Scenario: Resume precedes error completion
- **WHEN** a valid Admin request resumes before its Future returns an error
- **THEN** the existing error path settles the action without a permanent application picker reservation

### Requirement: Admin restoration performs no unattributed media recovery
Admin SHALL NOT call retrieveLostData, drain the picker's cache or upload/associate lost media. After activity recreation or process death the Admin editor SHALL NOT be restored, and nothing SHALL start Save, upload or remote mutation. Images picked by Admin and lost with the activity SHALL never be imported by the public form, as defined in `editor-session-state`.

#### Scenario: Interrupted Admin media is unavailable
- **WHEN** the app returns after an Admin picker interruption
- **THEN** the Dashboard opens without a recovery offer, the interrupted image is not recovered and no remote persistence starts

### Requirement: Public ordinary feedback retains its lifecycle

Public ordinary feedback SHALL retain its finite timeout, semantic styling, action behavior, default ordering and opt-in replacement. Private retirement SHALL leave public feedback under its existing owner.

#### Scenario: Public clearing and ordinary replacement
- **WHEN** a public caller shows ordinary or replacement feedback, or clears public feedback explicitly
- **THEN** existing queue and action behavior applies, including clearing the previous Favourite Undo
- **AND** no private recovery state is consumed

### Requirement: Admin picker settlement follows native results and owner retirement

The pinned native picker SHALL provide ordinary selection and cancellation. Retirement of the originating authority, presentation or activation SHALL revoke its publication and settle only its local reservation without awaiting native completion. Local settlement SHALL confer no native cancellation or relaunch. Expected native errors SHALL use the existing error and explicit retry behavior.

#### Scenario: Originating owner retires while native selection is pending
- **WHEN** the originating authority, presentation or activation retires before the native result arrives
- **THEN** its local reservation settles even if its Future remains pending and cannot permanently block an authorized successor
- **AND** later image, cancellation or error results cannot add, upload, publish or release a successor reservation

#### Scenario: A1 cannot revive after A to B to A
- **WHEN** A1 is retired, B activates, A2 activates and A1 completes late
- **THEN** originating activation checks reject A1 despite equal account, session and target

#### Scenario: Native state still reports already active
- **WHEN** a separately requested selection receives `already_active`
- **THEN** the existing error path settles the attempt and later explicit retry remains available without an application-owned lockout
- **AND** no automatic retry or relaunch is scheduled
