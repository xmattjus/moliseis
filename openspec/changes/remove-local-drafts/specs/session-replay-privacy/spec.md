## MODIFIED Requirements

### Requirement: Private submission and diagnostic content is selectively protected

The application SHALL wrap private contributor identity/contact and reviewed private or unpublished submission, moderation and Debug diagnostic content in the appropriate official Replay masking components. Protection SHALL follow rendered content sensitivity, including user-authored text/assets where private, while preserving authorized UI access and useful public context. Error-triggered Replay SHALL obey the same contract.

#### Scenario: Private content is entered or restored

- **GIVEN** a reviewed classification of rendered public contribution, picker-restored Public form, confirmation/error, moderation list/editor and diagnostic-view surfaces
- **WHEN** contributor contact or classified private user-authored text, location, asset or moderation details are rendered
- **THEN** the application applies official masking boundaries to the private content while authorized users can still use/read it in the application
- **AND** adjacent deliberately public titles, dates, city, category, status and images retain useful visibility

#### Scenario: Error triggers a recording

- **GIVEN** sensitive submission, moderation or local diagnostic content is visible
- **WHEN** an error triggers Replay acquisition or flush
- **THEN** the same application masking boundaries apply; buffered recording behavior remains SDK-owned and is not newly verified here
- **AND** an event beforeSend filter is not claimed to sanitize recording pixels or payloads
