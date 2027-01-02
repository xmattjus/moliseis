import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/data/mappers/admin_submission_mapper.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/admin_editor_opener.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_logger.dart';

void main() {
  late AdminSubmissionEditorViewModel owner;

  testOwnerUI(
    'RF1.1/RF1.3/RF3.1 Save outcomes survive error and equal successes',
    (tester) async {
      final first = Completer<Result<AdminSubmission>>();
      final second = Completer<Result<AdminSubmission>>();
      final third = Completer<Result<AdminSubmission>>();
      final repository = FakeAdminContentSubmissionRepository()
        ..echoWrites = true
        ..pendingCreate = first;
      owner = await openAdminEditor(repository: repository, tester: tester);
      owner
        ..fields.setCity('Campobasso', activation: owner.activation)
        ..fields.setName('Snapshot A', activation: owner.activation);
      final observed = <int>[];
      owner.addListener(() {
        final id = owner.operations.save.executionId;
        if (id != null &&
            !owner.operations.save.snapshot.isRunning &&
            !owner.operations.save.snapshot.idle &&
            !observed.contains(id)) {
          observed.add(id);
        }
      });
      expect(owner.operations.save.snapshot.idle, isTrue);
      expect(owner.save.request(activation: owner.activation), isTrue);
      final firstId = owner.operations.save.executionId;
      expect(owner.save.request(activation: owner.activation), isFalse);
      expect(owner.operations.save.executionId, firstId);
      await pumpCommandTurns(tester);
      expect(repository.createInputs.single.name, 'Snapshot A');
      final expectedError = TestException('first attempt');
      first.complete(Result.error(expectedError));
      await pumpCommandTurns(tester);
      expect(owner.operations.save.snapshot.domainError, same(expectedError));
      expect(owner.save.canRequest, isTrue);

      repository.pendingCreate = second;
      expect(owner.save.request(activation: owner.activation), isTrue);
      final secondId = owner.operations.save.executionId;
      expect(secondId, greaterThan(firstId!));
      await pumpCommandTurns(tester);
      await pumpCommandTurns(tester);
      expect(owner.operations.mutationRunning, isTrue);
      expect(owner.operations.save.snapshot.isRunning, isTrue);
      expect(repository.createInputs, hasLength(2));
      second.complete(Result.success(sampleAdminSubmission(id: 99)));
      await pumpCommandTurns(tester);
      expect(owner.operations.save.snapshot.completed, isTrue);
      expect(owner.submissionId, 99);

      // The adopted submission is updated, never created again.
      repository.pendingUpdate = third;
      owner.fields.setName('Snapshot B', activation: owner.activation);
      expect(owner.save.request(activation: owner.activation), isTrue);
      final thirdId = owner.operations.save.executionId;
      await pumpCommandTurns(tester);
      expect(repository.updateInputs.single.name, 'Snapshot B');
      third.complete(Result.success(sampleAdminSubmission(id: 99)));
      await pumpCommandTurns(tester);
      expect(owner.operations.save.snapshot.completed, isTrue);
      expect(repository.createInputs, hasLength(2));
      expect(repository.updateIds, [99]);
      expect(observed, [firstId, secondId, thirdId]);
    },
    disposeOwners: () => owner.dispose(),
  );

  testOwnerUI('E6 terminal notification admits one new Save '
      'without clearing its busy state', (tester) async {
    final first = Completer<Result<AdminSubmission>>();
    final second = Completer<Result<AdminSubmission>>();
    final repository = FakeAdminContentSubmissionRepository()
      ..echoWrites = true
      ..pendingCreate = first;
    owner = await openAdminEditor(repository: repository, tester: tester);
    owner
      ..fields.setCity('Campobasso', activation: owner.activation)
      ..fields.setName('Captured draft', activation: owner.activation);
    var admittedNext = false;
    bool? acceptedNext;
    (bool, bool)? atReentrantAdmission;
    int? nextEffect;
    owner.addListener(() {
      if (!owner.operations.save.snapshot.completed || admittedNext) return;
      admittedNext = true;
      repository.pendingUpdate = second;
      owner.fields.setName('Changed on success', activation: owner.activation);
      acceptedNext = owner.save.request(activation: owner.activation);
      nextEffect = owner.operations.save.executionId;
      atReentrantAdmission = (
        owner.operations.mutationRunning,
        owner.operations.save.snapshot.isRunning,
      );
    });
    expect(owner.save.request(activation: owner.activation), isTrue);
    final firstEffect = owner.operations.save.executionId;
    await pumpCommandTurns(tester);
    first.complete(Result.success(sampleAdminSubmission()));
    await pumpCommandTurns(tester);
    await pumpCommandTurns(tester);
    expect(admittedNext, isTrue);
    expect(acceptedNext, isTrue);
    expect(atReentrantAdmission, (true, true));
    expect(nextEffect, greaterThan(firstEffect!));
    expect(repository.createInputs, hasLength(1));
    expect(repository.updateInputs.single.name, 'Changed on success');
    expect(owner.operations.save.executionId, nextEffect);
    expect(owner.operations.mutationRunning, isTrue);
    expect(owner.operations.save.snapshot.isRunning, isTrue);
    expect(owner.save.request(activation: owner.activation), isFalse);
    second.complete(Result.success(sampleAdminSubmission()));
    await pumpCommandTurns(tester);
    expect(repository.createInputs, hasLength(1));
    expect(repository.updateIds, [1]);
    expect(owner.operations.mutationRunning, isFalse);
    expect(owner.operations.save.snapshot.completed, isTrue);
  }, disposeOwners: () => owner.dispose());

  testOwnerUI(
    'RF1.4 second Save retains raw reporting beyond upstream teardown',
    (tester) async {
      final logger = MockLogger();
      addTearDown(installCommandTestReporting(logger));
      final repository = FakeAdminContentSubmissionRepository()
        ..echoWrites = true;
      owner = await openAdminEditor(repository: repository, tester: tester);
      owner
        ..fields.setCity('Campobasso', activation: owner.activation)
        ..fields.setName('First', activation: owner.activation);
      expect(owner.save.request(activation: owner.activation), isTrue);
      await pumpCommandTurns(tester);
      final second = Completer<Result<AdminSubmission>>();
      repository.pendingUpdate = second;
      owner.fields.setName('Second', activation: owner.activation);
      expect(owner.save.request(activation: owner.activation), isTrue);
      await pumpCommandTurns(tester);
      expect(repository.updateIds, [1]);
      final frozen = owner.operations.save.snapshot;
      var notifications = 0;
      owner
        ..addListener(() => notifications++)
        ..dispose();
      await pumpCommandTurns(tester);
      await tester.pump(const Duration(milliseconds: 51));
      final error = StateError('original second Save');
      final stack = StackTrace.current;
      second.completeError(error, stack);
      await pumpCommandTurns(tester);
      expect(logger.calls, hasLength(1));
      expect(logger.calls.single.error, same(error));
      expect(
        logger.calls.single.stackTrace.toString(),
        contains('commands_test.dart'),
      );
      expect(owner.operations.save.snapshot, same(frozen));
      expect(notifications, 0);
      owner.dispose();
      await pumpCommandTurns(tester);
    },
    disposeOwners: () => owner.dispose(),
  );

  for (
    var lane = 0;
    lane < AdminEditorCommandHarness.laneNames.length;
    lane++
  ) {
    for (final kind in ['StateError', 'TypeError', 'AssertionError']) {
      late AdminEditorCommandHarness harness;
      testOwnerUI(
        'A4/L1/L2 ${AdminEditorCommandHarness.laneNames[lane]} late $kind',
        (tester) async {
          final logger = MockLogger();
          addTearDown(installCommandTestReporting(logger));
          final uncaught = <Object>[];
          late Zone operationZone;
          runZonedGuarded(() {
            operationZone = Zone.current;
            harness = AdminEditorCommandHarness();
          }, (error, stack) => uncaught.add(error));
          await operationZone.run(harness.open);
          operationZone.run(() => expect(harness.requests[0](), isTrue));
          await pumpCommandTurns(tester);
          harness.hold();
          final association = operationZone.run(
            Completer<Result<AdminSubmissionAsset>>.new,
          );
          harness.repository.pendingAddAsset = association;
          operationZone.run(() => expect(harness.requests[lane](), isTrue));
          await pumpCommandTurns(tester);
          expect(harness.calls[lane], 1);
          final adding = lane == 4;
          if (adding) {
            // Disposal abandons a native picker, so fail at the association.
            harness.pickerGate.complete(
              XFile.fromData(Uint8List(1), path: '/controlled/image.jpg'),
            );
            await pumpCommandTurns(tester);
            expect(harness.repository.addAssetCalls, hasLength(1));
          }
          final snapshots = harness.snapshots;
          var notifications = 0;
          harness.owner.addListener(() => notifications++);
          harness.owner.dispose();
          await pumpCommandTurns(tester);
          await tester.pump(const Duration(milliseconds: 51));
          final error = switch (kind) {
            'StateError' => StateError('late original'),
            'TypeError' => TypeError(),
            _ => AssertionError('fail loud'),
          };
          final stack = StackTrace.fromString('originalEditorRepository:7:3');
          if (adding) {
            association.completeError(error, stack);
          } else {
            harness.releaseLane(lane, error: error, stackTrace: stack);
          }
          await pumpCommandTurns(tester);
          if (kind == 'AssertionError') {
            expect(uncaught, [same(error)]);
            expect(logger.calls, isEmpty);
          } else {
            expect(uncaught, isEmpty);
            expect(logger.calls, hasLength(1));
            expect(logger.calls.single.error, same(error));
            expect(
              logger.calls.single.stackTrace.toString(),
              contains('originalEditorRepository'),
            );
          }
          expect(harness.snapshots, snapshots);
          expect(notifications, 0);
          expect(harness.calls[lane], 1);
          await tester.pump(const Duration(milliseconds: 51));
          await pumpCommandTurns(tester);
          await pumpCommandTurns(tester);
          expect(harness.snapshots, snapshots);
          expect(notifications, 0);
          expect(tester.takeException(), isNull);
        },
        disposeOwners: () => harness.owner.dispose(),
      );
    }
  }

  testOwnerUI('L1 disposal abandons a native picker and its late failure', (
    tester,
  ) async {
    final logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
    final harness = AdminEditorCommandHarness();
    owner = harness.owner;
    await harness.open();
    expect(harness.requests[0](), isTrue);
    await pumpCommandTurns(tester);
    expect(harness.requests[4](), isTrue);
    await pumpCommandTurns(tester);
    expect(harness.picker.pickImageSources, hasLength(1));
    owner.dispose();
    final snapshots = harness.snapshots;
    await pumpCommandTurns(tester);
    harness.releaseLane(4, error: StateError('late picker'));
    await pumpCommandTurns(tester);
    expect(logger.calls, isEmpty);
    expect(harness.snapshots, snapshots);
    expect(harness.content.uploadedImages, isEmpty);
    expect(harness.repository.addAssetCalls, isEmpty);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => owner.dispose());

  for (final create in [true, false]) {
    for (final outcome in ['success', 'expected', 'runtime']) {
      testOwnerUI('A6/S1/S2 immutable Save create=$create outcome=$outcome', (
        tester,
      ) async {
        final logger = MockLogger();
        addTearDown(installCommandTestReporting(logger));
        final gate = Completer<Result<AdminSubmission>>();
        final repository = FakeAdminContentSubmissionRepository(
          getByIdResults: {1: Result.success(sampleAdminSubmission())},
        )..echoWrites = true;
        owner = await openAdminEditor(
          repository: repository,
          submissionId: create ? null : 1,
          tester: tester,
        );
        if (!create) {
          expect(owner.requestLoad(activation: owner.activation), isTrue);
          await pumpCommandTurns(tester);
        }
        final attributes = <String, dynamic>{'bold': true};
        final delta = <Map<String, dynamic>>[
          {'insert': 'original', 'attributes': attributes},
        ];
        owner
          ..fields.setCity('Original city', activation: owner.activation)
          ..fields.setName('Original name', activation: owner.activation)
          ..fields.setDescription(
            description: 'Original',
            descriptionDelta: delta,
            activation: owner.activation,
          );
        if (create) {
          repository.pendingCreate = gate;
        } else {
          repository.pendingUpdate = gate;
        }
        expect(owner.save.request(activation: owner.activation), isTrue);
        attributes['bold'] = false;
        delta.first['insert'] = 'aliased';
        owner.fields.setName(
          'Newer unsaved name',
          activation: owner.activation,
        );
        await pumpCommandTurns(tester);
        final persisted = create
            ? repository.createInputs.single
            : repository.updateInputs.single;
        expect(persisted.name, 'Original name');
        expect(persisted.descriptionDelta!.first['insert'], 'original');
        expect(
          (persisted.descriptionDelta!.first['attributes'] as Map)['bold'],
          isTrue,
        );
        expect(
          () => persisted.descriptionDelta!.first['insert'] = 'mutate',
          throwsUnsupportedError,
        );
        final error = StateError('save boundary');
        final stack = StackTrace.fromString('originalSaveBoundary:9:2');
        switch (outcome) {
          case 'success':
            gate.complete(Result.success(sampleAdminSubmission(id: 88)));
          case 'expected':
            gate.complete(Result.error(TestException('expected')));
          case 'runtime':
            gate.completeError(error, stack);
        }
        await pumpCommandTurns(tester);
        expect(owner.fields.name, 'Newer unsaved name');
        expect(owner.isDirty, isTrue);
        expect(owner.submissionId, switch ((create, outcome)) {
          (false, _) => 1,
          (true, 'success') => 88,
          (true, _) => null,
        });
        expect(logger.calls, hasLength(outcome == 'runtime' ? 1 : 0));
        expect(owner.operations.save.snapshot.completed, outcome == 'success');
        if (outcome == 'runtime') {
          expect(owner.operations.save.snapshot.unexpectedError, same(error));
          expect(
            owner.operations.save.snapshot.stackTrace.toString(),
            allOf(contains('originalSaveBoundary'), contains('9:2')),
          );
          expect(
            owner.operations.save.snapshot.stackTrace,
            same(logger.calls.single.stackTrace),
          );
          expect(owner.operations.save.snapshot.errorReaction, isNotNull);
          expect(logger.calls.single.error, same(error));
          expect(
            logger.calls.single.stackTrace.toString(),
            allOf(contains('originalSaveBoundary'), contains('9:2')),
          );
        }
        final firstId = owner.operations.save.executionId;
        repository
          ..pendingCreate = null
          ..pendingUpdate = null;
        if (!create && outcome != 'success') {
          // Only a read-back at the captured version authorizes the retry of
          // an Update without a known outcome.
          expect(owner.save.request(activation: owner.activation), isFalse);
          expect(
            owner.save.requestReadBack(activation: owner.activation),
            isTrue,
          );
          await pumpCommandTurns(tester);
          expect(owner.save.request(activation: owner.activation), isFalse);
          expect(
            owner.save.request(
              resumeCaptured: true,
              activation: owner.activation,
            ),
            isTrue,
          );
          await pumpCommandTurns(tester);
          expect(repository.updateInputs.last.name, 'Original name');
          expect(owner.fields.name, 'Newer unsaved name');
          expect(owner.isDirty, isTrue);
        }
        expect(owner.save.request(activation: owner.activation), isTrue);
        await pumpCommandTurns(tester);
        expect(owner.operations.save.snapshot.completed, isTrue);
        expect(owner.operations.save.executionId, greaterThan(firstId!));
        expect(owner.isDirty, isFalse);
        // A Create without a known outcome is replayed as captured first.
        expect(
          repository.createInputs.map((input) => input.name),
          everyElement('Original name'),
        );
        expect(
          repository.createInputs,
          hasLength(switch ((create, outcome)) {
            (false, _) => 0,
            (true, 'success') => 1,
            (true, _) => 2,
          }),
        );
        expect(
          repository.createClientSubmissionIds.toSet().length,
          create ? 1 : 0,
        );
        expect(repository.updateInputs.last.name, 'Newer unsaved name');
      }, disposeOwners: () => owner.dispose());
    }
  }

  testOwnerUI(
    'S3/S4 public Load is exclusive and keeps field edits through a dirty reload',
    (tester) async {
      final gate = Completer<Result<AdminSubmission>>();
      final repository = FakeAdminContentSubmissionRepository()
        ..onGetById = (_) => gate.future;
      owner = await openAdminEditor(
        repository: repository,
        submissionId: 1,
        tester: tester,
      );
      expect(owner.requestLoad(activation: owner.activation), isTrue);
      final revision = owner.editorRevision;
      owner
        ..fields.setName('kept', activation: owner.activation)
        ..fields.setCoordinates(41, 14, activation: owner.activation)
        ..fields.setDescription(
          description: 'kept',
          descriptionDelta: null,
          activation: owner.activation,
        );
      expect(owner.fields.name, 'kept');
      expect(owner.fields.latitudeText, '41.000000');
      expect(owner.fields.description, 'kept');
      expect(owner.editorRevision, greaterThan(revision));
      expect(owner.isDirty, isTrue);
      expect(owner.save.request(activation: owner.activation), isFalse);
      expect(
        owner.moderation.requestReject(activation: owner.activation),
        isFalse,
      );
      await pumpCommandTurns(tester);
      gate.complete(Result.success(sampleAdminSubmission(name: 'Loaded')));
      await pumpCommandTurns(tester);
      expect(owner.fields.name, 'kept');
      owner.fields.setName('Dirty', activation: owner.activation);
      final loadId = owner.operations.load.executionId;
      expect(owner.requestLoad(activation: owner.activation), isTrue);
      expect(owner.operations.load.executionId, greaterThan(loadId!));
      await pumpCommandTurns(tester);
      expect(repository.getByIdIds, [1, 1]);
      expect(owner.fields.name, 'Dirty');
      expect(owner.isDirty, isTrue);
      expect(repository.updateIds, isEmpty);
    },
    disposeOwners: () => owner.dispose(),
  );

  testOwnerUI(
    'RF3.1 Save Success then Error then equal Success never inherits closure',
    (tester) async {
      final result = Result.success(sampleAdminSubmission(id: 99));
      final repository = FakeAdminContentSubmissionRepository(
        createResult: result,
      )..echoWrites = true;
      owner = await openAdminEditor(repository: repository, tester: tester);
      owner
        ..fields.setCity('Campobasso', activation: owner.activation)
        ..fields.setName('Stable draft', activation: owner.activation);
      final runningIds = <int>[];
      final terminals = <int>[];
      owner.addListener(() {
        final id = owner.operations.save.executionId;
        if (id == null) return;
        if (owner.operations.save.snapshot.isRunning &&
            !runningIds.contains(id)) {
          runningIds.add(id);
          expect(owner.save.request(activation: owner.activation), isFalse);
        } else if (!owner.operations.save.snapshot.idle &&
            !owner.operations.save.snapshot.isRunning &&
            !terminals.contains(id)) {
          terminals.add(id);
        }
      });
      expect(owner.save.request(activation: owner.activation), isTrue);
      await pumpCommandTurns(tester);
      final a = owner.operations.save.executionId;
      expect(owner.operations.save.snapshot.completed, isTrue);
      expect(owner.submissionId, 99);

      final error = TestException('B expected');
      repository.updateResult = Result.error(error);
      owner.fields.setName('Changed draft', activation: owner.activation);
      expect(owner.save.request(activation: owner.activation), isTrue);
      await pumpCommandTurns(tester);
      final b = owner.operations.save.executionId;
      expect(owner.operations.save.snapshot.domainError, same(error));
      // The Update may have committed: its edit and intent stay unresolved.
      expect(owner.isDirty, isTrue);
      expect(owner.save.request(activation: owner.activation), isFalse);
      expect(
        owner.save.request(resumeCaptured: true, activation: owner.activation),
        isFalse,
      );

      expect(owner.save.requestReadBack(activation: owner.activation), isTrue);
      final readBack = owner.operations.load.executionId;
      await pumpCommandTurns(tester);
      expect({a, b}, isNot(contains(readBack)));
      expect(owner.operations.load.snapshot.completed, isTrue);
      expect(owner.operations.save.executionId, b);
      expect(owner.operations.save.snapshot.domainError, same(error));
      expect(owner.save.request(activation: owner.activation), isFalse);

      repository.updateResult = Result.success(sampleAdminSubmission(id: 99));
      expect(
        owner.save.request(resumeCaptured: true, activation: owner.activation),
        isTrue,
      );
      await pumpCommandTurns(tester);
      final c = owner.operations.save.executionId;
      expect(owner.isDirty, isFalse);
      expect(repository.createInputs, hasLength(1));
      expect(repository.updateIds, [99, 99]);
      final [firstUpdate, retriedUpdate] = repository.updateInputs;
      expect(firstUpdate.name, 'Changed draft');
      expect(
        adminSubmissionInputToWireMap(retriedUpdate),
        adminSubmissionInputToWireMap(firstUpdate),
      );
      expect(repository.updateExpectedModifiedAt.first, isNotNull);
      expect(repository.updateExpectedModifiedAt.toSet(), hasLength(1));
      expect(owner.operations.save.snapshot.data, isA<Success<void>>());
      expect(runningIds, [a, b, c]);
      expect(terminals, [a, b, c]);
      expect({a, b, c}, hasLength(3));
    },
    disposeOwners: () => owner.dispose(),
  );

  for (
    var lane = 0;
    lane < AdminEditorCommandHarness.laneNames.length;
    lane++
  ) {
    late AdminEditorCommandHarness harness;
    testOwnerUI(
      'E11/A3/L1 ${AdminEditorCommandHarness.laneNames[lane]} revoke inside admission notify',
      (tester) async {
        harness = AdminEditorCommandHarness();
        await harness.open();
        expect(
          harness.owner.requestLoad(activation: harness.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        harness.hold();
        var notifications = 0;
        harness.owner.addListener(() {
          notifications++;
          if (harness.snapshots.any((snapshot) => snapshot.isRunning)) {
            harness.owner.dispose();
          }
        });
        expect(harness.requests[lane](), isTrue);
        final frozen = harness.snapshots;
        final atRevocation = notifications;
        expect(frozen[lane].completed, isFalse);
        expect(harness.owner.isDisposed, isTrue);
        await pumpCommandTurns(tester);
        expect(harness.calls, everyElement(0));
        expect(harness.snapshots, frozen);
        await tester.pump(const Duration(milliseconds: 51));
        await pumpCommandTurns(tester);
        await pumpCommandTurns(tester);
        expect(harness.calls, everyElement(0));
        expect(harness.snapshots, frozen);
        expect(harness.owner.operations.mutationRunning, isFalse);
        expect(harness.owner.operations.load.isRunning, isFalse);
        expect(harness.requests[lane](), isFalse);
        expect(notifications, atRevocation);
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => harness.owner.dispose(),
    );
  }

  testOwnerUI(
    'A4/L2 live assertion is fail-loud without synthetic success or retry',
    (tester) async {
      final logger = MockLogger();
      addTearDown(installCommandTestReporting(logger));
      final uncaught = <Object>[];
      late Zone operationZone;
      late AdminEditorCommandHarness harness;
      runZonedGuarded(() {
        operationZone = Zone.current;
        harness = AdminEditorCommandHarness();
        owner = harness.owner;
      }, (error, stack) => uncaught.add(error));
      await operationZone.run(harness.open);
      operationZone.run(
        () => expect(owner.requestLoad(activation: owner.activation), isTrue),
      );
      await pumpCommandTurns(tester);
      harness.hold();
      operationZone.run(
        () => expect(owner.save.request(activation: owner.activation), isTrue),
      );
      await pumpCommandTurns(tester);
      final original = AssertionError('original assertion');
      harness.releaseLane(1, error: original);
      await pumpCommandTurns(tester);
      expect(uncaught, [same(original)]);
      expect(logger.calls, isEmpty);
      expect(owner.operations.save.snapshot.completed, isFalse);
      expect(owner.operations.save.snapshot.domainError, isNull);
      expect(owner.save.canRequest, isFalse);
      harness.repository.onGetById = null;
      expect(owner.save.request(activation: owner.activation), isFalse);
      await pumpCommandTurns(tester);
      expect(owner.operations.save.snapshot.completed, isFalse);
      expect(harness.saveRefreshes, 1);
      expect(harness.repository.updateIds, isEmpty);
    },
    disposeOwners: () => owner.dispose(),
  );
}
