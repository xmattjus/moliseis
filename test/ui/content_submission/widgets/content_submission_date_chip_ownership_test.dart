import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_date_chip.dart';

/// Private callers own shared pickers; public callers keep the root owner.
void main() {
  final nested = GlobalKey<NavigatorState>();
  final present = ValueNotifier(true);
  var owner = true;
  final picked = <Object>[];
  tearDown(() {
    present.value = true;
    owner = true;
    picked.clear();
  });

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
                        onDatePicked: picked.add,
                        nowUtc: DateTime.utc(2026, 6),
                        useRootNavigator: useRootNavigator,
                        ownerValid: () => owner,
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
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(app(useRootNavigator: useRoot));
        await tester.tap(find.text('Data'));
        await tester.pumpAndSettle();
        final picker = find.byType(DatePickerDialog);
        expect(picker, findsOneWidget);
        final owner = Navigator.of(tester.element(picker));
        expect(identical(owner, nested.currentState), !useRoot);

        // Removing the private Navigator retires a privately owned picker.
        present.value = false;
        await tester.pumpAndSettle();
        expect(picker, useRoot ? findsOneWidget : findsNothing);
        if (useRoot) {
          // A surviving root picker cannot publish to its unmounted origin.
          await tester.tap(find.text('OK'));
          await tester.pumpAndSettle();
          expect(picked, isEmpty);
        }
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.iOS,
      }),
    );
  }

  testWidgets('owner invalidation suppresses a confirmed result', (
    tester,
  ) async {
    await tester.pumpWidget(app(useRootNavigator: false));
    await tester.tap(find.text('Data'));
    await tester.pumpAndSettle();
    owner = false;
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(picked, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
