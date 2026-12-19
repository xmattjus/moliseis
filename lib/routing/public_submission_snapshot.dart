import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

/// Identifies the external interruption that can restore the Public form.
enum PublicSubmissionInterruption { picker, legal }

/// The single record stored in the application's restoration bucket.
final class PublicSubmissionSnapshot {
  const PublicSubmissionSnapshot({
    required this.account,
    required this.routeKey,
    required this.bound,
    required this.kind,
    required this.payload,
  });

  static const String bucketKey = 'publicSubmissionInterruption';
  static const int _budget = 64 * 1024;

  final String? account;
  final String? bound;
  final String routeKey;
  final PublicSubmissionInterruption kind;
  final String? payload;

  static Map<String, Object?>? encode({
    required String? account,
    required String routeKey,
    required PublicSubmissionInterruption kind,
    required ContentSubmissionFormData fields,
    required Iterable<SubmissionImageCandidate> photos,
  }) {
    final dates = fields.eventDates;
    final record = <String, Object?>{
      'account': account,
      'bound': fields.boundIdentity,
      'route': routeKey,
      'kind': kind.name,
      'payload': jsonEncode({
        'id': fields.clientSubmissionId,
        'name': fields.name,
        'city': fields.city,
        'description': fields.description,
        'delta': fields.descriptionDelta,
        'category': fields.category?.name,
        'terms': fields.acceptedTerms,
        'event': dates.enabled,
        'allDay': dates.allDay,
        'startDay': _day(dates.startCalendarDate),
        'endDay': _day(dates.endCalendarDate),
        'start': dates.startInstantUtc?.toIso8601String(),
        'end': dates.endInstantUtc?.toIso8601String(),
        'photos': [
          for (final photo in photos) [photo.file.path, photo.digest],
        ],
      }),
    };
    return _fits(record) ? record : null;
  }

  static bool _fits(Object record) =>
      const StandardMessageCodec().encodeMessage(record)!.lengthInBytes <=
      _budget;

  static List<int>? _day(EventCalendarDate? day) =>
      day == null ? null : [day.year, day.month, day.day];

  /// Returns [record] without the contact keys written by earlier versions,
  /// or [record] itself when it holds none.
  static Object? withoutLegacyContacts(Object? record) {
    if (record is! Map<Object?, Object?>) return record;
    final payload = record['payload'];
    if (payload is! String) return record;
    final Object? data;
    try {
      data = jsonDecode(payload);
    } on FormatException {
      return record;
    }
    if (data is! Map<String, dynamic> ||
        !data.containsKey('author') && !data.containsKey('email')) {
      return record;
    }
    data
      ..remove('author')
      ..remove('email');
    return {...record, 'payload': jsonEncode(data)};
  }

  static PublicSubmissionSnapshot? read(Object? record) {
    if (record is! Map<Object?, Object?> ||
        !record.containsKey('account') ||
        !record.containsKey('bound') ||
        record['account'] != null && record['account'] is! String ||
        record['bound'] != null && record['bound'] != record['account'] ||
        record['route'] is! String) {
      return null;
    }
    final kind = switch (record['kind']) {
      'picker' => PublicSubmissionInterruption.picker,
      'legal' => PublicSubmissionInterruption.legal,
      _ => null,
    };
    if (kind == null) return null;
    final payload = record['payload'];
    return PublicSubmissionSnapshot(
      account: record['account'] as String?,
      bound: record['bound'] as String?,
      routeKey: record['route']! as String,
      kind: kind,
      payload: payload is String && _fits(record) ? payload : null,
    );
  }

