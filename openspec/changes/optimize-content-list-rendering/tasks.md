# Tasks

Run the tests with `TZ=Europe/Rome`, as CI does. A task is complete only when its check has been observed. Group 6 stays open until it is measured on physical hardware.

## 1. Baseline characterization (done in the planning PR)

- [x] 1.1 Pin the behavior the labelled Post action keeps: labels, heart, cancelled press, optimistic change, disabled activation and a single write, for saved and unsaved content. Verified on the unmodified widgets.
- [x] 1.2 Describe its legacy look in a separate group, marked as replaced by this change: corners and outline width for saved and unsaved content, and colours for unsaved content only. Verified on the unmodified widgets.
- [x] 1.3 Pin a cancelled press and a rejected removal of the small button. A rejected save, Undo and a failed Undo were already covered.
- [x] 1.4 Pin the 48 × 48 dp target, its independence from opening the content, and the card geometry on list rows, grid cards, Nearby cards and the carousel.
- [x] 1.5 Pin that a tap on a busy favourite target starts no second write and does not disturb the pending one on all four surfaces, and does not open the content on the three photographic ones. The list row does open it; that defect is documented in the test and fixed in 3.4.
- [x] 1.6 Pin that the favourite works on photographic cards with the image loaded, loading, failed and absent, checking what is really painted.
- [x] 1.7 Pin that the heart of the empty Favourites state is outlined and has no tap handler, tap action or button role.

## 2. Remaining baseline characterization (before any production change)

- [x] 2.1 Add a test with the real `PostSectionActionButtons` for the height of its row and of the painted buttons, and one for the height of a `HorizontalButtonList` without padding. Verify that both pass on the unmodified code.
- [x] 2.2 Take the "before" screenshots listed in 5.3 on the merge base, and keep them outside the repository.

## 3. Favourite controls (after group 2)

- [x] 3.1 Add the scrim constant to `AppColorsThemeExtension`. Verify with a theme test that white on it reaches 4.5:1 over a white background, and that the selected colour pair of the app themes is opaque and reaches 4.5:1 in light and dark.
- [x] 3.2 Replace the small favourite button with one native `IconButton` in its list and overlay presentations, following the state matrix and shapes in design.md, and move the four photographic call sites to the overlay form. Remove the switcher, the key, and the tooltip and semantics wrappers. Verify in light and dark, and after switching theme, that:
  - an unsaved list button has a transparent background and an outlined heart, and an unsaved overlay button has the scrim;
  - saved list and overlay buttons resolve to the same opaque background and heart colour, with a filled heart;
  - pressed, hovered and focused states resolve to a visible layer on both, focus adds the outline, and list corners tighten while pressed;
  - the button's element is the same before and after a toggle.
- [x] 3.3 Cover the membership table of design.md for the small and the labelled button. Verify appearance, selected semantics and activation, each separately, for: pending save, pending removal, stored save, stored removal, failed save, failed removal, pending and stored Undo, failed Undo, and another content's pending write.
- [x] 3.4 Make a disabled small button claim its taps. Verify by removing the list-row exception from the test of 1.5, so that no surface opens the content, and that the disabled button exposes no tap action.
- [x] 3.5 Extend the card tests of 1.4 and 1.6. Verify that the selected state is exposed next to the existing label, that the radius is 4 dp on standard cards and 20 dp in the carousel for saved and unsaved content, and that the unsaved button has the same scrim in all four image states. With the white image loaded, verify at least 3:1 for the usable heart from the composed colours.
- [x] 3.6 Give the labelled Post action the Expressive presentation of design.md through its `ButtonStyle`, and expose its selected state. Replace the legacy group of 1.2; the tests of 1.1 pass unchanged. Verify in light and dark, for saved and unsaved content:
  - rendered corners, container, label and icon colours, outline width and colour, and state layer at rest, hovered, focused, pressed and disabled;
  - focused and pressed together, focused and hovered together, and a cancelled press;
  - one semantic node with label, button role, enabled and selected state;
  - at least 4.5:1 for the usable label, and one line at 2× text.
- [x] 3.7 Raise the targets in `HorizontalButtonList` as described in design.md. Verify that the labelled action on the real Post row is at least 48 × 48 dp at 1× and 2× text, that a tap at its top and bottom edge changes the favourite, and that the tests of 2.1 pass unchanged.
- [x] 3.8 Show the heart of the empty Favourites state in the shared colours, without changing `EmptyView`. Verify in light and dark that it has the shared background and foreground, and that the test of 1.7 passes unchanged. Verify that `lib/ui/favourite` no longer contains `Colors.red` or `Colors.redAccent`.
- [x] 3.9 Replace the first focus ring with the one of design.md, and raise the scrim to 65%. Verify from rendered pixels, in light and dark, that:
  - the ring is whole, 3 dp thick, 2 dp from the edge inside or outside as designed, and follows the corners, for saved and unsaved list, Post and photographic buttons, also at 2× text;
  - it reaches 3:1 against both of its sides and against the same pixels without focus, at rest, hovered, pressed, and hovered and pressed, on photographs with the image loaded, loading, failed and absent;
  - it appears on keyboard focus, disappears on blur, and changes no size or position;
  - these tests fail with the first ring and with the first scrim.

  Superseded by 3.10, except for the scrim: this ring was cut at the edge of the screen, which these checks did not cover.
