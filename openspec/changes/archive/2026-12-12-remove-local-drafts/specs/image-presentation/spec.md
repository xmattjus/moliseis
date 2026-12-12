## MODIFIED Requirements

### Requirement: ImageProvider reuse preserves framework cache and error contracts

The shared provider SHALL preserve acquisition, synchronous key resolution, key/decode error propagation and error ownership. Its immutable key SHALL distinguish source and requested target, reuse equivalent retained requests, and remain distinct from incompatible stock decodes. Failed outer entries SHALL be evicted so fresh resolution can recover.

#### Scenario: Key resolution fails

- **WHEN** an inner key fails synchronously or asynchronously
- **THEN** the failure propagates through the framework error path without a hanging future or poisoned cover key

#### Scenario: Different targets converge on the output ceiling

- **WHEN** different requested buckets produce equal bounded dimensions
- **THEN** their original requested-target outer keys remain distinct, sharing only existing URL/disk identity

#### Scenario: Same source and requested bucket

- **GIVEN** the same local picker image source or remote URL and same image decode target
- **WHEN** the consumer rebuilds with an equivalent provider
- **THEN** the image-cache identity is equal and a retained decoded image is reused without avoidable new file or network reads

#### Scenario: Source or size changes

- **WHEN** the local picker file identity or remote provider identity changes, or a network image moves into a different size bucket
- **THEN** the image-cache key changes appropriately and the corresponding content/size is decoded
- **AND** obsolete source completions do not replace the current displayed image

#### Scenario: Released exceptional working set reuses retained decodes

- **GIVEN** a clean default Flutter ImageCache, no competing entries, and 1, 5, 10 or 20 distinct 12000×1000 image identities at one 864-square or 1728-square requested target
- **WHEN** each is resolved, all consumer listeners are released, and the identical source order is revisited
- **THEN** the bounded 1728×144 outputs remain retained and the revisit requires no new decode or unnecessary file/cache-manager read
- **AND** pending/live counts return to zero after release, separately from retained bytes/entries
- **AND** larger or mixed working sets may legitimately evict entries; retention is not claimed to bound all live/native/GPU/process memory

#### Scenario: Released ordinary photographs increase decoded-cache pressure

- **GIVEN** thirty distinct 4000×3000 image identities at an 864×864 target, identical access/revisit order and the same clean default cache configuration for old fit and bounded cover
- **WHEN** each cohort resolves, releases all consumer listeners and revisits those identities
- **THEN** evidence compares decoded dimensions, estimated decoded bytes, retained/live/pending entries and revisit decode counts
- **AND** acquisition measurements distinguish cache-manager reads from HTTP sends
- **AND** increased decoded-cache eviction is evaluated against improved quality and observed physical-device behavior, without requiring thirty retained images or unconditional fit/cover cache-hit parity

#### Scenario: Underlying decode fails

- **WHEN** the wrapped file or network decoder emits an error
- **THEN** the error reaches the image display's failure handling without an unhandled Flutter framework exception
- **AND** eviction addresses the failed cover key without leaving a permanently poisoned entry that blocks a future fresh resolution
- **AND** error handling does not retain an unused stream through an extra permanent listener

#### Scenario: Cover and contain use the same source and target

- **GIVEN** a non-square source whose cover and contain decoded dimensions differ for the same target
- **WHEN** cover is resolved before contain, and the reverse order is tested independently
- **THEN** each path receives its correct actual decoded result without reusing the incompatible result
- **AND** repeated equivalent cover requests reuse their retained cover entry, and repeated equivalent contain requests reuse their retained stock entry

#### Scenario: Existing multiframe behavior survives delegation

- **WHEN** an existing supported multiframe network fixture is displayed through bounded cover and full-resolution paths
- **THEN** provider configuration and playback behavior remain equivalent to the existing dependency behavior
- **AND** evidence records bounded-cover requested dimensions separately from observed frame dimensions where supported
- **AND** existing multiframe codecs may bypass target resizing and exceed 1728 in observed output; this is a codec/backend limitation, not a different application sizing policy or a process-memory guarantee
- **AND** delegation does not freeze frames or introduce new playback functionality, manual animated-frame resizing or fallback transformations

## REMOVED Requirements

### Requirement: Local and remote image failures provide accessible empty states
**Reason**: Live picker references replace staged-path resolution. Accessible placeholders and the private-file diagnostics contract continue to apply.
**Migration**: See `Image failures show an accessible unavailable state` in this capability.

## ADDED Requirements

### Requirement: Image failures show an accessible unavailable state

Local and remote image failures, including gallery, SHALL display the known-label noninteractive image-error composition with a visible broken-image symbol and one neutral accessible description. Feedback SHALL respect slot bounds and privacy. The editor SHALL allow the user to replace an unavailable selected file by picking again. Corrupt-media decoder retry SHALL NOT be added.

#### Scenario: Local file is unreadable, absent, empty or corrupt

- **WHEN** the local thumbnail provider fails to read or decode a local picker file
- **THEN** the bounded image-error composition replaces the failed image, and its explicit label remains in the semantics tree even when visible text is omitted
- **AND** decorative icon/text semantics do not duplicate it; no arbitrary-widget string extraction or EmptyView public API addition is required
- **AND** the original failure cause and available stack remain useful in local Debug diagnostics through the existing typed logger, without a private path in the event source label
- **AND** no raw local file path is rendered or forwarded to inappropriate remote telemetry
- **AND** no retry button is added for retrying the corrupt image decoder

#### Scenario: Remote image fails in list, card, slideshow or gallery

- **WHEN** a remote image fails to load or decode
- **THEN** the same neutral image-unavailable presentation is available in every `AppNetworkImage` constructor
- **AND** the existing typed image-failure diagnostic retains local cause/stack under the established logger policy without repeated rebuild noise
- **AND** approved remote telemetry excludes full URLs, private paths and raw URL-bearing messages/stacks, without a new capture owner or remote event family
- **AND** the error does not remain a blank/black image with no user feedback
- **AND** terminal failure does not leave a consumer's loading callback or slideshow behavior stuck in an incorrect loading state

#### Scenario: Admin picker image is no longer available

- **WHEN** an Admin selected image can no longer be read from its picker file
- **THEN** the image-unavailable placeholder remains visible and the operator can replace the selected image through the picker
- **AND** reselection does not retry the failed image decoder
