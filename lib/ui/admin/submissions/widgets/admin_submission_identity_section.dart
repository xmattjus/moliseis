import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';

/// Leads the editor with its private content identity and public review status.
class AdminSubmissionIdentitySection extends StatelessWidget {
  /// Displays current authorized values without introducing editable copies.
  const AdminSubmissionIdentitySection({
    required this.name,
    required this.city,
    required this.isEvent,
    required this.status,
    required this.imported,
    this.publicationLabel,
    super.key,
  });

  /// Current unpublished title, protected independently of moderation status.
  final String? name;

  /// Current unpublished municipality, with an explicit missing-value label.
  final String? city;

  /// Existing content discriminator, without a separate publication choice.
  final bool isEvent;

  /// Observed moderation state; null denotes a new contribution.
  final AdminSubmissionStatus? status;

  /// Whether an external source proposed the content. Information only.
  final bool imported;

  /// Durable publication linkage of an accepted contribution, when available.
  final String? publicationLabel;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Text(
          name?.trim().isNotEmpty == true ? name! : 'Titolo da inserire',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        Text(city?.trim().isNotEmpty == true ? city! : 'Comune da indicare'),
        Text(
          '${isEvent ? 'Evento' : 'Luogo'} · '
          '${status?.label ?? 'Nuovo contributo'}',
        ),
        if (status == AdminSubmissionStatus.accepted ||
            status == AdminSubmissionStatus.rejected)
          const Text('Contributo concluso · sola lettura'),
        if (publicationLabel case final label?) Text(label),
        if (imported) const Text('Proposta da fonte esterna'),
      ],
    ),
  );
}

/// Keeps identifiers and timestamps in a disclosure.
class AdminSubmissionMetadataSection extends StatelessWidget {
  /// Contains edit-mode metadata only; administrator account context stays out.
  const AdminSubmissionMetadataSection({
    required this.submissionId,
    required this.createdAt,
    required this.modifiedAt,
    super.key,
  });

  /// Existing backend identifier, omitted when unavailable.
  final int? submissionId;

  /// Creation timestamp, never used to reconstruct a version token.
  final DateTime? createdAt;

  /// Modification timestamp, independent of opaque concurrency tokens.
  final DateTime? modifiedAt;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: ExpansionTile(
      title: const Text('Dettagli tecnici'),
      children: [
        if (submissionId case final id?) Text('Contributo #$id'),
        if (createdAt case final created?)
          Text('Creato il ${_formatRomeTimestamp(created)}'),
        if (modifiedAt case final modified?)
          Text('Modificato il ${_formatRomeTimestamp(modified)}'),
      ],
    ),
  );
}

String _formatRomeTimestamp(DateTime instant) {
  final local = EventTimePolicy().localDateTimeForUtc(instant);
  final offset = local.timeZoneOffset;
  final offsetMinutes = offset.inMinutes.abs();
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${twoDigits(local.day)}/${twoDigits(local.month)}/${local.year} '
      '${twoDigits(local.hour)}:${twoDigits(local.minute)}:'
      '${twoDigits(local.second)} '
      '(UTC${offset.isNegative ? '-' : '+'}'
      '${twoDigits(offsetMinutes ~/ 60)}:${twoDigits(offsetMinutes % 60)})';
}
