import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';

/// The editable fields: changes, event time rules, validation, request.
final class AdminEditorFields {
  /// Edits the fields of [session] for the presentation that [isCurrent].
  AdminEditorFields({
    required AdminEditorSession session,
    required AdminEditorOperations operations,
    required bool Function(AdminEditorActivation?) isCurrent,
    required VoidCallback notify,
  }) : _session = session,
       _operations = operations,
       _isCurrent = isCurrent,
       _notify = notify;

  final AdminEditorSession _session;
  final AdminEditorOperations _operations;
  final bool Function(AdminEditorActivation?) _isCurrent;
  final VoidCallback _notify;
  final _policy = EventTimePolicy();
  EventTimeIssue? _eventTimeIssue;

  /// All fields as shown, including invalid or incomplete input.
  AdminEditorSnapshot get current =>
      _session.state?.current ?? AdminEditorSnapshot();

  /// Selected content category, which is normalized on save when absent.
  ContentCategory? get category => current.category;

  /// Whether the category is concrete enough for publication.
  bool get hasPublishableCategory =>
      category != null && category != ContentCategory.unknown;

  /// Editable municipality value.
  String? get city => current.city;

  /// Editable place or event name.
  String? get name => current.name;

  /// Editable plain-text description projection.
  String? get description => current.description;

  /// Editable rich-text Delta projection.
  List<Map<String, dynamic>>? get descriptionDelta => current.descriptionDelta;

  /// Event temporal state shared with the public editor.
  EventDateDraft get eventDates => current.eventDates;

  /// Exact UTC event start used at the save boundary.
  DateTime? get startDate => eventDates.startInstantUtc;

  /// Exact UTC event end used at the save boundary.
  DateTime? get endDate => eventDates.endInstantUtc;

  /// Whether the controlled temporal draft identifies an event.
  bool get isEvent => eventDates.enabled;

  /// Selected Rome calendar day for the event start.
  EventCalendarDate? get startCalendarDate => eventDates.startCalendarDate;

  /// Whether the event has no meaningful initial clock.
  bool get allDay => eventDates.allDay;

  /// Selected meaningful Rome start clock time when resolved.
  EventClockTime? get startClockTime =>
      allDay || startDate == null ? null : _policy.clockTimeForUtc(startDate!);

  /// Selected Rome calendar day for the inclusive event end.
  EventCalendarDate? get endCalendarDate => eventDates.endCalendarDate;

  /// Transient validation issue from an attempted temporal edit.
  EventTimeIssue? get eventTimeIssue => _eventTimeIssue;

  /// Raw latitude text, which may be partial or invalid while typing.
  String get latitudeText => current.latitudeText;

  /// Raw longitude text, which may be partial or invalid while typing.
  String get longitudeText => current.longitudeText;

  bool _canEdit(AdminEditorActivation? activation) =>
      _isCurrent(activation) && !_operations.fieldsLocked;

  void _edit(AdminEditorActivation? activation, AdminEditorSnapshot fields) {
    if (!_canEdit(activation)) return;
    _session.setSnapshot(fields, activation: activation!);
    _notify();
  }

  /// Updates the selected category.
  void setCategory(
    ContentCategory? category, {
    required AdminEditorActivation? activation,
  }) => _edit(activation, current.copyWith(category: category));

  /// Updates the city.
  void setCity(String? city, {required AdminEditorActivation? activation}) =>
      _edit(activation, current.copyWith(city: city));

  /// Updates the place or event name.
  void setName(String? name, {required AdminEditorActivation? activation}) =>
      _edit(activation, current.copyWith(name: name));

  /// Updates matching plain-text and rich-text description projections.
  void setDescription({
    required String? description,
    required List<Map<String, dynamic>>? descriptionDelta,
    required AdminEditorActivation? activation,
  }) => _edit(
    activation,
    current.copyWith(
      description: description,
      descriptionDelta: descriptionDelta,
    ),
  );

  /// Updates the raw latitude. Invalid text stays visible and blocks Save.
  void setLatitudeText(
    String value, {
    required AdminEditorActivation? activation,
  }) => _edit(activation, current.copyWith(latitudeText: value));

  /// Updates the raw longitude. Invalid text stays visible and blocks Save.
  void setLongitudeText(
    String value, {
    required AdminEditorActivation? activation,
  }) => _edit(activation, current.copyWith(longitudeText: value));

