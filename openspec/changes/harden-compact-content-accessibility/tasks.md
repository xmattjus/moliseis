# Tasks

## 1. Cards, Nearby and carousel

- [x] 1.1 Give Nearby event cards the ordinary width; verified by the Nearby matrix in `compact_content_accessibility_test.dart`
- [x] 1.2 Keep the date chip inside the card and let dates wrap; verified by the event cases of the same matrix
- [x] 1.3 Grow cards and allow a second line with enlarged text; verified by the grid, Nearby and live text-size tests
- [x] 1.4 Keep enlarged cards at least 280 dp wide where columns are split; verified by the narrow column tests
- [x] 1.5 Keep Nearby card height when a load error is shown with partial results; verified by the load error tests, with the empty and error views unchanged in `empty_view_test.dart`
- [x] 1.6 Fit the carousel text to its fixed viewport; verified by the carousel matrix, including landscape
- [x] 1.7 Give content without an image a dark background; verified by the rendered contrast tests in both themes

## 2. Labels and semantics

- [x] 2.1 Expose separate, correctly labelled open and favourite actions; verified by the semantics tests on all four surfaces
- [x] 2.2 Keep icons beside wrapped labels; verified by the post header matrix
- [x] 2.3 Let bottom sheet titles wrap; verified by `app_bottom_sheet_title_test.dart`

## 3. Verification

- [x] 3.1 Confirm the new tests fail on the previous implementation and pass on the new one
- [x] 3.2 Run the autonomous Flutter suite, `flutter analyze`, `openspec validate --all` and strict validation of this change

## Workflow follow-up

- Optional: explore a card with TalkBack and VoiceOver and check the largest system text size on a real phone.
