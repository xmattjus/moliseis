import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_date_chip.dart';

/// Private callers own shared pickers; public callers keep the root owner.
void main() {
  final nested = GlobalKey<NavigatorState>();
  final present = ValueNotifier(true);
  tearDown(() => present.value = true);

  Widget app({required bool useRootNavigator}) => MaterialApp(
    home: ValueListenableBuilder<bool>(
      valueListenable: present,
      builder: (_, shown, _) => !shown
          ? const SizedBox()
          : Navigator(
              key: nested,
              onGenerateInitialRoutes: (_, _) => [
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    body: Center(
                      child: ContentSubmissionDateChip.date(
                        label: const Text('Data'),
                        onDatePicked: (_) {},
                        nowUtc: DateTime.utc(2026, 6),
                        useRootNavigator: useRootNavigator,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    ),
  );

  for (final useRoot in [false, true]) {
    testWidgets(
      'useRootNavigator=$useRoot owns its picker',
      (tester) async {
        final ios = defaultTargetPlatform == TargetPlatform.iOS;
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(app(useRootNavigator: useRoot));
        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();
        final picker = ios
            ? find.text('Seleziona una data')
            : find.byType(DatePickerDialog);
        expect(picker, findsOneWidget);
        final owner = Navigator.of(tester.element(picker));
        expect(identical(owner, nested.currentState), !useRoot);

        // Removing the private Navigator retires a privately owned picker.
        present.value = false;
        await tester.pumpAndSettle();
        expect(picker, useRoot ? findsOneWidget : findsNothing);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }
}
