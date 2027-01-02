import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/mappers/admin_submission_mapper.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_opener.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  group('AdminEditorFields', () {
    test('all-day create captures mode and Rome bounds', () async {
      final repository = FakeAdminContentSubmissionRepository(echoWrites: true);
      final vm = await openAdminEditor(repository: repository);
      addTearDown(vm.dispose);
      vm
        ..fields.setCity('Campobasso', activation: vm.activation)
        ..fields.setName('Event', activation: vm.activation)
        ..fields.setEventEnabled(enabled: true, activation: vm.activation)
        ..fields.setAllDay(allDay: true, activation: vm.activation)
        ..fields.setStartCalendarDate(
          EventCalendarDate(2026, 3, 29),
          activation: vm.activation,
        );
      expect(vm.fields.startClockTime, isNull);
      await settleEditorRequest(
        admitted: vm.save.request(activation: vm.activation),
      );
      expect(vm.operations.save.snapshot.completed, isTrue);
      expect(repository.createInputs.single.allDay, isTrue);
      expect(
        repository.createInputs.single.startDate,
        DateTime.utc(2026, 3, 28, 23),
      );
    });

    for (final initiallyAllDay in [false, true]) {
      test(
        'update switches mode from $initiallyAllDay without old clock',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
            getByIdResults: {
              1: Result.success(
                sampleAdminSubmission(
                  allDay: initiallyAllDay,
                  startDate: DateTime.utc(2026, 10, 24, 22),
                  endDate: DateTime.utc(2026, 10, 26, 22, 59, 59, 999, 999),
                ),
              ),
            },
          );
          final vm = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(vm.dispose);
          await settleEditorRequest(
            admitted: vm.requestLoad(activation: vm.activation),
          );
          expect(vm.fields.allDay, initiallyAllDay);
          expect(vm.isDirty, isFalse);
          vm.fields.setAllDay(
            allDay: !initiallyAllDay,
            activation: vm.activation,
          );
          expect(vm.isDirty, isTrue);
          expect(vm.fields.startClockTime, isNull);
          expect(vm.fields.endCalendarDate, EventCalendarDate(2026, 10, 26));
          if (initiallyAllDay) {
            await settleEditorRequest(
              admitted: vm.save.request(activation: vm.activation),
            );
            expect(repository.updateInputs, isEmpty);
            expect(vm.operations.save.snapshot.hasFailure, isTrue);
            // The screen publishes the issue before it requests a Save.
            expect(vm.fields.eventTimeIssue, isNull);
            expect(vm.fields.validateEventTime(), isFalse);
            expect(vm.fields.eventTimeIssue, EventTimeIssue.missingStartTime);
            vm.fields.setStartClockTime(
              EventClockTime(10, 30),
              activation: vm.activation,
            );
          }
          await settleEditorRequest(
            admitted: vm.save.request(activation: vm.activation),
          );
          expect(vm.operations.save.snapshot.completed, isTrue);
          expect(repository.updateInputs.single.allDay, !initiallyAllDay);
          expect(vm.isDirty, isFalse);
        },
      );
    }

    test('does not save incomplete required fields', () async {
      final repository = FakeAdminContentSubmissionRepository();
      final viewModel = await openAdminEditor(repository: repository);
      addTearDown(viewModel.dispose);

      viewModel.fields.setName('Museo', activation: viewModel.activation);
      await settleEditorRequest(
        admitted: viewModel.save.request(activation: viewModel.activation),
      );

      expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
      expect(repository.createInputs, isEmpty);

      final missingNameViewModel = await openAdminEditor(
        repository: repository,
      );
      addTearDown(missingNameViewModel.dispose);
      missingNameViewModel.fields.setCity(
        'Isernia',
        activation: missingNameViewModel.activation,
      );
      await settleEditorRequest(
        admitted: missingNameViewModel.save.request(
          activation: missingNameViewModel.activation,
        ),
      );

      expect(missingNameViewModel.operations.save.snapshot.hasFailure, isTrue);
      expect(repository.createInputs, isEmpty);
    });

    test(
      'creates with an unknown category when no category is selected',
      () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);
        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName(
            'Museo del Tartufo',
            activation: viewModel.activation,
          )
          ..fields.setDescription(
            description: 'Descrizione',
            descriptionDelta: <Map<String, dynamic>>[
              <String, dynamic>{'insert': 'Descrizione\n'},
            ],
            activation: viewModel.activation,
          );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(repository.createInputs, hasLength(1));
        final input = repository.createInputs.single;
        expect(input.category, ContentCategory.unknown);
        expect(input.city, 'Isernia');
        expect(input.name, 'Museo del Tartufo');
        expect(input.description, 'Descrizione');
        expect(input.descriptionDelta, <Map<String, dynamic>>[
          <String, dynamic>{'insert': 'Descrizione\n'},
        ]);
        expect(input.startDate, isNull);
        expect(input.endDate, isNull);
        expect(viewModel.isDirty, isFalse);
      },
    );

    test('marks the editor dirty and notifies when fields change', () async {
      final viewModel = await openAdminEditor(
        repository: FakeAdminContentSubmissionRepository(),
      );
      addTearDown(viewModel.dispose);
      var notifications = 0;
      viewModel
        ..addListener(() => notifications++)
        ..fields.setCategory(
          ContentCategory.food,
          activation: viewModel.activation,
        )
        ..fields.setCity('Agnone', activation: viewModel.activation)
        ..fields.setName('Fonderia', activation: viewModel.activation)
        ..fields.setDescription(
          description: 'Dettagli',
          descriptionDelta: null,
          activation: viewModel.activation,
        )
        ..fields.setStartCalendarDate(
          EventCalendarDate(2026, 8, 20),
          activation: viewModel.activation,
        )
        ..fields.setStartClockTime(
          EventClockTime(9, 30),
          activation: viewModel.activation,
        )
        ..fields.setEndCalendarDate(
          EventCalendarDate(2026, 8, 20),
          activation: viewModel.activation,
        );

      expect(viewModel.isDirty, isTrue);
      expect(notifications, 7);
    });

    group('event date semantics', () {
      test('saving a start-only submission persists it unchanged', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);
        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName(
            'Sagra del Tartufo',
            activation: viewModel.activation,
          )
          ..fields.setStartCalendarDate(
            EventCalendarDate(2026, 8, 20),
            activation: viewModel.activation,
          )
          ..fields.setStartClockTime(
            EventClockTime(10, 30),
            activation: viewModel.activation,
          );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        final input = repository.createInputs.single;
        expect(input.startDate, DateTime.utc(2026, 8, 20, 8, 30));
        expect(input.endDate, isNull);
      });

      test(
        'an actively selected end date becomes end of day and saves',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
          );
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);

          viewModel
            ..fields.setCity('Isernia', activation: viewModel.activation)
            ..fields.setName(
              'Sagra del Tartufo',
              activation: viewModel.activation,
            )
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 8, 20),
              activation: viewModel.activation,
            )
            ..fields.setStartClockTime(
              EventClockTime(15, 0),
              activation: viewModel.activation,
            )
            // The date-only picker emits midnight for a same-day selection.
            ..fields.setEndCalendarDate(
              EventCalendarDate(2026, 8, 20),
              activation: viewModel.activation,
            );

          expect(
            viewModel.fields.endDate,
            DateTime.utc(2026, 8, 20, 21, 59, 59, 999, 999),
          );
          expect(viewModel.fields.endDate!.isUtc, isTrue);

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          expect(
            repository.createInputs.single.endDate,
            DateTime.utc(2026, 8, 20, 21, 59, 59, 999, 999),
          );
        },
      );

      test('end-only submissions cannot be created', () async {
        final repository = FakeAdminContentSubmissionRepository();
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName(
            'Sagra del Tartufo',
            activation: viewModel.activation,
          )
          ..fields.setEndCalendarDate(
            EventCalendarDate(2026, 8, 20),
            activation: viewModel.activation,
          );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);
        expect(viewModel.isDirty, isTrue);
      });

      test(
        'a normalized previous-day end still cannot precede the start',
        () async {
          final repository = FakeAdminContentSubmissionRepository();
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);

          viewModel
            ..fields.setCity('Isernia', activation: viewModel.activation)
            ..fields.setName(
              'Sagra del Tartufo',
              activation: viewModel.activation,
            )
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 8, 25),
              activation: viewModel.activation,
            )
            ..fields.setStartClockTime(
              EventClockTime(15, 0),
              activation: viewModel.activation,
            )
            ..fields.setEndCalendarDate(
              EventCalendarDate(2026, 8, 24),
              activation: viewModel.activation,
            );

          expect(viewModel.fields.endDate, isNull);
          expect(viewModel.fields.eventTimeIssue, EventTimeIssue.invalidRange);

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
          expect(repository.createInputs, isEmpty);
          expect(viewModel.isDirty, isTrue);
        },
      );

      test(
        'an equal loaded pair round-trips untouched through an update',
        () async {
          final loadedDate = DateTime.utc(2026, 8, 20, 10, 30, 15, 123, 456);
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
            getByIdResults: <int, Result<AdminSubmission>>{
              5: Result.success(
                sampleAdminSubmission(
                  id: 5,
                  startDate: loadedDate,
                  endDate: loadedDate,
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 5,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );
          expect(viewModel.fields.startDate, loadedDate);
          expect(viewModel.fields.startDate!.isUtc, isTrue);
          expect(viewModel.fields.endDate, loadedDate);

          viewModel.fields.setName(
            'Museo rinnovato',
            activation: viewModel.activation,
          );
          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          final input = repository.updateInputs.single;
          expect(input.startDate, loadedDate);
          expect(input.startDate!.isUtc, isTrue);
          expect(input.endDate, loadedDate);
          expect(input.endDate!.isUtc, isTrue);
        },
      );

      test(
        'moving the start date past the end moves the end to that day',
        () async {
          final repository = FakeAdminContentSubmissionRepository();
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);

          viewModel
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 8, 20),
              activation: viewModel.activation,
            )
            ..fields.setStartClockTime(
              EventClockTime(0, 0),
              activation: viewModel.activation,
            )
            ..fields.setEndCalendarDate(
              EventCalendarDate(2026, 8, 22),
              activation: viewModel.activation,
            )
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 8, 25),
              activation: viewModel.activation,
            );

          expect(
            viewModel.fields.endDate,
            DateTime.utc(2026, 8, 25, 21, 59, 59, 999, 999),
          );
          expect(viewModel.fields.endDate!.isUtc, isTrue);
        },
      );

      test(
        'moving a loaded UTC start past its end produces a UTC end of day',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
            getByIdResults: <int, Result<AdminSubmission>>{
              7: Result.success(
                sampleAdminSubmission(
                  id: 7,
                  startDate: DateTime.utc(2026, 8, 20, 1),
                  endDate: DateTime.utc(2026, 8, 20, 2),
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 7,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          viewModel.fields.setStartClockTime(
            EventClockTime(5, 0),
            activation: viewModel.activation,
          );

          expect(viewModel.fields.startDate, DateTime.utc(2026, 8, 20, 3));
          expect(viewModel.fields.startDate!.isUtc, isTrue);
          expect(
            viewModel.fields.endDate,
            DateTime.utc(2026, 8, 20, 21, 59, 59, 999, 999),
          );
          expect(viewModel.fields.endDate!.isUtc, isTrue);

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          final input = repository.updateInputs.single;
          expect(input.startDate!.isUtc, isTrue);
          expect(
            input.endDate,
            DateTime.utc(2026, 8, 20, 21, 59, 59, 999, 999),
          );
          expect(input.endDate!.isUtc, isTrue);
        },
      );

      test(
        'a date-only edit of a loaded UTC start keeps its UTC clock',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              11: Result.success(
                sampleAdminSubmission(
                  id: 11,
                  startDate: DateTime.utc(2026, 8, 20, 10, 30, 15, 123, 456),
                  endDate: DateTime.utc(2026, 8, 22, 18),
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 11,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          // The picker emits a local-represented calendar day.
          viewModel.fields.setStartCalendarDate(
            EventCalendarDate(2026, 8, 21),
            activation: viewModel.activation,
          );

          expect(
            viewModel.fields.startDate,
            DateTime.utc(2026, 8, 21, 10, 30, 15, 123, 456),
          );
          expect(viewModel.fields.startDate!.isUtc, isTrue);
          expect(viewModel.fields.endDate, DateTime.utc(2026, 8, 22, 18));
        },
      );

      test(
        'a date-only edit of a loaded local start keeps its local clock',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              12: Result.success(
                sampleAdminSubmission(
                  id: 12,
                  startDate: DateTime(2026, 8, 20, 9, 45),
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 12,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          viewModel.fields.setStartCalendarDate(
            EventCalendarDate(2026, 8, 25),
            activation: viewModel.activation,
          );

          expect(viewModel.fields.startDate, DateTime.utc(2026, 8, 25, 7, 45));
          expect(viewModel.fields.startDate!.isUtc, isTrue);
        },
      );

      test(
        'repairing an overtaken end after a date-only edit stays UTC',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              13: Result.success(
                sampleAdminSubmission(
                  id: 13,
                  startDate: DateTime.utc(2026, 8, 20, 22),
                  endDate: DateTime.utc(2026, 8, 20, 23),
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 13,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          viewModel.fields.setStartCalendarDate(
            EventCalendarDate(2026, 8, 21),
            activation: viewModel.activation,
          );

          expect(viewModel.fields.startDate, DateTime.utc(2026, 8, 20, 22));
          expect(viewModel.fields.startDate!.isUtc, isTrue);
          expect(viewModel.fields.endDate, DateTime.utc(2026, 8, 20, 23));
          expect(viewModel.fields.endDate!.isUtc, isTrue);
        },
      );

      test(
        'a date-only edit round-trips without shifting the instant',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
            getByIdResults: <int, Result<AdminSubmission>>{
              14: Result.success(
                sampleAdminSubmission(
                  id: 14,
                  startDate: DateTime.utc(2026, 8, 20, 10),
                  endDate: DateTime.utc(2026, 8, 22, 18),
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 14,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );
          viewModel
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 8, 21),
              activation: viewModel.activation,
            )
            ..fields.setName(
              'Sagra spostata',
              activation: viewModel.activation,
            );
          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          final wire = adminSubmissionInputToWireMap(
            repository.updateInputs.single,
          );
          // Only the calendar day changed: the stored instant keeps its 10:00Z
          // clock instead of being shifted by the local UTC offset.
          expect(wire['start_date'], '2026-08-21T10:00:00.000Z');
          expect(wire['end_date'], '2026-08-22T18:00:00.000Z');
        },
      );

      test('an automatic end repair still notifies exactly once', () async {
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            9: Result.success(
              sampleAdminSubmission(
                id: 9,
                startDate: DateTime(2026, 8, 20, 1),
                endDate: DateTime(2026, 8, 20, 2),
              ),
            ),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 9,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );
        var notifications = 0;
        viewModel
          ..addListener(() => notifications++)
          ..fields.setStartClockTime(
            EventClockTime(5, 0),
            activation: viewModel.activation,
          );

        expect(notifications, 1);
        expect(
          viewModel.fields.endDate,
          DateTime.utc(2026, 8, 20, 21, 59, 59, 999, 999),
        );
        expect(viewModel.fields.endDate!.isUtc, isTrue);
      });
    });

    group('Rome event-time policy', () {
      test(
        'date edit across the CET/CEST transition preserves Rome precision',
        () async {
          final loaded = DateTime.utc(2026, 3, 28, 9, 30, 15, 123, 456);
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              31: Result.success(
                sampleAdminSubmission(id: 31, startDate: loaded),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 31,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );
          viewModel.fields.setStartCalendarDate(
            EventCalendarDate(2026, 4, 1),
            activation: viewModel.activation,
          );

          expect(
            viewModel.fields.startDate,
            DateTime.utc(2026, 4, 1, 8, 30, 15, 123, 456),
          );
        },
      );

      test(
        'time edit preserves Rome date and existing sub-minute precision',
        () async {
          final loaded = DateTime.utc(2026, 8, 20, 8, 30, 15, 123, 456);
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              32: Result.success(
                sampleAdminSubmission(id: 32, startDate: loaded),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 32,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );
          viewModel.fields.setStartClockTime(
            EventClockTime(14, 45),
            activation: viewModel.activation,
          );

          expect(
            viewModel.fields.startDate,
            DateTime.utc(2026, 8, 20, 12, 45, 15, 123, 456),
          );
        },
      );

      test(
        'enabled incomplete event and live DST issue block repository writes',
        () async {
          final repository = FakeAdminContentSubmissionRepository();
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);
          viewModel
            ..fields.setCity('Isernia', activation: viewModel.activation)
            ..fields.setName('Sagra', activation: viewModel.activation)
            ..fields.setEventEnabled(
              enabled: true,
              activation: viewModel.activation,
            )
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 3, 29),
              activation: viewModel.activation,
            );

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );
          expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
          expect(repository.createInputs, isEmpty);

          viewModel
            ..fields.setStartClockTime(
              EventClockTime(1, 30),
              activation: viewModel.activation,
            )
            ..fields.setStartClockTime(
              EventClockTime(2, 30),
              activation: viewModel.activation,
            );
          final prior = viewModel.fields.startDate;
          expect(
            viewModel.fields.eventTimeIssue,
            EventTimeIssue.nonexistentLocalTime,
          );
          expect(viewModel.fields.startDate, prior);

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );
          expect(repository.createInputs, isEmpty);
        },
      );

      test(
        'DST overlap marks dirty once and a valid edit clears its issue',
        () async {
          final viewModel = await openAdminEditor();
          addTearDown(viewModel.dispose);
          viewModel
            ..fields.setStartCalendarDate(
              EventCalendarDate(2026, 10, 25),
              activation: viewModel.activation,
            )
            ..fields.setStartClockTime(
              EventClockTime(1, 30),
              activation: viewModel.activation,
            );
          final prior = viewModel.fields.startDate;
          var notifications = 0;
          viewModel
            ..addListener(() => notifications++)
            ..fields.setStartClockTime(
              EventClockTime(2, 30),
              activation: viewModel.activation,
            );
          expect(viewModel.fields.startDate, prior);
          expect(
            viewModel.fields.eventTimeIssue,
            EventTimeIssue.ambiguousLocalTime,
          );
          expect(viewModel.isDirty, isTrue);
          expect(notifications, 1);

          viewModel.fields.setStartClockTime(
            EventClockTime(3, 30),
            activation: viewModel.activation,
          );
          expect(viewModel.fields.eventTimeIssue, isNull);
        },
      );
    });

    group('coordinate draft semantics', () {
      test('create mode starts with an empty coordinate draft', () async {
        final viewModel = await openAdminEditor();
        addTearDown(viewModel.dispose);

        expect(viewModel.fields.latitudeText, '');
        expect(viewModel.fields.longitudeText, '');
        // Without a remote baseline the fields count as unsaved, but nothing
        // the moderator entered would be lost.
        expect(viewModel.isDirty, isTrue);
        expect(viewModel.hasDiscardableWork, isFalse);
      });

      test(
        'edit load hydrates existing coordinates without marking dirty',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              1: Result.success(
                sampleAdminSubmission(
                  latitude: 41.5575078,
                  longitude: 14.6485406,
                ),
              ),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(viewModel.dispose);

          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          expect(viewModel.fields.latitudeText, '41.5575078');
          expect(viewModel.fields.longitudeText, '14.6485406');
          expect(viewModel.isDirty, isFalse);
        },
      );

      test('load with null coordinates stays empty', () async {
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(sampleAdminSubmission()),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);

        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        expect(viewModel.fields.latitudeText, '');
        expect(viewModel.fields.longitudeText, '');
        expect(viewModel.isDirty, isFalse);
      });

      test('manual latitude and longitude edits each mark dirty', () async {
        final viewModel = await openAdminEditor();
        addTearDown(viewModel.dispose);
        var notifications = 0;

        viewModel
          ..addListener(() => notifications++)
          ..fields.setLatitudeText('41.5', activation: viewModel.activation);
        expect(viewModel.isDirty, isTrue);
        expect(notifications, 1);

        viewModel.fields.setLongitudeText(
          '14.6',
          activation: viewModel.activation,
        );
        expect(viewModel.isDirty, isTrue);
        expect(notifications, 2);
      });

      test(
        'map setCoordinates updates both values in one logical change',
        () async {
          final viewModel = await openAdminEditor();
          addTearDown(viewModel.dispose);
          var notifications = 0;

          viewModel
            ..addListener(() => notifications++)
            ..fields.setCoordinates(
              41.123456789,
              14.987654321,
              activation: viewModel.activation,
            );

          expect(viewModel.fields.latitudeText, '41.123457');
          expect(viewModel.fields.longitudeText, '14.987654');
          expect(viewModel.isDirty, isTrue);
          expect(notifications, 1);
        },
      );

      test('both-empty coordinates save as null and null', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation);
        expect(viewModel.isDirty, isTrue);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(repository.createInputs.single.latitude, isNull);
        expect(repository.createInputs.single.longitude, isNull);
      });

      test('a valid manual pair saves as doubles', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setLatitudeText(
            '41.5575078',
            activation: viewModel.activation,
          )
          ..fields.setLongitudeText(
            '14.6485406',
            activation: viewModel.activation,
          );
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(repository.createInputs.single.latitude, 41.5575078);
        expect(repository.createInputs.single.longitude, 14.6485406);
      });

      test('only one coordinate blocks persistence', () async {
        final repository = FakeAdminContentSubmissionRepository();
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setLatitudeText('41.55', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);

        viewModel
          ..fields.setLatitudeText('', activation: viewModel.activation)
          ..fields.setLongitudeText('14.64', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);
      });

      test('unparsable coordinates block persistence', () async {
        final repository = FakeAdminContentSubmissionRepository();
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setLatitudeText(
            'not-a-number',
            activation: viewModel.activation,
          )
          ..fields.setLongitudeText('14.64', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);
      });

      test('out-of-range coordinates block persistence', () async {
        final repository = FakeAdminContentSubmissionRepository();
        final latitudeViewModel = await openAdminEditor(repository: repository);
        addTearDown(latitudeViewModel.dispose);
        latitudeViewModel
          ..fields.setCity('Isernia', activation: latitudeViewModel.activation)
          ..fields.setName('Museo', activation: latitudeViewModel.activation)
          ..fields.setLatitudeText(
            '90.000001',
            activation: latitudeViewModel.activation,
          )
          ..fields.setLongitudeText(
            '0',
            activation: latitudeViewModel.activation,
          );
        await settleEditorRequest(
          admitted: latitudeViewModel.save.request(
            activation: latitudeViewModel.activation,
          ),
        );
        expect(latitudeViewModel.operations.save.snapshot.hasFailure, isTrue);

        latitudeViewModel
          ..fields.setLatitudeText(
            '-91',
            activation: latitudeViewModel.activation,
          )
          ..fields.setLongitudeText(
            '',
            activation: latitudeViewModel.activation,
          );
        await settleEditorRequest(
          admitted: latitudeViewModel.save.request(
            activation: latitudeViewModel.activation,
          ),
        );
        expect(latitudeViewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);

        final longitudeViewModel = await openAdminEditor(
          repository: repository,
        );
        addTearDown(longitudeViewModel.dispose);
        longitudeViewModel
          ..fields.setCity('Isernia', activation: longitudeViewModel.activation)
          ..fields.setName('Museo', activation: longitudeViewModel.activation)
          ..fields.setLatitudeText(
            '0',
            activation: longitudeViewModel.activation,
          )
          ..fields.setLongitudeText(
            '180.000001',
            activation: longitudeViewModel.activation,
          );
        await settleEditorRequest(
          admitted: longitudeViewModel.save.request(
            activation: longitudeViewModel.activation,
          ),
        );
        expect(longitudeViewModel.operations.save.snapshot.hasFailure, isTrue);

        longitudeViewModel.fields.setLongitudeText(
          '-180.5',
          activation: longitudeViewModel.activation,
        );
        await settleEditorRequest(
          admitted: longitudeViewModel.save.request(
            activation: longitudeViewModel.activation,
          ),
        );
        expect(longitudeViewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);
      });

      test('coordinates at exact legal boundaries save', () async {
        for (final (latitude, longitude) in const [
          (-90.0, -180.0),
          (90.0, 180.0),
        ]) {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
          );
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);
          viewModel
            ..fields.setCity('Isernia', activation: viewModel.activation)
            ..fields.setName('Museo', activation: viewModel.activation)
            ..fields.setLatitudeText(
              latitude.toString(),
              activation: viewModel.activation,
            )
            ..fields.setLongitudeText(
              longitude.toString(),
              activation: viewModel.activation,
            );
          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          expect(repository.createInputs.single.latitude, latitude);
          expect(repository.createInputs.single.longitude, longitude);
        }
      });

      test(
        'a location edit keeps promotion and rejection blocked while dirty',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              1: Result.success(sampleAdminSubmission()),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(viewModel.dispose);
          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );
          viewModel.fields.setLatitudeText(
            '41',
            activation: viewModel.activation,
          );

          await settleEditorRequest(
            admitted: viewModel.moderation.requestPromote(
              AdminPromotionTarget.place,
              activation: viewModel.activation,
            ),
          );
          await settleEditorRequest(
            admitted: viewModel.moderation.requestReject(
              activation: viewModel.activation,
            ),
          );

          expect(viewModel.operations.promote.snapshot.hasFailure, isTrue);
          expect(viewModel.operations.reject.snapshot.hasFailure, isTrue);
          expect(repository.promoteCalls, isEmpty);
          expect(repository.rejectIds, isEmpty);
        },
      );

      test('successful save clears dirty exactly like other fields', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setCoordinates(41.5, 14.6, activation: viewModel.activation);
        expect(viewModel.isDirty, isTrue);

        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(viewModel.isDirty, isFalse);
      });

      test(
        'loaded coordinates survive unrelated field edits and Save',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 3,
          );
          addTearDown(viewModel.dispose);
          repository.getByIdResults[3] = Result.success(
            sampleAdminSubmission(id: 3, latitude: 41.9, longitude: 14.9),
          );
          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          viewModel.fields.setName(
            'Nuovo nome',
            activation: viewModel.activation,
          );
          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          expect(repository.updateIds, <int>[3]);
          expect(repository.updateInputs.single.latitude, 41.9);
          expect(repository.updateInputs.single.longitude, 14.9);
        },
      );

      test(
        'map-selected coordinates survive unrelated field edits and Save',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            echoWrites: true,
          );
          final viewModel = await openAdminEditor(repository: repository);
          addTearDown(viewModel.dispose);

          viewModel
            ..fields.setCity('Isernia', activation: viewModel.activation)
            ..fields.setName('Museo', activation: viewModel.activation)
            ..fields.setCoordinates(
              41.123456789,
              14.987654321,
              activation: viewModel.activation,
            )
            ..fields.setDescription(
              description: 'Testo',
              descriptionDelta: null,
              activation: viewModel.activation,
            );
          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.completed, isTrue);
          expect(repository.createInputs.single.latitude, 41.123457);
          expect(repository.createInputs.single.longitude, 14.987654);
        },
      );

      test('loaded high-precision coordinates persist bit-exact', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
          getByIdResults: <int, Result<AdminSubmission>>{
            1: Result.success(
              sampleAdminSubmission(
                latitude: 41.5575078123,
                longitude: 14.6485406789,
              ),
            ),
          },
        );
        final viewModel = await openAdminEditor(
          repository: repository,
          submissionId: 1,
        );
        addTearDown(viewModel.dispose);
        await settleEditorRequest(
          admitted: viewModel.requestLoad(activation: viewModel.activation),
        );

        viewModel.fields.setName('Solo nome', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(repository.updateInputs.single.latitude, 41.5575078123);
        expect(repository.updateInputs.single.longitude, 14.6485406789);
      });

      test(
        'legacy half-pair row hydrates asymmetrically and blocks save',
        () async {
          final repository = FakeAdminContentSubmissionRepository(
            getByIdResults: <int, Result<AdminSubmission>>{
              1: Result.success(sampleAdminSubmission(latitude: 41.5)),
            },
          );
          final viewModel = await openAdminEditor(
            repository: repository,
            submissionId: 1,
          );
          addTearDown(viewModel.dispose);
          await settleEditorRequest(
            admitted: viewModel.requestLoad(activation: viewModel.activation),
          );

          expect(viewModel.fields.latitudeText, '41.5');
          expect(viewModel.fields.longitudeText, '');
          // A half pair never matches a remote projection, so it needs a fix.
          expect(viewModel.isDirty, isTrue);

          await settleEditorRequest(
            admitted: viewModel.save.request(activation: viewModel.activation),
          );

          expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
          expect(repository.updateIds, isEmpty);
        },
      );

      test('single decimal comma parses and saves', () async {
        final repository = FakeAdminContentSubmissionRepository(
          echoWrites: true,
        );
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setLatitudeText('41,55', activation: viewModel.activation)
          ..fields.setLongitudeText('14,62', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.completed, isTrue);
        expect(repository.createInputs.single.latitude, 41.55);
        expect(repository.createInputs.single.longitude, 14.62);
      });

      test('multiple commas block persistence', () async {
        final repository = FakeAdminContentSubmissionRepository();
        final viewModel = await openAdminEditor(repository: repository);
        addTearDown(viewModel.dispose);

        viewModel
          ..fields.setCity('Isernia', activation: viewModel.activation)
          ..fields.setName('Museo', activation: viewModel.activation)
          ..fields.setLatitudeText('41,55,5', activation: viewModel.activation)
          ..fields.setLongitudeText('14,62', activation: viewModel.activation);
        await settleEditorRequest(
          admitted: viewModel.save.request(activation: viewModel.activation),
        );

        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(repository.createInputs, isEmpty);
      });
    });
  });
}
