import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/ui/core/themes/app_colors_theme_extension.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';

import '../../../support/mock_logger.dart';
import '../../../support/typography_measurement_harness.dart';

void main() {
  tearDown(clearAppSnackBars);

  testWidgets('logs a no-op when the global messenger is absent', (
    tester,
  ) async {
    final logger = MockLogger();
    late BuildContext context;

    await tester.pumpWidget(
      Provider<Logger>.value(
        value: logger,
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Builder(
            builder: (innerContext) {
              context = innerContext;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    showSnackBar(context: context, textContent: 'Message');

    expect(logger.eventsOfType<SnackBarShowFailed>(), hasLength(1));
  });

  testWidgets('showSnackBar action invokes its callback', (tester) async {
    late BuildContext context;
    var actionPressed = false;

    await tester.pumpWidget(
      Provider<Logger>.value(
        value: MockLogger(),
        child: Builder(
          builder: (outerContext) => MaterialApp(
            scaffoldMessengerKey: $scaffoldMessengerKey,
            theme: AppThemeData.light(context: outerContext),
            home: Builder(
              builder: (innerContext) {
                context = innerContext;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    showSnackBar(
      context: context,
      textContent: 'Message',
      action: SnackBarAction(
        label: 'Annulla',
        onPressed: () => actionPressed = true,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla'));

    expect(actionPressed, isTrue);
  });

  testWidgets('queues feedback by default', (tester) async {
    late BuildContext context;

    await tester.pumpWidget(
      Provider<Logger>.value(
        value: MockLogger(),
        child: Builder(
          builder: (outerContext) => MaterialApp(
            scaffoldMessengerKey: $scaffoldMessengerKey,
            theme: AppThemeData.light(context: outerContext),
            home: Builder(
              builder: (innerContext) {
                context = innerContext;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    showSnackBar(
      context: context,
      textContent: 'First',
      duration: SnackBarDuration.long,
    );
    showSnackBar(
      context: context,
      textContent: 'Queued',
      duration: SnackBarDuration.long,
    );
    await tester.pumpAndSettle();

    expect(find.text('First'), findsOneWidget);
    expect(find.text('Queued'), findsNothing);
  });

  testWidgets('replacement removes current and queued feedback', (
    tester,
  ) async {
    late BuildContext context;

    await tester.pumpWidget(
      Provider<Logger>.value(
        value: MockLogger(),
        child: Builder(
          builder: (outerContext) => MaterialApp(
            scaffoldMessengerKey: $scaffoldMessengerKey,
            theme: AppThemeData.light(context: outerContext),
            home: Builder(
              builder: (innerContext) {
                context = innerContext;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    showSnackBar(
      context: context,
      textContent: 'First',
      duration: SnackBarDuration.long,
    );
    showSnackBar(
      context: context,
      textContent: 'Queued',
      duration: SnackBarDuration.long,
    );
    await tester.pump(const Duration(milliseconds: 250));

    showSnackBar(
      context: context,
      textContent: 'Replacement',
      replaceCurrent: true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('First'), findsNothing);
    expect(find.text('Queued'), findsNothing);
    expect(find.text('Replacement'), findsOneWidget);
  });

  group('accessible layout', () {
    setUpAll(loadTypographyMeasurementFont);

    const shortMessage = 'Aggiunto ai preferiti';
    const longMessage =
        "Impossibile completare l'operazione. Controlla la connessione a "
        'Internet e riprova: le modifiche non salvate verranno conservate.';

    for (final brightness in Brightness.values) {
      for (final width in [320.0, 390.0, 600.0]) {
        for (final scale in [1.0, 1.5, 2.0]) {
          testWidgets(
            'full text and action stay reachable at ${width.toInt()} dp, '
            '${scale}x, ${brightness.name}',
            (tester) async {
              final size = Size(width, 800);
              tester.view
                ..physicalSize = size
                ..devicePixelRatio = 1;
              addTearDown(tester.view.reset);
              final inputs = ValueNotifier(
                MediaQueryData(
                  size: size,
                  textScaler: TextScaler.linear(scale),
                ),
              );
              addTearDown(inputs.dispose);
              late BuildContext context;
              await tester.pumpWidget(
                Builder(
                  builder: (outerContext) => TypographyMeasurementApp(
                    mediaQuery: inputs,
                    scaffoldMessengerKey: $scaffoldMessengerKey,
                    theme: brightness == Brightness.light
                        ? AppThemeData.light(context: outerContext)
                        : AppThemeData.dark(context: outerContext),
                    home: Builder(
                      builder: (innerContext) {
                        context = innerContext;
                        return const Scaffold(body: SizedBox.shrink());
                      },
                    ),
                  ),
                ),
              );

              for (final message in [shortMessage, longMessage]) {
                for (final withAction in [false, true]) {
                  showSnackBar(
                    context: context,
                    textContent: message,
                    type: SnackBarType.error,
                    replaceCurrent: true,
                    action: withAction
                        ? SnackBarAction(label: 'Annulla', onPressed: () {})
                        : null,
                  );
                  await tester.pumpAndSettle();

                  final paragraph = tester.renderObject<RenderParagraph>(
                    find.descendant(
                      of: find.text(message),
                      matching: find.byType(RichText),
                    ),
                  );
                  expect(paragraph.didExceedMaxLines, isFalse);
                  expect(paragraph.text.toPlainText(), message);
                  expect(tester.takeException(), isNull);

                  final screen = Offset.zero & size;
                  final snackBar = tester.getRect(find.byType(SnackBar));
                  expect(screen.expandToInclude(snackBar), screen);
                  if (withAction) {
                    final action = tester.getRect(
                      find.widgetWithText(TextButton, 'Annulla'),
                    );
                    expect(snackBar.expandToInclude(action), snackBar);
                    expect(action.height, greaterThanOrEqualTo(48));
                  }
                }
              }
              await expectLater(tester, meetsGuideline(textContrastGuideline));
            },
          );
        }
      }
    }
  });

  group('action timing and semantics', () {
    Future<BuildContext> pumpApp(
      WidgetTester tester, {
      required bool accessibleNavigation,
    }) async {
      late BuildContext context;
      await tester.pumpWidget(
        Provider<Logger>.value(
          value: MockLogger(),
          child: Builder(
            builder: (outerContext) => MediaQuery(
              data: MediaQueryData(accessibleNavigation: accessibleNavigation),
              child: MaterialApp(
                scaffoldMessengerKey: $scaffoldMessengerKey,
                theme: AppThemeData.light(context: outerContext),
                home: Builder(
                  builder: (innerContext) {
                    context = innerContext;
                    return const Scaffold(body: SizedBox.shrink());
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      return context;
    }

    testWidgets('action feedback times out without accessible navigation', (
      tester,
    ) async {
      final context = await pumpApp(tester, accessibleNavigation: false);
      showSnackBar(
        context: context,
        textContent: 'Aggiunto ai preferiti',
        action: SnackBarAction(label: 'Annulla', onPressed: () {}),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.close), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Aggiunto ai preferiti'), findsNothing);
    });

    testWidgets(
      'action feedback waits for accessible navigation users and can be '
      'closed',
      (tester) async {
        final semantics = tester.ensureSemantics();
        final context = await pumpApp(tester, accessibleNavigation: true);
        showSnackBar(
          context: context,
          textContent: 'Aggiunto ai preferiti',
          action: SnackBarAction(label: 'Annulla', onPressed: () {}),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 30));

        expect(find.text('Aggiunto ai preferiti'), findsOneWidget);
        expect(
          tester.getSemantics(find.widgetWithText(TextButton, 'Annulla')),
          isSemantics(
            label: 'Annulla',
            isButton: true,
            hasTapAction: true,
            isEnabled: true,
            hasEnabledState: true,
            isFocusable: true,
          ),
        );
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));

        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(find.text('Aggiunto ai preferiti'), findsNothing);
        semantics.dispose();
      },
    );

    testWidgets('pressing a persistent action dismisses it', (tester) async {
      final context = await pumpApp(tester, accessibleNavigation: true);
      var pressed = false;
      showSnackBar(
        context: context,
        textContent: 'Aggiunto ai preferiti',
        action: SnackBarAction(
          label: 'Annulla',
          onPressed: () => pressed = true,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      expect(pressed, isTrue);
      expect(find.text('Aggiunto ai preferiti'), findsNothing);
    });

    testWidgets('feedback without action still times out', (tester) async {
      final context = await pumpApp(tester, accessibleNavigation: true);
      showSnackBar(context: context, textContent: 'Salvato');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();

      expect(find.text('Salvato'), findsNothing);
    });
  });

  group('showSnackBar action color', () {
    for (final type in SnackBarType.values) {
      testWidgets(
        '$type action label resolves to the per-type actionForeground',
        (tester) async {
          late BuildContext context;
          late AppColorsThemeExtension appColors;

          await tester.pumpWidget(
            Provider<Logger>.value(
              value: MockLogger(),
              child: Builder(
                builder: (outerContext) => MaterialApp(
                  scaffoldMessengerKey: $scaffoldMessengerKey,
                  theme: AppThemeData.light(context: outerContext),
                  home: Builder(
                    builder: (innerContext) {
                      context = innerContext;
                      appColors = innerContext.appColors;
                      return const Scaffold(body: SizedBox.shrink());
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pump();

          showSnackBar(
            context: context,
            textContent: 'Message',
            type: type,
            action: SnackBarAction(label: 'Annulla', onPressed: () {}),
          );
          await tester.pumpAndSettle();
          await tester.pump(const Duration(milliseconds: 100));

          final expected = switch (type) {
            SnackBarType.info => appColors.infoSnackBar.actionForeground,
            SnackBarType.warning => appColors.warningSnackBar.actionForeground,
            SnackBarType.error => appColors.errorSnackBar.actionForeground,
          };
          final button = tester.widget<TextButton>(
            find.ancestor(
              of: find.text('Annulla'),
              matching: find.byType(TextButton),
            ),
          );

          expect(find.text('Annulla'), findsOneWidget);
          expect(button.style?.foregroundColor?.resolve({}), equals(expected));
        },
      );
    }
  });
}
