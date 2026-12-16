import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';

/// A semantic date or time picker chip for content submission editors.
///
/// The picker-only [DateTime] carriers never cross this widget boundary:
/// [ContentSubmissionDateChip.date] exchanges calendar days, while
/// [ContentSubmissionDateChip.time] exchanges clock times.
class ContentSubmissionDateChip extends StatefulWidget {
  /// Creates a chip that selects an event calendar day.
  const ContentSubmissionDateChip.date({
    required this.label,
    required this.onDatePicked,
    this.firstDate,
    this.selectedDate,
    this.leading,
    this.nowUtc,
    this.useRootNavigator = true,
    this.ownerValid,
    super.key,
  }) : _mode = _ContentSubmissionDateChipMode.date,
       onTimePicked = null,
       selectedTime = null;

  /// Creates a chip that selects an event clock time.
  const ContentSubmissionDateChip.time({
    required this.label,
    required this.onTimePicked,
    this.selectedTime,
    this.leading,
    this.nowUtc,
    this.useRootNavigator = true,
    this.ownerValid,
    super.key,
  }) : _mode = _ContentSubmissionDateChipMode.time,
       onDatePicked = null,
       firstDate = null,
       selectedDate = null;

  /// Lower selectable date bound, when this is a date chip.
  final EventCalendarDate? firstDate;

  /// Selected calendar day, when this is a date chip.
  final EventCalendarDate? selectedDate;

  /// Selected clock time, when this is a time chip.
  final EventClockTime? selectedTime;

  /// Testable UTC source for Rome-based picker defaults.
  final DateTime? nowUtc;

  /// Whether the picker belongs to the root Navigator. Private presentations
  /// pass false so pickers retire with their owning Navigator.
  final bool useRootNavigator;

  /// Optional originating presentation check for owned private pickers.
  final bool Function()? ownerValid;

  /// Label rendered inside the chip.
  final Widget label;

  /// Optional leading widget shown before [label].
  final Widget? leading;

  final _ContentSubmissionDateChipMode _mode;
  final ValueChanged<EventCalendarDate>? onDatePicked;
  final ValueChanged<EventClockTime>? onTimePicked;

  @override
  State<ContentSubmissionDateChip> createState() =>
      _ContentSubmissionDateChipState();
}

enum _ContentSubmissionDateChipMode { date, time }

class _ContentSubmissionDateChipState extends State<ContentSubmissionDateChip> {
  final _eventTimePolicy = EventTimePolicy();

  @override
  Widget build(BuildContext context) {
    return InputChip(
      avatar: widget.leading,
      label: widget.label,
      onPressed: _openPicker,
    );
  }

  DateTime _dateCarrier(EventCalendarDate date) =>
      DateTime(date.year, date.month, date.day);

  Future<void> _openPicker() async {
    if (!mounted) return;
    final ownerValid = widget.ownerValid;
    if (ownerValid?.call() == false) return;
    final nowUtc = (widget.nowUtc ?? DateTime.now()).toUtc();

    switch (widget._mode) {
      case _ContentSubmissionDateChipMode.date:
        final today = _eventTimePolicy.currentCalendarDate(nowUtc);
        final selectedDate = widget.selectedDate ?? today;
        final firstDate =
            widget.firstDate ?? EventCalendarDate(selectedDate.year, 1, 1);
        // Presentation-only clamp of a saved inverted range.
        final initialDate =
            _dateCarrier(selectedDate).isBefore(_dateCarrier(firstDate))
            ? firstDate
            : selectedDate;
        // Rolling horizon that never shrinks during the year and keeps saved
        // far-future dates reachable.
        final lastYear = math.max(today.year, initialDate.year) + 5;
        final selected = await showDatePicker(
          context: context,
          useRootNavigator: widget.useRootNavigator,
          initialDate: _dateCarrier(initialDate),
          firstDate: _dateCarrier(firstDate),
          lastDate: DateTime(lastYear, 12, 31),
        );
        if (!mounted || selected == null || ownerValid?.call() == false) return;
        widget.onDatePicked!(
          EventCalendarDate(selected.year, selected.month, selected.day),
        );
      case _ContentSubmissionDateChipMode.time:
        final selectedTime = widget.selectedTime;
        final TimeOfDay initialTime;
        if (selectedTime != null) {
          initialTime = TimeOfDay(
            hour: selectedTime.hour,
            minute: selectedTime.minute,
          );
        } else {
          final now = _eventTimePolicy.currentClockTime(nowUtc);
          initialTime = TimeOfDay(
            hour: now.hour,
            minute: now.minute - (now.minute % 5),
          );
        }
        final selected = await showTimePicker(
          context: context,
          useRootNavigator: widget.useRootNavigator,
          initialTime: initialTime,
        );
        if (!mounted || selected == null || ownerValid?.call() == false) return;
        widget.onTimePicked!(EventClockTime(selected.hour, selected.minute));
    }
  }
}
