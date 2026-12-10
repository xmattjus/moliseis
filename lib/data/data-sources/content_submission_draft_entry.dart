import 'package:objectbox/objectbox.dart';

/// Only one draft can be persisted locally.
const _draftId = 1;

@Entity()
class ContentSubmissionDraftEntity {
  ContentSubmissionDraftEntity({
    this.clientSubmissionId,
    this.categoryIndex,
    this.city,
    this.name,
    this.description,
    this.descriptionDelta,
    this.startDate,
    this.endDate,
    this.isEvent,
    this.pendingStartCalendarDate,
    this.pendingEndCalendarDate,
    this.allDay = false,
    this.authorEmail,
    this.authorName,
    this.acceptedTerms,
    this.boundIdentity,
  }) : id = _draftId;

  @Id(assignable: true)
  int id;

  final int? categoryIndex;

  final String? clientSubmissionId;

  final String? city;
  final String? name;
  final String? description;
  final List<Map<String, dynamic>>? descriptionDelta;

  @Property(type: PropertyType.dateNano)
  final DateTime? startDate;

  @Property(type: PropertyType.dateNano)
  final DateTime? endDate;

  final bool? isEvent;

  final String? pendingStartCalendarDate;

  /// Final civil date only when no resolved instant can represent it.
  final String? pendingEndCalendarDate;

  /// Source-owned temporal mode; historical drafts remain timed.
  final bool allDay;

  final String? authorEmail;
  final String? authorName;

  final bool? acceptedTerms;

  /// Account the submission is bound to; null in drafts saved before binding.
  final String? boundIdentity;
}
