# public-legal-documents Specification

## Purpose

Make the current Molise Is legal documents accessible through the public app and keep release disclosures consistent with application behavior.

## Requirements

### Requirement: Legal documents open at public production destinations

Settings and public contribution SHALL link to the current published Molise Is Privacy Policy and Terms through the shared external URL mechanism. Both documents SHALL be readable without signing in. Contribution links SHALL follow the Public form's active launch and restoration contract.

#### Scenario: A user opens a legal document

- **WHEN** a signed-out user opens the Privacy Policy or Terms from Settings or activates the corresponding public contribution link
- **THEN** the shared launcher opens the matching HTTPS production document without requiring a sign-in
- **AND** the contribution form retains its applicable launch failure handling and restoration behavior

### Requirement: Terms acceptance and policy acknowledgment convey distinct meanings

The public contribution form SHALL clearly distinguish acceptance of the Terms from acknowledgment of reading the Privacy Policy. The acknowledgment SHALL NOT be represented as blanket consent to personal-data processing or authorization of error diagnostics. The existing submission and form lifecycle contracts SHALL continue to apply.

#### Scenario: A contributor reviews the submission checkbox

- **WHEN** the contributor reads or toggles the existing checkbox
- **THEN** acceptance applies to the Terms, the Privacy Policy is presented for acknowledgment, and the two documents are individually actionable
- **AND** the action does not change diagnostic consent or add a new submission field

### Requirement: Release disclosures reflect optional diagnostics

The published Privacy Policy and relevant store disclosures SHALL accurately describe the release's diagnostic collection and applicable data handling. The Terms SHALL reference the current Privacy Policy.

#### Scenario: Owner prepares the release

- **WHEN** the release and its legal and store metadata are approved
- **THEN** disclosures distinguish optional diagnostics from discontinued new Replay recording and substantiate any statements about providers and historical handling
- **AND** the production documents contain approved substantive text and the store privacy links point to the current policy
