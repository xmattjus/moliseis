# Accessibility testing for Flutter UI

## Choose checks for the affected behavior

| Change | Automated regression | Platform verification when relevant |
| --- | --- | --- |
| New or altered control, card or filter | Assert the accessible label, role, available action and relevant state (selected, toggled or disabled). Exercise the action when behavior changed. Check target size for new or changed hit areas. | Check with the affected screen reader if a custom gesture or grouping changes how users discover or activate the control. |
| Colors, typography or responsive layout | Use the affected light or dark theme for contrast. For layout, test a representative narrow viewport and increased text scale. Scroll to essential controls and assert that they are visible and actionable. | Inspect the platform when the risk depends on OS font scaling, system appearance or native UI. |
| Form feedback, loading, errors or recovery | Assert the relevant label, error or status before and after the transition. Verify that focus and recovery actions remain usable where the change affects them. | Check the timing and wording of announcements when completing the flow depends on them. |
| Dialog, bottom sheet or navigation | Verify that the expected content and controls appear in the semantics tree. Test keyboard focus or focus restoration when affected. | Verify screen-reader traversal and where focus lands after opening, closing or navigating when those behaviors change. |

Run the closest test with `flutter test test/path/to/widget_test.dart`. Reuse
the feature's existing harness. Add shared helpers only when actual repetition
warrants them.

## Apply Flutter's built-in guidelines selectively

| Guideline | What it checks |
| --- | --- |
| `androidTapTargetGuideline` | Minimum target size of 48 × 48 logical pixels for Android. |
| `iOSTapTargetGuideline` | Minimum target size of 44 × 44 logical pixels for iOS. |
| `labeledTapTargetGuideline` | Presence of a label for semantic nodes with tap or long-press actions. Assert the expected label separately. |
| `textContrastGuideline` | Text contrast for the semantic nodes it can evaluate in the rendered test state. Verify other relevant states or backgrounds separately. |

Enable semantics before pumping the widget. Register disposal immediately so a
failed expectation still releases the handle. Await each selected guideline.
For example, use the following inside a `testWidgets` callback with the
feature's actual test harness supplied as `widgetUnderTest`:

```dart
final semantics = tester.ensureSemantics();
addTearDown(semantics.dispose);
await tester.pumpWidget(widgetUnderTest);

await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
```

These matchers inspect the rendered test view. Choose the smallest realistic
harness that exercises the affected component and use the screen when its
surroundings affect semantics, layout or contrast. The Android and iOS target
size checks can both run in the same widget test without either OS.

## Reuse existing Molise Is test patterns

- For semantics and focus, follow the button assertions in
  [unsaved_changes_dialog_test.dart](../../../../test/ui/core/ui/unsaved_changes_dialog_test.dart).
  Prefer user-facing semantics and assert properties relevant to the regression.
  `matchesSemantics` also compares unspecified boolean flags and actions
  against false. Use `isSemantics` when only a subset matters.
- For large text and reachability, see the narrow Nearby retry case in
  [empty_view_test.dart](../../../../test/ui/core/ui/empty_view_test.dart).
  Use `TextScaler.linear(2.0)` as a deterministic stress case when appropriate.
  Verify that the control can be reached and activated as well as checking for
  layout exceptions. The OS may apply nonlinear scaling.
- For an error state with an accessible label in a small image slot, see
  [image_error_placeholder_test.dart](../../../../test/ui/core/ui/media/image_error_placeholder_test.dart).

## Verify behavior that depends on the platform

Use the Android emulator or iOS Simulator where the chosen tool can observe
the behavior at issue. Use physical devices for checks that require hardware
or assistive behavior unavailable in that environment. An inspector or native
audit can check the exposed platform tree. Verify which Flutter elements it
sees before relying on its results. For an announcement or focus transition,
observe the actual screen reader along the affected interaction. Flutter
semantics and keyboard assertions establish the widget behavior exercised by
the test. Verify spoken output and screen-reader traversal separately when
they matter.

- [Flutter accessibility testing](https://docs.flutter.dev/ui/accessibility/accessibility-testing)
- [Flutter semantics matcher](https://api.flutter.dev/flutter/flutter_test/isSemantics.html)
- [Apple accessibility audits](https://developer.apple.com/documentation/accessibility/performing-accessibility-audits-for-your-app)
- [Android accessibility checks](https://developer.android.com/training/testing/espresso/accessibility-checking)