- [x] 3.10 Replace the ring of 3.9 with the two-colour ring inside the button described in design.md. Verify from rendered pixels, in light and dark, that:
  - both strokes are whole, in the order and widths of design.md, clear of the heart and label, for saved and unsaved list, Post and photographic buttons, and follow the corners during the press animation;
  - nothing cuts them when keyboard focus moves forwards and backwards through a list, and on the Post row at the side and bottom of the screen, at 1× and 2× text;
  - the contrast rule of design.md holds at rest, hovered, pressed, and hovered and pressed, on list and Post surfaces and on white, checked, loading, failed and absent photographs;
  - the ring disappears on blur, on touch and when the button is disabled, returns with the next key, and adds nothing to a button without focus;
  - these tests fail with the ring of 3.9, with `secondary` and `onSecondary`, and with the strokes swapped.

  Superseded by 3.11 on photographs: these checks compared both strokes with the same neighbour, so they passed where neither stood out from the colour it touches.
- [x] 3.11 On photographs, replace the two strokes with the single one of design.md, inside the button, and keep them on lists and the Post page. Verify from rendered pixels, in light and dark, that:
  - the ring of each surface is whole, in the widths, position and colours of design.md, clear of the heart and label, for saved and unsaved content, and follows the corners during the press animation;
  - nothing cuts it when keyboard focus moves forwards and backwards through a list and a sideways row of cards, and on the Post row, at 1× and 2× text;
  - the contrast rule of design.md holds between touching colours, at rest, hovered, pressed, and hovered and pressed, for saved and unsaved content, on list and Post surfaces and on white, checked, loading, failed and absent photographs;
  - the ring still reacts to blur, touch, keys and a disabled button as in 3.10;
  - these tests fail with the ring of 3.10 on photographs, also when only its contrast is checked, with the single ring at the edge or thinner, and with the single ring on lists and the Post page.

## 4. Cards and removal of the blur (after group 3)

- [x] 4.1 Show the event date of photographic cards on the scrim, with the standard card's inner radius. Point the date finder in `compact_content_accessibility_test.dart` to the new container without relaxing any assertion. Verify that the existing date, overlap and contrast tests pass at 1×, 1.5× and 2×, and that the date reaches 4.5:1 with the white image loaded.
- [x] 4.2 Remove the second box and the `Wrap` from Nearby places, the `LayoutBuilder` from the event card, and the `SizedBox` without dimensions from the place card. Keep the constructions that design.md marks as needed. Verify that the geometry, Nearby and carousel tests pass with their size assertions unchanged.
- [x] 4.3 Delete `BlurredBox`, `modalBlurEffect` and `blurredBoxBackgroundColor`, with their imports and theme test entries. Keep the weather colours. Verify that `lib`, `test` and `integration_test` contain none of these names, and that a widget test finds no `BackdropFilter` inside the favourite controls and event dates of the four surfaces, saved and unsaved.

## 5. Implementation verification (after group 4)

- [x] 5.1 Run `dart format` on the changed files, `flutter analyze` and the full autonomous suite as CI does. Verify that all pass, and that only the changes listed under Tests in design.md touched existing assertions. Repeated after 3.11.
- [x] 5.2 Run `openspec validate optimize-content-list-rendering --strict` and compare the implementation with the delta spec. Verify that each scenario has a named test or a recorded manual check. Repeated after 3.11.
- [x] 5.3 Take screenshots of the four surfaces, saved and unsaved, in light and dark, over a bright, a dark and a missing image, at 1× and 2× text. Add the focus ring on every surface, the Post action in every state of its table and the empty Favourites state in both themes. Verify legibility, nested corners and matching colours, and attach them to the PR next to those of 2.2 for the owner's visual approval.

  The owner approved them on 30 December 2026, at `bdfe6ba`. They are in a review page linked from the PR, because images could not be uploaded to it.
- [x] 5.4 On a physical Android phone, check press feedback and corner animation, the brief dimming while a favourite is stored, and one TalkBack pass over a list row, a card and the Post action. Record what was observed in the PR, and any missing check as NOT VERIFIED.

## 6. Performance acceptance on a physical device (after group 5, on the final commit)

- [x] 6.1 Implement the validity check, the acceptance rule and the gate of design.md in a script outside the repository, before measuring. Verify that it returns the outcomes of design.md for all its synthetic cases, including the UI p99 one, and rejects its invalid pairs.
- [x] 6.2 Choose and record the device, refresh rate and frame budget as design.md requires, before any acceptance run. Verify on discarded passes that the device holds that rate within the tolerance.
- [x] 6.3 Build Profile APKs of the merge base and of the final commit with the same temporary instrumentation, and record revisions, versions, device, renderer, content and favourites. Verify that they differ only by this change, and that both report every validity condition, the observed refresh rate, and raster and UI p50, p95 and p99.
- [x] 6.4 Try the gesture scripts of design.md for all six scenarios on discarded passes of the merge base, and record the final scripts, search query and Nearby place in the PR before any acceptance run. Verify that each gesture meets the conditions given there, including the landscape script, which has never been used.
- [x] 6.5 Measure the category list and full search. Verify that every pair used is valid, and that each scenario is PASSED or ALREADY WITHIN BUDGET — NO REGRESSION, with no confirmed regression on raster or UI, p99 included.
- [x] 6.6 Measure Home, the carousel, Nearby and the photographic grid in landscape at the same refresh rate. Verify that each is NO REGRESSION.
- [x] 6.7 Report in the PR the outcome of each scenario and of the gate with the figures required by design.md, and NOT VERIFIED for iOS and anything not measured. Verify that the gate is ACCEPTED. If it is OWNER DECISION, report that no material improvement was demonstrated and keep this task open until the owner accepts it explicitly. Verify that no collector, raw data or screenshot was committed.

## 7. Final review and OpenSpec lifecycle

- [ ] 7.1 Get the owner's review of the implementation, screenshots and performance outcome. Verify that TASK-16 and TASK-43 are still reported as open: this change does not complete the image acceptance of `image-presentation`.
- [ ] 7.2 After acceptance and merge authorization, sync the delta spec and archive the change. Verify with `openspec validate --all`.
