import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/routing/public_submission_snapshot.dart';

void main() {
  test(
    'preserves editable fields and event drafts with their exact identity',
    () {
      final day = EventCalendarDate(2026, 12, 12);
      final end = EventCalendarDate(2026, 12, 14);
      for (final dates in [
        const EventDateDraft.disabled(),
        const EventDateDraft.enabledEmpty(allDay: true),
        EventDateDraft.unresolvedStart(day, endCalendarDate: end),
        EventDateDraft.exact(
          startCalendarDate: day,
          endCalendarDate: end,
          startInstantUtc: DateTime.utc(2026, 12, 12, 9),
          endInstantUtc: DateTime.utc(2026, 12, 14, 11),
        ),
      ]) {
        final original = ContentSubmissionFormData(
          name: 'Luogo',
          city: 'Termoli',
          description: 'Descrizione',
          descriptionDelta: const [
            {
              'insert': 'Descrizione',
              'attributes': {'bold': true},
            },
          ],
          category: ContentCategory.history,
          eventDates: dates,
          userName: 'Autore',
          userEmail: 'fixture@example.test',
          acceptedTerms: true,
          boundIdentity: 'account-a',
        );
        final record = PublicSubmissionSnapshot.encode(
          account: 'account-a',
          routeKey: 'fixture',
          kind: PublicSubmissionInterruption.legal,
          fields: original,
          photos: [],
        );
        final snapshot = PublicSubmissionSnapshot.read(record)!;
        expect(snapshot.account, 'account-a');
        expect(snapshot.recover().fields, original);
        expect(snapshot.recover().warning, isNull);
      }
    },
  );

  test('an absent owner or incompatible bound identity cannot qualify', () {
    final record = PublicSubmissionSnapshot.encode(
      account: null,
      routeKey: 'fixture',
      kind: PublicSubmissionInterruption.picker,
      fields: ContentSubmissionFormData(),
      photos: [],
    )!;
    expect(PublicSubmissionSnapshot.read(record)!.account, isNull);
    expect(
      PublicSubmissionSnapshot.read({...record, 'bound': 'other'}),
      isNull,
    );
    expect(
      PublicSubmissionSnapshot.read({...record}..remove('account')),
      isNull,
    );
  });

  test(
    'invalid fields and dates settle as unreadable rather than throwing',
    () {
      final record = PublicSubmissionSnapshot.encode(
        account: null,
        routeKey: 'fixture',
        kind: PublicSubmissionInterruption.picker,
        fields: ContentSubmissionFormData(),
        photos: [],
      )!;
      final data =
          jsonDecode(record['payload']! as String) as Map<String, dynamic>;
      for (final malformed in [
        {'id': 'invalid'},
        {'name': true},
        {'category': 'unrecognized'},
        {
          'event': true,
          'startDay': [2026, 2, 30],
        },
        {
          'photos': ['malformed'],
        },
      ]) {
        final recovery = PublicSubmissionSnapshot.read({
          ...record,
          'payload': jsonEncode({...data, ...malformed}),
        })!.recover();
        expect(recovery.fields, isNull);
        expect(recovery.photos, isEmpty);
        expect(recovery.warning, contains('Seleziona di nuovo'));
      }
    },
  );
}