  /// Reads only the earlier selections from their picker cache paths.
  PublicSubmissionRecovery recover() {
    final encoded = payload;
    if (encoded == null) return PublicSubmissionRecovery.unreadable(kind);
    try {
      final data = _required<Map<String, dynamic>>(jsonDecode(encoded));
      final id = _required<String>(data['id']);
      if (!ContentSubmissionFormData.isValidClientSubmissionId(id)) {
        throw const FormatException('Invalid submission identity');
      }
      final categoryName = _optional<String>(data['category']);
      final category = ContentCategory.values.asNameMap()[categoryName];
      if (categoryName != null && category == null) {
        throw const FormatException('Invalid submission category');
      }
      final delta = _optional<List<Object?>>(data['delta']);
      final fields = ContentSubmissionFormData(
        clientSubmissionId: id,
        boundIdentity: bound,
        category: category,
        name: _optional<String>(data['name']),
        city: _optional<String>(data['city']),
        description: _optional<String>(data['description']),
        descriptionDelta: delta?.map(_required<Map<String, dynamic>>).toList(),
        eventDates: _dates(data),
        acceptedTerms: _optional<bool>(data['terms']),
      );
      final rawPhotos = _required<List<Object?>>(data['photos']);
      if (rawPhotos.length > kMaximumSubmissionAssetCount) {
        throw const FormatException('Too many selected photos');
      }
      final photos = <SubmissionImageCandidate>[];
      for (final raw in rawPhotos) {
        if (raw case [
          final String path,
          final String digest,
        ] when path.startsWith('/') && _digest.hasMatch(digest)) {
          if (File(path).existsSync()) {
            photos.add((file: XFile(path), digest: digest));
          }
        } else {
          throw const FormatException('Invalid selected photo');
        }
      }
      return PublicSubmissionRecovery(
        kind: kind,
        fields: fields,
        photos: photos,
        missingPhotos: photos.length != rawPhotos.length,
      );
    } on FormatException {
      return PublicSubmissionRecovery.unreadable(kind);
    }
  }

  static final _digest = RegExp(r'^[0-9a-f]{40}$');

  static T _required<T>(Object? value) {
    if (value is T) return value;
    throw const FormatException('Invalid snapshot field');
  }

  static T? _optional<T>(Object? value) =>
      value == null ? null : _required<T>(value);

  static EventDateDraft _dates(Map<String, dynamic> data) {
    if (!_required<bool>(data['event'])) return const EventDateDraft.disabled();
    final allDay = _required<bool>(data['allDay']);
    final startDay = _readDay(data['startDay']);
    if (startDay == null) return EventDateDraft.enabledEmpty(allDay: allDay);
    final endDay = _readDay(data['endDay']);
    final start = _optional<String>(data['start']);
    final end = _optional<String>(data['end']);
    if (start == null) {
      return EventDateDraft.unresolvedStart(startDay, endCalendarDate: endDay);
    }
    return EventDateDraft.exact(
      startCalendarDate: startDay,
      endCalendarDate: endDay,
      startInstantUtc: DateTime.parse(start),
      endInstantUtc: end == null ? null : DateTime.parse(end),
      allDay: allDay,
    );
  }

  static EventCalendarDate? _readDay(Object? raw) {
    if (raw == null) return null;
    if (raw case [final int year, final int month, final int day]) {
      try {
        return EventCalendarDate(year, month, day);
        // A bad persisted civil date is an unreadable snapshot.
        // ignore: avoid_catching_errors
      } on ArgumentError {
        throw const FormatException('Invalid calendar date');
      }
    }
    throw const FormatException('Invalid calendar date');
  }
}

/// One authorized form initialization and its optional feedback.
final class PublicSubmissionRecovery {
  const PublicSubmissionRecovery({
    required this.kind,
    this.fields,
    this.photos = const [],
    this.missingPhotos = false,
  });

  const PublicSubmissionRecovery.unreadable(this.kind)
    : fields = null,
      photos = const [],
      missingPhotos = false;

  final PublicSubmissionInterruption kind;
  final ContentSubmissionFormData? fields;
  final List<SubmissionImageCandidate> photos;
  final bool missingPhotos;

  String? get warning {
    if (fields == null) {
      const failure =
          'Non è stato possibile ripristinare le modifiche precedenti.';
      return kind == PublicSubmissionInterruption.picker
          ? '$failure Seleziona di nuovo le foto.'
          : failure;
    }
    if (kind == PublicSubmissionInterruption.picker) {
      return missingPhotos
          ? 'Una o più foto precedenti non sono disponibili. '
                'Seleziona di nuovo le foto mancanti e quelle nuove.'
          : 'Seleziona di nuovo le foto nuove.';
    }
    return missingPhotos
        ? 'Una o più foto precedenti non sono disponibili. '
              'Seleziona di nuovo le foto mancanti.'
        : null;
  }
}
