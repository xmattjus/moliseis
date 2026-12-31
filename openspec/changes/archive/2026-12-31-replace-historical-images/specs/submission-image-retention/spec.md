# Spec Delta

## ADDED Requirements

### Requirement: Historical replacements keep the guarantees of copies
The replacement of a historical reference, except in the recovery of a restored database, SHALL use a new copy under a name never used before, and SHALL commit only within one hour of its creation, checked last in the transaction. Two submissions SHALL NOT share a copy, even when they shared the original. The grace periods, the schedule and the refusal of new references to upload names SHALL NOT change. A copy that is never referenced SHALL be left to the cleanup.

#### Scenario: Copy that waited too long
- **WHEN** a replacement would commit more than one hour after its copy was created
- **THEN** nothing is written, and a new copy with a new name is made and checked

#### Scenario: Original shared by two guests
- **GIVEN** submissions of two guests used one original
- **WHEN** both are replaced, and later every copy of one guest is destroyed
- **THEN** the images of the other guest still work

#### Scenario: Copy left by an interruption
- **WHEN** a session stops between a copy and its replacement, and the copy is not used
- **THEN** no row references it, and the cleanup destroys it after its own grace period

#### Scenario: Cleanup during an unfinished replacement
- **GIVEN** the references of a historical upload were replaced, and its destroy was not sent yet
- **WHEN** the scheduled cleanup destroys it
- **THEN** no reference breaks, and its retired URLs are still checked before the closure

#### Scenario: Copy put back after a restore
- **GIVEN** a restored row names its old image, its copy is more than one hour old, and the cleanup is stopped
- **WHEN** the operator follows the recovery step
- **THEN** the row holds that same copy again
