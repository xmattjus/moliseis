import 'dart:math' show Random;

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:moliseis/domain/core/description_delta.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';

@immutable
class ContentSubmissionDraft {
  /// Creates a draft that retains a deeply copied, recursively unmodifiable
  /// snapshot of [descriptionDelta].
  ContentSubmissionDraft({
    String? clientSubmissionId,
    this.category,
    this.city,
    this.name,
    this.description,
    List<Map<String, dynamic>>? descriptionDelta,
    this.eventDates = const EventDateDraft.disabled(),
    this.userEmail,
    this.userName,
    this.acceptedTerms,
    this.boundIdentity,
  }) : clientSubmissionId = clientSubmissionId == null
           ? _generateClientSubmissionId()
           : _requireValidClientSubmissionId(clientSubmissionId),
       descriptionDelta = freezeDescriptionDelta(descriptionDelta);

  static final RegExp _clientSubmissionIdPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  static String _generateClientSubmissionId() {
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static String _requireValidClientSubmissionId(String value) {
    if (!isValidClientSubmissionId(value)) {
      throw ArgumentError.value(
        value,
        'clientSubmissionId',
        'must be a canonical UUID v4',
      );
    }
    return value;
  }

  static bool isValidClientSubmissionId(String value) =>
      _clientSubmissionIdPattern.hasMatch(value);

  final String clientSubmissionId;

  final ContentCategory? category;

  final String? city;
  final String? name;
  final String? description;
  final List<Map<String, dynamic>>? descriptionDelta;

  final EventDateDraft eventDates;

  final String? userName;
  final String? userEmail;

  final bool? acceptedTerms;

  /// Account the first submit attempt of [clientSubmissionId] was bound to;
  /// null until then, including for drafts saved before binding existed.
  final String? boundIdentity;

  @override
  bool operator ==(Object other) {
    return other is ContentSubmissionDraft &&
        other.clientSubmissionId == clientSubmissionId &&
        other.category == category &&
        other.city == city &&
        other.name == name &&
        other.description == description &&
        const DeepCollectionEquality().equals(
          other.descriptionDelta,
          descriptionDelta,
        ) &&
        other.eventDates == eventDates &&
        other.userEmail == userEmail &&
        other.userName == userName &&
        other.acceptedTerms == acceptedTerms &&
        other.boundIdentity == boundIdentity;
  }

  @override
  int get hashCode => Object.hash(
    clientSubmissionId,
    category,
    city,
    name,
    description,
    const DeepCollectionEquality().hash(descriptionDelta),
    eventDates,
    userEmail,
    userName,
    acceptedTerms,
    boundIdentity,
  );

  @override
  String toString() =>
      'ContentSubmissionDraft: category: $category, city: $city, '
      'name: $name, description (length): ${description?.length}, '
      'descriptionDelta (operation count): ${descriptionDelta?.length}, '
      'eventDates: $eventDates, '
      'userEmail (length): ${userEmail?.length}, '
      'userName (length): ${userName?.length}, acceptedTerms: $acceptedTerms, '
      'bound: ${boundIdentity != null},';

  static const _unset = Object();

  ContentSubmissionDraft copyWith({
    Object? category = _unset,
    Object? city = _unset,
    Object? name = _unset,
    Object? description = _unset,
    Object? descriptionDelta = _unset,
    Object? eventDates = _unset,
    Object? userEmail = _unset,
    Object? userName = _unset,
    Object? acceptedTerms = _unset,
    Object? boundIdentity = _unset,
  }) => ContentSubmissionDraft(
    clientSubmissionId: clientSubmissionId,
    category: identical(category, _unset)
        ? this.category
        : category as ContentCategory?,
    city: identical(city, _unset) ? this.city : city as String?,
    name: identical(name, _unset) ? this.name : name as String?,
    description: identical(description, _unset)
        ? this.description
        : description as String?,
    descriptionDelta: identical(descriptionDelta, _unset)
        ? this.descriptionDelta
        : descriptionDelta as List<Map<String, dynamic>>?,
    eventDates: identical(eventDates, _unset)
        ? this.eventDates
        : eventDates! as EventDateDraft,
    userEmail: identical(userEmail, _unset)
        ? this.userEmail
        : userEmail as String?,
    userName: identical(userName, _unset) ? this.userName : userName as String?,
    acceptedTerms: identical(acceptedTerms, _unset)
        ? this.acceptedTerms
        : acceptedTerms as bool?,
    boundIdentity: identical(boundIdentity, _unset)
        ? this.boundIdentity
        : boundIdentity as String?,
  );
}
