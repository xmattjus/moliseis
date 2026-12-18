// Test readability benefits from redundant argument values.
// ignore_for_file: avoid_redundant_argument_values

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' as intl;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/utils/extensions/date_time_extensions.dart';

import '../../../../support/fixtures.dart';

void main() {
  setUpAll(() async {
    await initializeDateFormatting('en');
    await initializeDateFormatting('it');
  });

  group('EventFormattedDateTime', () {
    Future<void> pumpDateTime(
      WidgetTester tester,
      Event event, {
      Locale locale = const Locale('en'),
      bool alwaysUse24HourFormat = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: const <Locale>[Locale('en'), Locale('it')],
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(390, 844),
              alwaysUse24HourFormat: alwaysUse24HourFormat,
            ),
            child: Scaffold(body: EventFormattedDateTime(event: event)),
          ),
        ),
      );

      await tester.pumpAndSettle();
    }

    testWidgets('all-day Rome date has no synthetic clock or duration', (
      tester,
    ) async {
      await pumpDateTime(
        tester,
        makeEvent(allDay: true, startDate: DateTime.utc(2026, 3, 28, 23)),
        alwaysUse24HourFormat: true,
      );
      expect(find.text('29 March'), findsOneWidget);
      expect(find.textContaining('00:00'), findsNothing);
      expect(find.text('24 ore'), findsNothing);
      expect(find.text('Tutto il giorno'), findsNothing);
      await pumpDateTime(
        tester,
        makeEvent(startDate: DateTime.utc(2026, 3, 28, 23)),
        alwaysUse24HourFormat: true,
      );
      expect(find.text('00:00'), findsOneWidget);
    });

    testWidgets('renders single-day event with one date and one time', (
      tester,
    ) async {
      final event = makeEvent(startDate: DateTime(2026, 4, 10, 10, 15));

      await pumpDateTime(tester, event);

      final month = intl.DateFormat.MMMM('en').format(event.startDate);
      final time = _formatTimeOfDay(tester, event.startDate);

      expect(find.text('${event.startDate.day} $month'), findsOneWidget);
      expect(find.text(time), findsOneWidget);
    });

    testWidgets('renders a UTC instant on its Europe/Rome calendar day', (
      tester,
    ) async {
      final event = makeEvent(startDate: DateTime.utc(2026, 1, 10, 23, 30));

      await pumpDateTime(tester, event, alwaysUse24HourFormat: true);

      expect(find.text('11 January'), findsOneWidget);
      expect(find.text('00:30'), findsOneWidget);
    });

    testWidgets('renders same-day event range with start time', (tester) async {
      final event = makeEvent(
        startDate: DateTime(2026, 4, 10, 10, 15),
        endDate: DateTime(2026, 4, 10, 12, 45),
      );

      await pumpDateTime(tester, event);

      final month = intl.DateFormat.MMMM('en').format(event.startDate);
      final startTime = _formatTimeOfDay(tester, event.startDate);

      expect(find.text('${event.startDate.day} $month'), findsOneWidget);
      expect(find.text(startTime), findsOneWidget);
    });

    testWidgets('renders time range when minutes differ in same hour', (
      tester,
    ) async {
      final event = makeEvent(
        startDate: DateTime(2026, 4, 10, 10, 15),
        endDate: DateTime(2026, 4, 10, 10, 45),
      );

      await pumpDateTime(tester, event);

      final startTime = _formatTimeOfDay(tester, event.startDate);

      expect(find.text(startTime), findsOneWidget);
    });

    testWidgets('uses 24-hour time format when requested by MediaQuery', (
      tester,
    ) async {
      final event = makeEvent(
        startDate: DateTime(2026, 4, 10, 13, 5),
        endDate: DateTime(2026, 4, 10, 14, 10),
      );

      await pumpDateTime(tester, event, alwaysUse24HourFormat: true);

      final startTime = _formatTimeOfDay(
        tester,
        event.startDate,
        alwaysUse24HourFormat: true,
      );

      expect(find.text(startTime), findsOneWidget);
    });

    testWidgets('applies custom icon and text colors', (tester) async {
      const iconColor = Color(0xFF123456);
      const textColor = Color(0xFF654321);

      final event = makeEvent(startDate: DateTime(2026, 4, 10, 10, 15));

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(390, 844)),
            child: Scaffold(
              body: EventFormattedDateTime(
                event: event,
                iconColor: iconColor,
                textColor: textColor,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final month = intl.DateFormat.MMMM('en').format(event.startDate);
      final time = _formatTimeOfDay(tester, event.startDate);

      final icons = tester.widgetList<Icon>(find.byType(Icon)).toList();
      expect(icons, hasLength(2));
      expect(icons.every((icon) => icon.color == iconColor), isTrue);

      final dateText = tester.widget<Text>(
        find.text('${event.startDate.day} $month'),
      );
      final timeText = tester.widget<Text>(find.text(time));

      expect(dateText.style?.color, textColor);
      expect(timeText.style?.color, textColor);
    });

    testWidgets('updates month labels when the locale changes', (tester) async {
      final event = makeEvent(startDate: DateTime(2026, 4, 10, 10, 15));

      await pumpDateTime(tester, event, locale: const Locale('en'));

      final englishMonth = intl.DateFormat.MMMM('en').format(event.startDate);
      expect(find.text('${event.startDate.day} $englishMonth'), findsOneWidget);

      await pumpDateTime(tester, event, locale: const Locale('it'));

      final italianMonth = intl.DateFormat.MMMM('it').format(event.startDate);
      expect(find.text('${event.startDate.day} $italianMonth'), findsOneWidget);
    });

    testWidgets('renders multi-day event in same month', (tester) async {
      final event = makeEvent(
        startDate: DateTime(2026, 4, 10, 10, 15),
        endDate: DateTime(2026, 4, 12, 12, 45),
      );

      await pumpDateTime(tester, event);

      final month = intl.DateFormat.MMMM('en').format(event.startDate);

      expect(
        find.text('${event.startDate.day} - ${event.endDate!.day} $month'),
        findsOneWidget,
      );
    });

    testWidgets('renders multi-month and multi-year date ranges', (
      tester,
    ) async {
      final multiMonth = makeEvent(
        startDate: DateTime(2026, 4, 30, 10, 15),
        endDate: DateTime(2026, 5, 2, 12, 45),
      );

      await pumpDateTime(tester, multiMonth);

      final startMonth = intl.DateFormat.MMMM(
        'en',
      ).format(multiMonth.startDate);
      final endMonth = intl.DateFormat.MMMM('en').format(multiMonth.endDate!);

      expect(
        find.text(
          '${multiMonth.startDate.day} $startMonth - '
          '${multiMonth.endDate!.day} $endMonth',
        ),
        findsOneWidget,
      );

      final multiYear = makeEvent(
        startDate: DateTime(2026, 12, 31, 23, 0),
        endDate: DateTime(2027, 1, 2, 8, 30),
      );

      await pumpDateTime(tester, multiYear);

      final startYearMonth =
          '${intl.DateFormat.MMMM('en').format(multiYear.startDate)} '
          '${multiYear.startDate.year}';
      final endYearMonth =
          '${intl.DateFormat.MMMM('en').format(multiYear.endDate!)} '
          '${multiYear.endDate!.year}';

      expect(
        find.text(
          '${multiYear.startDate.day} $startYearMonth - '
          '${multiYear.endDate!.day} $endYearMonth',
        ),
        findsOneWidget,
      );
    });

    testWidgets('normalizes inverted start and end dates', (tester) async {
      final event = makeEvent(
        startDate: DateTime(2026, 4, 12, 18, 0),
        endDate: DateTime(2026, 4, 10, 9, 30),
      );

      await pumpDateTime(tester, event);

      final normalizedStart = event.endDate!;
      final normalizedEnd = event.startDate;
      final month = intl.DateFormat.MMMM('en').format(normalizedStart);

      expect(
        find.text('${normalizedStart.day} - ${normalizedEnd.day} $month'),
        findsOneWidget,
      );
    });

    group('layout', () {
      Future<void> pumpLayout(
        WidgetTester tester, {
        required double width,
        required double scale,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('it'),
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            supportedLocales: const <Locale>[Locale('it')],
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(390, 844),
                textScaler: TextScaler.linear(scale),
                alwaysUse24HourFormat: true,
              ),
              child: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: EventFormattedDateTime(
                      event: makeEvent(
                        startDate: DateTime.utc(2026, 12, 8, 19),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Rect iconRect(WidgetTester tester, IconData icon) =>
          tester.getRect(find.byIcon(icon));
      Rect textRect(WidgetTester tester, String text) =>
          tester.getRect(find.text(text));

      for (final scale in <double>[1, 2]) {
        testWidgets('centers each icon on its own label at ${scale}x', (
          tester,
        ) async {
          await pumpLayout(tester, width: 390, scale: scale);

          expect(
            iconRect(tester, Symbols.calendar_month).center.dy,
            moreOrLessEquals(textRect(tester, '8 dicembre').center.dy),
          );
          expect(
            iconRect(tester, Symbols.schedule).center.dy,
            moreOrLessEquals(textRect(tester, '20:00').center.dy),
          );
        });
      }

      testWidgets('wraps the clock icon together with the time', (
        tester,
      ) async {
        await pumpLayout(tester, width: 160, scale: 2);

        final calendar = iconRect(tester, Symbols.calendar_month);
        final clock = iconRect(tester, Symbols.schedule);
        final time = textRect(tester, '20:00');

        expect(clock.top, greaterThan(calendar.bottom), reason: 'new line');
        expect(clock.center.dy, moreOrLessEquals(time.center.dy));
        expect(clock.right, lessThan(time.left));
        expect(clock.left, calendar.left, reason: 'wrapped line starts left');
        expect(tester.takeException(), isNull);
      });
    });
  });
}

String _formatTimeOfDay(
  WidgetTester tester,
  DateTime time, {
  bool alwaysUse24HourFormat = false,
}) {
  final context = tester.element(find.byType(EventFormattedDateTime));
  return time.formatTime(
    Localizations.localeOf(context),
    alwaysUse24HourFormat: alwaysUse24HourFormat,
  );
}
