# Spec Delta

## ADDED Requirements

### Requirement: Import cleanup rules apply to the run that uploaded the image
The rules of this capability that forbid destroying an uploaded image SHALL bind the importer run that uploaded it. A later run MAY destroy an image with an indeterminate association only under the recovery rule of `published-image-metadata`. An upload refused for its stored format SHALL never be associated, and its destruction, which that capability defines, SHALL NOT need an association rejection.

#### Scenario: Later run finds an indeterminate image without references
- **GIVEN** an association stayed indeterminate and its run retained the image
- **WHEN** a later run finds that the image was claimed more than 24 hours earlier and that no row references it
- **THEN** the later run destroys the image, and the claim stays consumed

#### Scenario: Later run finds that the association had committed
- **GIVEN** an association committed but its response was lost
- **WHEN** a later run evaluates that image
- **THEN** the image is kept, because a row references it

#### Scenario: Stored format refused before association
- **WHEN** Cloudinary answers with a stored format that the importer refuses
- **THEN** the run that uploaded the image requests its destruction and no association, and the claim stays consumed
