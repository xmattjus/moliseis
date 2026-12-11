# Privacy Assistance

## Purpose

Handle privacy requests made without the app, acting only as far as the requester's evidence goes.

## ADDED Requirements

### Requirement: Assisted actions are proportional to verifiable evidence

Submitting a request through assistance SHALL NOT by itself identify the account to act on. Verifiable evidence about one suggestion SHALL allow only a manual evaluation limited to that suggestion and the data the evidence covers. In every other case, deleting an account SHALL require verifiable proof tied to that guest identity.

#### Scenario: Evidence about one suggestion

- **WHEN** a requester provides verifiable non-public evidence about one suggestion only
- **THEN** the operator evaluates that suggestion alone and does not act on the account

### Requirement: A verified address deletes only a single-address account

Proof of control of an email address, by challenge, SHALL allow deleting a guest account and its data only when that account is the only one whose suggestions carry the address and every one of its suggestions carries it. Otherwise it SHALL allow only anonymizing the contact details of suggestions that carry that address and stopping their notifications.

#### Scenario: Another account used the requester's address

- **WHEN** account A entered an address controlled by B in some suggestions and another address in others, and B completes the challenge
- **THEN** B's address is removed from A's suggestions while account A and its contributions remain

#### Scenario: App uninstalled, single address

- **WHEN** a person who uninstalled the app proves control of the only address of exactly one guest account
- **THEN** that account and its data are deleted through the account deletion operation

#### Scenario: Address shared by two accounts

- **WHEN** the verified address appears in suggestions of two guest accounts
- **THEN** neither account is deleted and the address is anonymized in both

### Requirement: Assistance neither over-identifies nor over-discloses

Assistance SHALL never delete outside the rules above and SHALL NOT require an identity document routinely. When a request cannot be linked to an account, the reply SHALL say so. No reply SHALL reveal other people's data.

#### Scenario: Request that cannot be linked to an account

- **WHEN** a person who lost the app session asks to delete their account and provides no proof tied to that guest identity, and the address-based rule does not apply
- **THEN** the operator states that the request could not be linked to an account and applies only the actions the verified evidence supports

### Requirement: Anonymization stops pending notifications

Once an anonymization commits, no status notification SHALL be admitted for the previous recipient. A notification admitted before the commit MAY still be sent, and the reply to the requester SHALL state this.

#### Scenario: Send read before anonymization

- **WHEN** the notification function has read a submission and is suspended before admitting the send, and the contact is then anonymized
- **THEN** the send is not admitted and Brevo is not called
