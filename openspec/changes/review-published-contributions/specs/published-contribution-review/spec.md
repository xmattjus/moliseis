# Published Contribution Review

## Purpose

Remove a deleted contributor's personal data from published places and events while keeping the entries readable.

## ADDED Requirements

### Requirement: Published entries are kept and reviewed

Deletion SHALL NOT remove published places or events. Each review entry SHALL be resolved within 30 days of the deletion request. Resolution SHALL remove the contributor's personal data still carried by the entry, in title, descriptions, credits, metadata and photos, and SHALL keep objective information, the entry's identity and legitimate third-party data.

#### Scenario: Contributor named in title with a third-party photo credit

- **WHEN** a reviewed entry has the contributor's name in its title and a legitimate third-party photo credit
- **THEN** the name is removed from title, slug and social metadata while the third-party credit remains

### Requirement: Review evidence is unverified

The declared contact name and email in a review entry SHALL be treated as unverified evidence. A name that does not match it SHALL NOT be treated as third-party data on that basis alone. Identifying material the operator cannot attribute SHALL be checked before the entry closes, or recorded in its outcome.

#### Scenario: Pseudonym in the submission, real name in the description

- **WHEN** the evidence holds a pseudonym and the published description names a person who may be the contributor
- **THEN** the operator does not close the entry as third-party data without checking, and the outcome records how the name was classified

#### Scenario: Several people named in the published entry

- **WHEN** a published entry names an organizer, a photographer and a contact address
- **THEN** the operator uses the evidence to identify the contributor's data and removes only what is attributed to the contributor

### Requirement: Entries without a reference are located before acting

An entry without a reference SHALL be matched to a published entry through its search hints before any correction. When the match stays uncertain, the outcome SHALL record it and the catalog SHALL be left intact.

#### Scenario: Uncertain match

- **WHEN** the hints of an entry without a reference match no published entry with confidence
- **THEN** the operator records the uncertain outcome, changes nothing in the catalog and resolves the entry

### Requirement: Resolution clears the evidence

Resolving a review entry SHALL record the outcome and a short reason and clear the evidence and any search hints in the same update. A resolved entry SHALL hold no copy of contributed content.

#### Scenario: Entry resolved

- **WHEN** an operator resolves a review entry
- **THEN** the entry records the outcome and reason, and its evidence and hint fields are empty

### Requirement: Removed photos disappear everywhere

A removed photo SHALL be removed logically, with its URL replaced by a neutral placeholder and its description and author cleared in the same update. After removal, the removed row SHALL NOT carry the old URL. Other rows that show the same image SHALL be unaffected, and the image SHALL stay on Cloudinary until its last reference is removed. Replacing a photo SHALL NOT be part of review resolution.

#### Scenario: Cached installation

- **WHEN** an installation cached the entry with the old photo and syncs after the removal
- **THEN** the photo no longer appears

#### Scenario: Public read after removal

- **WHEN** anyone reads the removed `media` row
- **THEN** its old URL is not returned

#### Scenario: Same photo on two entries

- **WHEN** the same image is shown by two entries and only the reviewed one removes it
- **THEN** the reviewed entry loses the photo, the other keeps showing it, and the image is kept on Cloudinary until its last reference is removed

#### Scenario: Restore of the removed row

- **WHEN** the removed `media` row is later restored
- **THEN** it carries the placeholder, not the old URL

#### Scenario: Old image after removal

- **WHEN** the old image has no other reference after the removal
- **THEN** image cleanup treats it as unreferenced and destroys it within its deadline

### Requirement: Corrections reach distributed copies

A review correction SHALL reach existing app installations through sync and the website through a corrective deploy. An identifying old URL SHALL no longer be served.

#### Scenario: Distributed copies converge

- **WHEN** a reviewed entry has been corrected
- **THEN** an installation that cached it shows the corrected entry after its next successful sync, and the website serves the corrected entry and no longer serves an identifying old URL after the deploy
