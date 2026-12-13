import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';

void main() {
  const clientSubmissionId = '2a1b0c3d-4e5f-4a6b-8c9d-0e1f2a3b4c5d';

  ContentSubmissionFormData populatedState() => ContentSubmissionFormData(
    clientSubmissionId: clientSubmissionId,
    category: ContentCategory.history,
    city: 'Rome',
    name: 'Colosseum',
    description: 'Ancient arena',
    descriptionDelta: const [
      {
        'insert': 'Ancient ',
        'attributes': {'bold': true},
      },
      {'insert': 'arena\n'},
    ],
    userEmail: 'jane@example.com',
    userName: 'Jane',
    acceptedTerms: true,
  );

  group('ContentSubmissionFormData', () {
    group('equality', () {
      test('same values are equal', () {
        final a = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          category: ContentCategory.nature,
          city: 'Milan',
        );
        final b = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          category: ContentCategory.nature,
          city: 'Milan',
        );
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));
      });

      test('default (all null) states are equal', () {
        final a = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );
        final b = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );
        expect(a, equals(b));
        expect(a.hashCode, equals(b.hashCode));
      });

      test('keeps null Delta distinct from an empty Delta', () {
        final nullDelta = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );
        final emptyDelta = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          descriptionDelta: const [],
        );

        expect(nullDelta.descriptionDelta, isNull);
        expect(emptyDelta.descriptionDelta, isEmpty);
        expect(nullDelta, isNot(equals(emptyDelta)));
      });

      test('includes client submission identity in equality and hash code', () {
        final a = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );
        final b = ContentSubmissionFormData(
          clientSubmissionId: '3b2c1d4e-5f6a-4b7c-9d0e-1f2a3b4c5d6e',
        );

        expect(a, isNot(equals(b)));
        expect(a.hashCode, isNot(equals(b.hashCode)));
      });

      test('differing field makes state unequal', () {
        final a = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          category: ContentCategory.nature,
        );
        final b = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          category: ContentCategory.food,
        );
        expect(a, isNot(equals(b)));
      });

      test('null vs non-null field makes state unequal', () {
        final a = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          city: 'Rome',
        );
        final b = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );
        expect(a, isNot(equals(b)));
      });

      test('each field independently affects equality', () {
        final base = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
        );

        final fieldVariants = <(String, ContentSubmissionFormData)>[
          (
            'category',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              category: ContentCategory.nature,
            ),
          ),
          (
            'city',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              city: 'Rome',
            ),
          ),
          (
            'name',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              name: 'Name',
            ),
          ),
          (
            'description',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              description: 'Desc',
            ),
          ),
          (
            'descriptionDelta',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              descriptionDelta: const [
                {'insert': 'Desc\n'},
              ],
            ),
          ),
          (
            'eventDates',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              eventDates: EventDateDraft.exact(
                startCalendarDate: EventCalendarDate(2026, 1, 1),
                startInstantUtc: DateTime.utc(2026),
              ),
            ),
          ),
          (
            'userEmail',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              userEmail: 'a@b.com',
            ),
          ),
          (
            'userName',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              userName: 'User',
            ),
          ),
          (
            'acceptedTerms',
            ContentSubmissionFormData(
              clientSubmissionId: clientSubmissionId,
              acceptedTerms: true,
            ),
          ),
        ];

        for (final (name, state) in fieldVariants) {
          expect(
            base,
            isNot(equals(state)),
            reason: '$name should affect equality',
          );
        }
      });

      test('uses deep, order-sensitive equality for descriptionDelta', () {
        final original = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          descriptionDelta: const [
            {
              'insert': 'Visita ',
              'attributes': {'bold': true},
            },
            {'insert': 'guidata\n'},
          ],
        );
        final equivalentWithReorderedMapKeys = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          descriptionDelta: const [
            {
              'attributes': {'bold': true},
              'insert': 'Visita ',
            },
            {'insert': 'guidata\n'},
          ],
        );
        final reorderedOperations = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          descriptionDelta: const [
            {'insert': 'guidata\n'},
            {
              'insert': 'Visita ',
              'attributes': {'bold': true},
            },
          ],
        );
        final changedText = ContentSubmissionFormData(
          clientSubmissionId: clientSubmissionId,
          descriptionDelta: const [
            {
              'insert': 'Visita ',
              'attributes': {'bold': true},
            },
            {'insert': 'evento\n'},
          ],
        );

        expect(original, equivalentWithReorderedMapKeys);
        expect(original.hashCode, equivalentWithReorderedMapKeys.hashCode);
        expect(original, isNot(reorderedOperations));
        expect(original, isNot(changedText));
      });
    });

    group('descriptionDelta ownership', () {
      test('retains a frozen snapshot and hash code after source mutation', () {
        final sourceTags = <String>['featured'];
        final sourceAttributes = <String, dynamic>{
          'bold': true,
          'tags': sourceTags,
        };
        final sourceOperation = <String, dynamic>{
          'insert': 'Original\n',
          'attributes': sourceAttributes,
        };
        final source = <Map<String, dynamic>>[sourceOperation];
        final form = ContentSubmissionFormData(descriptionDelta: source);
        final originalHashCode = form.hashCode;

        sourceOperation['insert'] = 'Mutated\n';
        sourceAttributes['bold'] = false;
        sourceTags.add('mutated');
        source.add(<String, dynamic>{'insert': 'Added\n'});

        expect(form.descriptionDelta, [
          {
            'insert': 'Original\n',
            'attributes': {
              'bold': true,
              'tags': ['featured'],
            },
          },
        ]);
        expect(form.hashCode, originalHashCode);
      });

      test('does not expose mutable Delta collections', () {
        final source = <Map<String, dynamic>>[
          {
            'insert': 'Original\n',
            'attributes': <String, dynamic>{
              'bold': true,
              'tags': <String>['featured'],
            },
          },
        ];
        final form = ContentSubmissionFormData(descriptionDelta: source);
        final delta = switch (form.descriptionDelta) {
          final delta? => delta,
          null => throw StateError('Expected a non-null Delta.'),
        };
        final operation = delta.single;
        final attributes = operation['attributes']! as Map<String, dynamic>;
        final tags = attributes['tags']! as List<Object?>;

        expect(() => delta.add(<String, dynamic>{}), throwsUnsupportedError);
        expect(() => operation['insert'] = 'Changed\n', throwsUnsupportedError);
        expect(() => attributes['bold'] = false, throwsUnsupportedError);
        expect(() => tags.add('changed'), throwsUnsupportedError);
      });
    });

    group('copyWith', () {
      test('preserves all values when no arguments are passed', () {
        final state = populatedState();
        final result = state.copyWith();

        expect(result.category, ContentCategory.history);
        expect(result.clientSubmissionId, clientSubmissionId);
        expect(result.city, 'Rome');
        expect(result.name, 'Colosseum');
        expect(result.description, 'Ancient arena');
        expect(result.descriptionDelta, populatedState().descriptionDelta);
        expect(result.userEmail, 'jane@example.com');
        expect(result.userName, 'Jane');
        expect(result.acceptedTerms, isTrue);
        expect(result.eventDates, const EventDateDraft.disabled());
      });

      test('overwrites a single field with non-null value', () {
        final state = populatedState();
        final result = state.copyWith(category: ContentCategory.food);

        expect(result.category, ContentCategory.food);
        expect(result.clientSubmissionId, clientSubmissionId);
        expect(result.city, 'Rome');
        expect(result.name, 'Colosseum');
        expect(result.description, 'Ancient arena');
        expect(result.descriptionDelta, populatedState().descriptionDelta);
        expect(result.userEmail, 'jane@example.com');
        expect(result.userName, 'Jane');
        expect(result.acceptedTerms, isTrue);
      });

      test('clears category to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(category: null);

        expect(result.category, isNull);
        expect(result.city, 'Rome');
        expect(result.name, 'Colosseum');
        expect(result.description, 'Ancient arena');
        expect(result.userEmail, 'jane@example.com');
        expect(result.userName, 'Jane');
        expect(result.acceptedTerms, isTrue);
      });

      test('clears city to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(city: null);

        expect(result.category, ContentCategory.history);
        expect(result.city, isNull);
        expect(result.name, 'Colosseum');
      });

      test('clears name to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(name: null);

        expect(result.category, ContentCategory.history);
        expect(result.city, 'Rome');
        expect(result.name, isNull);
      });

      test('clears description to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(description: null);

        expect(result.category, ContentCategory.history);
        expect(result.city, 'Rome');
        expect(result.name, 'Colosseum');
        expect(result.description, isNull);
      });

      test('preserves, replaces, and clears descriptionDelta', () {
        final state = populatedState();
        final replacementTags = <String>['featured'];
        final replacementAttributes = <String, dynamic>{
          'bold': true,
          'tags': replacementTags,
        };
        final replacement = <Map<String, dynamic>>[
          {
            'insert': 'Nuova descrizione\n',
            'attributes': replacementAttributes,
          },
        ];
        final preserved = state.copyWith();
        final copied = state.copyWith(descriptionDelta: replacement);

        replacement.single['insert'] = 'Mutata\n';
        replacementAttributes['bold'] = false;
        replacementTags.add('mutated');
        replacement.add(<String, dynamic>{'insert': 'Added\n'});

        expect(preserved.descriptionDelta, state.descriptionDelta);
        expect(copied.descriptionDelta, [
          {
            'insert': 'Nuova descrizione\n',
            'attributes': {
              'bold': true,
              'tags': ['featured'],
            },
          },
        ]);

        final copiedDelta = switch (copied.descriptionDelta) {
          final delta? => delta,
          null => throw StateError('Expected a non-null Delta.'),
        };
        final copiedOperation = copiedDelta.single;
        final copiedAttributes =
            copiedOperation['attributes']! as Map<String, dynamic>;
        final copiedTags = copiedAttributes['tags']! as List<Object?>;

        expect(
          () => copiedDelta.add(<String, dynamic>{}),
          throwsUnsupportedError,
        );
        expect(
          () => copiedOperation['insert'] = 'Changed\n',
          throwsUnsupportedError,
        );
        expect(() => copiedAttributes['bold'] = false, throwsUnsupportedError);
        expect(() => copiedTags.add('changed'), throwsUnsupportedError);
        expect(state.copyWith(descriptionDelta: null).descriptionDelta, isNull);
      });

      test('clears userEmail to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(userEmail: null);

        expect(result.userEmail, isNull);
        expect(result.userName, 'Jane');
        expect(result.category, ContentCategory.history);
      });

      test('clears userName to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(userName: null);

        expect(result.userName, isNull);
        expect(result.userEmail, 'jane@example.com');
        expect(result.category, ContentCategory.history);
      });

      test('clears acceptedTerms to null when null is explicitly passed', () {
        final state = populatedState();
        final result = state.copyWith(acceptedTerms: null);

        expect(result.acceptedTerms, isNull);
        expect(result.category, ContentCategory.history);
      });

      test('replaces eventDates', () {
        final state = populatedState();
        final eventDates = EventDateDraft.unresolvedStart(
          EventCalendarDate(2026, 7, 25),
        );

        final result = state.copyWith(eventDates: eventDates);

        expect(result.eventDates, eventDates);
      });

      test('userName fallback uses userName not userEmail', () {
        final state = ContentSubmissionFormData(
          userName: 'Alice',
          userEmail: 'alice@example.com',
        );

        final result = state.copyWith();

        expect(result.userName, 'Alice');
        expect(result.userEmail, 'alice@example.com');
      });

      test('clears multiple fields in a single call', () {
        final state = populatedState();
        final result = state.copyWith(category: null, city: null, name: null);

        expect(result.category, isNull);
        expect(result.city, isNull);
        expect(result.name, isNull);
        expect(result.description, 'Ancient arena');
        expect(result.userEmail, 'jane@example.com');
        expect(result.userName, 'Jane');
        expect(result.acceptedTerms, isTrue);
      });

      test('can set a field from null to non-null', () {
        final state = ContentSubmissionFormData();
        final result = state.copyWith(category: ContentCategory.experience);

        expect(result.category, ContentCategory.experience);
        expect(result.city, isNull);
      });
    });

    test('generates canonical UUID v4 identities', () {
      final form = ContentSubmissionFormData();

      expect(
        form.clientSubmissionId,
        matches(
          RegExp(
            <String>[
              '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-',
              '[89ab][0-9a-f]{3}-[0-9a-f]{12}',
              String.fromCharCode(36),
            ].join(),
          ),
        ),
      );
    });

    test('rejects an explicitly malformed client submission identity', () {
      expect(
        () => ContentSubmissionFormData(clientSubmissionId: 'not-a-uuid'),
        throwsArgumentError,
      );
    });

    test('does not include raw Delta content in toString', () {
      final form = ContentSubmissionFormData(
        descriptionDelta: const [
          {'insert': 'private authored text\n'},
        ],
      );

      expect(
        form.toString(),
        contains('descriptionDelta (operation count): 1'),
      );
      expect(form.toString(), isNot(contains('private authored text')));
    });
  });
}
