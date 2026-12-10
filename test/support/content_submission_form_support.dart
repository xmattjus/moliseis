import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Scrolls [scrollable] to the form's Invia button and returns it, so a
/// test can read whether it is enabled.
Future<FilledButton> scrollToSubmitButton(
  WidgetTester tester, {
  required Finder scrollable,
}) async {
  final button = find.widgetWithText(FilledButton, 'Invia');
  await tester.scrollUntilVisible(button, 200, scrollable: scrollable);
  return tester.widget<FilledButton>(button);
}
