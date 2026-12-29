# Tasks

Run the tests with `TZ=Europe/Rome`, as CI does. Groups 1 to 4 complete the implementation. Group 5 is the performance acceptance and stays open until it is measured on physical hardware.

## 1. Fix the behavior to preserve

- [ ] 1.1 Before changing production code, add tests to `favourite_button_test.dart` for what the labelled Post action keeps: labels, icons, outline width, resting and pressed shape and disabled activation for saved and unsaved content, and the colours of the unsaved state. Verify that they pass on the unmodified code. The saved colours change in 2.4, so do not assert them here.
- [ ] 1.2 In the same file, add tests for a cancelled press and for a rejected removal, checking favourite state, label and error message. A rejected save is already covered. Verify that they pass on the unmodified code.

## 2. Favourite button (after group 1)

- [ ] 2.1 Add the scrim constant to `AppColorsThemeExtension`. Verify with a theme test that white on it reaches 4.5:1 over a white background, and that the selected colour pair of the app themes is opaque and reaches 3:1 in light and dark.
- [ ] 2.2 Replace the small favourite button with one native `IconButton` in its list and overlay presentations, following the state matrix and shapes in design.md, and move the four photographic call sites to the overlay form. Remove the switcher, the key, and the tooltip and semantics wrappers. Verify with tests in light and dark that:
  - an unsaved list button has a transparent background and an outlined heart, and an unsaved overlay button has the scrim;
  - saved list and overlay buttons resolve to the same opaque background and heart colour, with a filled heart;
  - pressed, hovered and focused states resolve to a visible layer on both, and focus adds the outline;
  - while a write is pending the pressed button already looks saved, every button is disabled with a dimmed heart, and a second tap stores nothing;
  - cancelled press, failed save, failed removal and Undo end in the correct appearance;
  - the button's element is the same before and after a toggle.
- [ ] 2.3 Extend `compact_content_accessibility_test.dart` for list row, grid card, Nearby card and carousel. Verify that the target is at least 48 × 48 dp, that a tap at its edge changes the favourite without opening the content, that the selected state is exposed next to the existing label, that the radius is 4 dp on standard cards and 20 dp in the carousel for saved and unsaved content, and that the button works while the image is loading, failed or absent.
- [ ] 2.4 Give the saved Post action the shared colours as described in design.md. Verify in light and dark that background, icon, label and outline resolve to the same pair as the small button, that a press keeps them, that a pending write already shows them with a dimmed icon and label, that the label reaches 4.5:1, and that the tests of 1.1 pass unchanged.
- [ ] 2.5 Show the heart of the empty Favourites state in the shared colours, without changing `EmptyView`. Verify in `favourite_screen_test.dart`, in light and dark, that the outlined heart has the shared background and foreground and exposes no action, and that the message is unchanged. Verify that `lib/ui/favourite` no longer contains `Colors.red` or `Colors.redAccent`.

## 3. Cards and removal of the blur (after group 2)

- [ ] 3.1 Show the event date of photographic cards on the scrim, with the standard card's inner radius. Point the date container finder in `compact_content_accessibility_test.dart` to the new container without relaxing any assertion. Verify that the existing date, overlap and contrast tests pass at 1×, 1.5× and 2×.
- [ ] 3.2 Remove the second box and the `Wrap` from Nearby places, the `LayoutBuilder` from the event card, and the `SizedBox` without dimensions from the place card. Keep the constructions that design.md marks as needed. Verify that the geometry, Nearby and carousel tests pass with their size assertions unchanged.
- [ ] 3.3 Delete `BlurredBox`, `modalBlurEffect` and `blurredBoxBackgroundColor`, with their imports and theme test entries. Keep the weather colours. Verify that a search of `lib`, `test` and `integration_test` finds none of these names, that `lib` contains no `BackdropFilter` or `ImageFilter`, and that a widget test finds no `BackdropFilter` on the four surfaces with saved and unsaved content.

## 4. Integration (after group 3)

- [ ] 4.1 Run `dart format` on the changed files, `flutter analyze` and the full autonomous suite as CI does. Verify that all pass, and that no test was removed or relaxed beyond the three reference changes in design.md.
- [ ] 4.2 Run `openspec validate optimize-content-list-rendering --strict` and compare the implementation with the delta spec. Verify that each scenario has a named test or a recorded manual check.
- [ ] 4.3 Take screenshots of the four surfaces, saved and unsaved, in light and dark, over a bright, a dark and a missing image, at 1× and 2× text. Add the Post action, saved and unsaved, and the empty Favourites state in both themes. Verify legibility, nested corners and matching favourite colours, and attach them to the PR for the owner's visual approval.
- [ ] 4.4 On a physical Android phone, check press feedback, the brief dimming while a favourite is stored, and one TalkBack pass over a list row and a card. Record what was observed in the PR, and any missing check as NOT VERIFIED.

## 5. Performance acceptance (after group 4, on the final commit)

- [ ] 5.1 Build Profile APKs of the merge base and of the final commit, and record revisions, versions, device, renderer, refresh rate, content and favourites. Verify that both builds differ only by this change.
- [ ] 5.2 Measure the category list and full search on both builds with the protocol in design.md. Verify that each meets the pass rule, and report per-run and pooled figures in the PR.
- [ ] 5.3 Measure Home, the carousel, Nearby and the photographic grid in landscape in the same way. Verify that no unexplained regression remains.
- [ ] 5.4 State the acceptance result in the PR: passed, not passed or inconclusive for each scenario, and NOT VERIFIED for iOS and anything not measured. Verify that no collector, raw data or screenshot was committed, and that TASK-16 and TASK-43 are still reported as open.

## Workflow follow-up

- Sync the delta spec and archive the change after review and acceptance.