  /// Updates both coordinates from one map selection, as one change.
  void setCoordinates(
    double latitude,
    double longitude, {
    required AdminEditorActivation? activation,
  }) => _edit(
    activation,
    current.copyWith(
      latitudeText: latitude.toStringAsFixed(6),
      longitudeText: longitude.toStringAsFixed(6),
    ),
  );

  void _editTime(
    AdminEditorActivation? activation,
    EventDateDraft draft, [
    EventTimeIssue? issue,
  ]) {
    if (!_canEdit(activation)) return;
    _eventTimeIssue = issue;
    _edit(activation, current.copyWith(eventDates: draft));
  }

  /// Changes precision without restoring an old or technical clock.
  void setAllDay({
    required bool allDay,
    required AdminEditorActivation? activation,
  }) {
    final result = _policy.changeAllDay(eventDates, allDay: allDay);
    _editTime(activation, result.draft, result.issue);
  }

  /// Enables or disables event mode without inventing an instant.
  void setEventEnabled({
    required bool enabled,
    required AdminEditorActivation? activation,
  }) {
    if (!enabled && (_session.state?.detail?.imported ?? false)) return;
    _editTime(
      activation,
      enabled ? _policy.enable(eventDates) : _policy.disable(eventDates),
    );
  }

  /// Changes the start's Rome calendar day while preserving exact precision.
  void setStartCalendarDate(
    EventCalendarDate date, {
    required AdminEditorActivation? activation,
  }) {
    final result = _policy.changeStartCalendarDate(
      _policy.enable(eventDates),
      date,
    );
    _editTime(activation, result.draft, result.issue);
  }

  /// Changes the start's Rome clock time while preserving sub-minute precision.
  void setStartClockTime(
    EventClockTime time, {
    required AdminEditorActivation? activation,
  }) {
    final result = _policy.changeStartClockTime(
      _policy.enable(eventDates),
      time,
    );
    _editTime(activation, result.draft, result.issue);
  }

  /// Changes the inclusive Rome calendar day for the event end.
  void setEndCalendarDate(
    EventCalendarDate date, {
    required AdminEditorActivation? activation,
  }) {
    final result = _policy.changeEndCalendarDate(
      _policy.enable(eventDates),
      date,
    );
    _editTime(activation, result.draft, result.issue);
  }

  /// Forgets the issue of fields that were replaced or closed.
  void clearEventTimeIssue() => _eventTimeIssue = null;

  EventTimeIssue? _timeIssueOf(EventDateDraft dates) =>
      _eventTimeIssue ?? _policy.validateForPersistence(dates);

  /// Whether the dates can be saved, or published when [asEvent].
  ///
  /// The issue is shown until the next valid temporal edit.
  bool validateEventTime({bool asEvent = false}) {
    final issue = _timeIssueOf(
      asEvent ? _policy.enable(eventDates) : eventDates,
    );
    if (issue != null && _eventTimeIssue != issue) {
      _eventTimeIssue = issue;
      _notify();
    }
    return issue == null;
  }

  /// Why the current fields cannot be saved, or null.
  Exception? get saveError {
    final fields = current;
    if ((fields.city ?? '').trim().isEmpty ||
        (fields.name ?? '').trim().isEmpty) {
      return Exception('Compila i campi obbligatori.');
    }
    if (_timeIssueOf(fields.eventDates) != null) {
      return Exception('Inserisci un intervallo di date valido.');
    }
    final latitude = fields.latitudeText;
    final longitude = fields.longitudeText;
    final absent = latitude.trim().isEmpty && longitude.trim().isEmpty;
    if (!absent && !(_inRange(latitude, 90) && _inRange(longitude, 180))) {
      return Exception('Inserisci coordinate valide.');
    }
    return null;
  }

  static bool _inRange(String raw, double limit) {
    final value = _coordinate(raw);
    return value != null && value.isFinite && value.abs() <= limit;
  }

  /// One optional coordinate, with narrow decimal-comma support.
  static double? _coordinate(String raw) =>
      double.tryParse(raw.trim().replaceFirst(',', '.'));

  /// The request for [fields] that had no [saveError].
  AdminSubmissionInput requestFor(AdminEditorSnapshot fields) =>
      AdminSubmissionInput(
        category: fields.category ?? ContentCategory.unknown,
        city: fields.city!,
        name: fields.name!,
        description: fields.description,
        descriptionDelta: fields.descriptionDelta,
        allDay: fields.eventDates.allDay,
        startDate: fields.eventDates.startInstantUtc,
        endDate: fields.eventDates.endInstantUtc,
        latitude: _coordinate(fields.latitudeText),
        longitude: _coordinate(fields.longitudeText),
      );
}
