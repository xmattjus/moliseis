import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_date_chip.dart';

/// Material pickers on every platform, including compact iOS.
const _platforms = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<void> _pump(
  WidgetTester tester,
  Widget chip, {
  Locale locale = const Locale('en'),
  bool use24h = false,
}) async {
  tester.view
    ..physicalSize = const Size(390, 800)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      supportedLocales: const [Locale('en'), Locale('it')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(alwaysUse24HourFormat: use24h),
        child: child!,
      ),
      home: Scaffold(body: Center(child: chip)),
    ),
  );
  await tester.tap(find.byType(InputChip));
  await tester.pumpAndSettle();
}

MaterialLocalizations _l10n(WidgetTester tester) =>
    MaterialLocalizations.of(tester.element(find.byType(Dialog)));

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(find.text(_l10n(tester).okButtonLabel));
  await tester.pumpAndSettle();
}

void main() {
  // Rome is already in 2027 at this UTC instant.
  final romeNewYear = DateTime.utc(2026, 12, 31, 23, 30);

  testWidgets('date picker seeds a five-year horizon and confirms unchanged', (
    tester,
  ) async {
    EventCalendarDate? picked;
    await _pump(
      tester,
      ContentSubmissionDateChip.date(
        nowUtc: romeNewYear,
        selectedDate: EventCalendarDate(2026, 8, 20),
        label: const Text('Data'),
        onDatePicked: (value) => picked = value,
      ),
    );

    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(picker.initialDate, DateTime(2026, 8, 20));
    expect(picker.firstDate, DateTime(2026));
    expect(picker.lastDate, DateTime(2032, 12, 31));

    await _confirm(tester);
    expect(picked, EventCalendarDate(2026, 8, 20));
  }, variant: _platforms);

  testWidgets('end date can cross into the following year', (tester) async {
    EventCalendarDate? picked;
    await _pump(
      tester,
      ContentSubmissionDateChip.date(
        nowUtc: DateTime.utc(2026, 12, 10),
        firstDate: EventCalendarDate(2026, 12, 20),
        selectedDate: EventCalendarDate(2026, 12, 20),
        label: const Text('Data'),
        onDatePicked: (value) => picked = value,
      ),
    );

    await tester.tap(find.byTooltip(_l10n(tester).nextMonthTooltip));
    await tester.pumpAndSettle();
    await tester.tap(find.text('5'));
    await _confirm(tester);

    expect(picked, EventCalendarDate(2027, 1, 5));
  }, variant: _platforms);

  testWidgets('saved far-future date reopens without clamping', (tester) async {
    EventCalendarDate? picked;
    await _pump(
      tester,
      ContentSubmissionDateChip.date(
        nowUtc: DateTime.utc(2026, 6),
        selectedDate: EventCalendarDate(2040, 3, 10),
        label: const Text('Data'),
        onDatePicked: (value) => picked = value,
      ),
    );

    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(picker.initialDate, DateTime(2040, 3, 10));
    expect(picker.lastDate, DateTime(2045, 12, 31));

    await _confirm(tester);
    expect(picked, EventCalendarDate(2040, 3, 10));
  });

  testWidgets('inverted saved range is clamped for presentation only', (
    tester,
  ) async {
    EventCalendarDate? picked;
    await _pump(
      tester,
      ContentSubmissionDateChip.date(
        nowUtc: DateTime.utc(2026, 6),
        firstDate: EventCalendarDate(2027, 1, 1),
        selectedDate: EventCalendarDate(2026, 12, 31),
        label: const Text('Data'),
        onDatePicked: (value) => picked = value,
      ),
    );

    final picker = tester.widget<DatePickerDialog>(
      find.byType(DatePickerDialog),
    );
    expect(picker.initialDate, DateTime(2027));
    expect(picker.firstDate, DateTime(2027));
    expect(picker.lastDate, DateTime(2032, 12, 31));

    await tester.tap(find.text(_l10n(tester).cancelButtonLabel));
    await tester.pumpAndSettle();
    expect(picked, isNull);
  });

  testWidgets('time picker preserves arbitrary minutes', (tester) async {
    final picked = <EventClockTime>[];
    await _pump(
      tester,
      ContentSubmissionDateChip.time(
        selectedTime: EventClockTime(14, 32),
        label: const Text('Ora'),
        onTimePicked: picked.add,
      ),
    );

    expect(
      tester
          .widget<TimePickerDialog>(find.byType(TimePickerDialog))
          .initialTime,
      const TimeOfDay(hour: 14, minute: 32),
    );
    await _confirm(tester);

    // Reopen, change only the minute through text input.
    await tester.tap(find.byType(InputChip));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.keyboard_outlined));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '07');
    await _confirm(tester);

    // Cancelling publishes nothing.
    await tester.tap(find.byType(InputChip));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_l10n(tester).cancelButtonLabel));
    await tester.pumpAndSettle();

    expect(picked, [EventClockTime(14, 32), EventClockTime(14, 7)]);
  }, variant: _platforms);

  testWidgets('time picker seeds the Rome default with rounded minutes', (
    tester,
  ) async {
    await _pump(
      tester,
      ContentSubmissionDateChip.time(
        nowUtc: DateTime.utc(2026, 8, 20, 8, 2),
        label: const Text('Ora'),
        onTimePicked: (_) {},
      ),
    );

    expect(
      tester
          .widget<TimePickerDialog>(find.byType(TimePickerDialog))
          .initialTime,
      const TimeOfDay(hour: 10, minute: 0),
    );
  });

  for (final (locale, use24h, showsPeriod) in [
    (const Locale('en'), false, true),
    (const Locale('en'), true, false),
    (const Locale('it'), false, false),
  ]) {
    testWidgets('time picker follows $locale (24h override: $use24h) without '
        'changing the semantic time', (tester) async {
      EventClockTime? picked;
      await _pump(
        tester,
        ContentSubmissionDateChip.time(
          selectedTime: EventClockTime(14, 32),
          label: const Text('Ora'),
          onTimePicked: (value) => picked = value,
        ),
        locale: locale,
        use24h: use24h,
      );

      expect(
        find.text(_l10n(tester).postMeridiemAbbreviation),
        showsPeriod ? findsOneWidget : findsNothing,
      );
      await _confirm(tester);
      expect(picked, EventClockTime(14, 32));
    });
  }
}
