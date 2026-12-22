import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/utils/result.dart';

import '../../../support/admin_editor_reopen_fixture.dart';
import '../../../support/command_test_support.dart';
import '../../../support/fake_image_picker.dart';
import '../../../support/fake_repositories.dart';

/// Which work may refuse Back, and for how long
/// (OpenSpec change `fix-admin-editor-reopen-admission`, group 2).
void main() {
  late AdminEditorReopenFixture fixture;
  setUp(() => fixture = AdminEditorReopenFixture());

  bool canPop(WidgetTester tester) =>
      fixture.route(tester).popDisposition != RoutePopDisposition.doNotPop;

  testOwnerUI('only current work refuses Back in a new submission', (
    tester,
  ) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    await fixture.enter(tester, EarlierWork.reject);
    expect(fixture.owner.canRequestExit, isFalse);
    fixture.harness.back(tester);
    await fixture.frames(tester);
    expect(fixture.editorOpen, isTrue, reason: 'own mutation');
    expect(find.byType(UnsavedChangesDialog), findsNothing);

    fixture.replaceAuthority();
    await fixture.frames(tester);
    fixture.harness.pushEditor(tester);
    await fixture.frames(tester);
    expect(fixture.owner.operationRunning, isTrue);
    expect(fixture.owner.canRequestSave, isFalse, reason: 'still reserved');
    await fixture.leave(tester);
    fixture.settle(EarlierWork.reject);
    await fixture.frames(tester);
  }, disposeOwners: () => fixture.dispose());

  for (final read in ['first load', 'retry', 'reload', 'moderation refresh']) {
    for (final outcome in WorkOutcome.values) {
      testOwnerUI('a $read that ended (${outcome.name}) never refuses Back', (
        tester,
      ) async {
        final refresh = read == 'moderation refresh';
        await fixture.start(tester, external: refresh);
        final repository = fixture.harness.repository;
        if (read == 'retry') {
          repository.getByIdResults[1] = Result.error(TestException('offline'));
        }
        if (read != 'first load') await fixture.open(tester, 1);
        final request = fixture.holdRead();
        final activation = fixture.owner.activation;
        switch (read) {
          case 'first load':
            await fixture.open(tester, 1);
          case 'moderation refresh':
            repository.rejectResult = const Result.error(
              AdminContentSubmissionApiException(
                statusCode: 409,
                code: 'SOURCE_CHANGED',
                message: 'Changed.',
              ),
            );
            expect(fixture.owner.requestReject(activation: activation), isTrue);
          default:
            expect(fixture.owner.requestLoad(activation: activation), isTrue);
        }
        await fixture.frames(tester);
        expect(fixture.reads, hasLength(read == 'first load' ? 1 : 2));
        expect(fixture.local.state!.hydrationPending, isTrue);
        // Only a read admitted before any detail leaves Back available.
        final first = read == 'first load' || read == 'retry';
        expect(fixture.owner.canRequestExit, first);
        expect(canPop(tester), first);

        AdminEditorReopenFixture.complete(
          request,
          outcome,
          fixture.detail(1, external: refresh),
        );
        await fixture.frames(tester);
        fixture.expectReported(outcome);
        expect(fixture.local.state!.hydrationPending, isFalse);
        expect(fixture.owner.canRequestLoad, isTrue);
        expect(canPop(tester), isTrue);
        await tester.pump(const Duration(seconds: 10));
        await fixture.leave(tester);
      }, disposeOwners: () => fixture.dispose());
    }
  }

  for (final outcome in WorkOutcome.values) {
    testOwnerUI('typing during a reload (${outcome.name}) still asks on Back', (
      tester,
    ) async {
      await fixture.start(tester);
      await fixture.open(tester, 1);
      final request = fixture.holdRead();
      final owner = fixture.owner;
      expect(owner.requestLoad(activation: owner.activation), isTrue);
      await fixture.frames(tester);
      owner.setName('Typed', activation: owner.activation);
      await tester.pump();
      expect(owner.canRequestExit, isFalse);
      AdminEditorReopenFixture.complete(request, outcome, fixture.detail(1));
      await fixture.frames(tester);
      expect(fixture.local.state!.hydrationPending, isFalse);
      expect(owner.name, 'Typed');
      fixture.harness.back(tester);
      await fixture.frames(tester);
      expect(find.byType(UnsavedChangesDialog), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await fixture.frames(tester);
      expect(owner.name, 'Typed');
      expect(fixture.editorOpen, isTrue);
    }, disposeOwners: () => fixture.dispose());
  }

  testOwnerUI('a conflicting reload keeps its comparison usable', (
    tester,
  ) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    final owner = fixture.owner
      ..setName('Typed', activation: fixture.owner.activation);
    fixture.harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Changed remotely',
        description: null,
        startDate: DateTime.utc(2026, 9, 20, 10),
        modifiedAtToken: '2026-08-21T00:00:00.123456Z',
      ),
    );
    expect(owner.requestLoad(activation: owner.activation), isTrue);
    await fixture.frames(tester);
    final observation = owner.recoveryObservation;
    expect(observation, isNotNull);
    expect(owner.canRequestExit, isTrue);
    expect(
      owner.requestReconcile(
        observation!,
        acceptRemote: true,
        activation: owner.activation,
      ),
      isTrue,
    );
    await fixture.frames(tester);
    expect(owner.name, 'Changed remotely');
    expect(owner.hasDiscardableWork, isFalse);
  }, disposeOwners: () => fixture.dispose());

  for (final gesture in ['AppBar Back', 'system Back', 'Escape']) {
    for (final target in [1, 2]) {
      testOwnerUI('$gesture leaves a first load, then $target opens', (
        tester,
      ) async {
        await fixture.start(tester);
        final read = fixture.holdRead();
        await fixture.open(tester, 1);
        expect(fixture.owner.loading, isTrue);
        switch (gesture) {
          case 'AppBar Back':
            await tester.tap(find.byType(BackButton));
          case 'system Back':
            await tester.binding.handlePopRoute();
          default:
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await fixture.frames(tester);
        expect(fixture.editorOpen, isFalse);
        expect(find.byType(AdminDashboardScreen), findsOneWidget);
        expect(find.byType(UnsavedChangesDialog), findsNothing);
        fixture.harness.repository.onGetById = null;
        await fixture.open(tester, target);
        fixture.expectWaiting(tester);
        read.complete(Result.success(fixture.detail(1, name: 'Obsolete 1')));
        await fixture.frames(tester);
        expect(fixture.reads, [1, target]);
        fixture.expectShown(target);
      }, disposeOwners: () => fixture.dispose());
    }
  }

  testOwnerUI('unsaved work keeps a first load closed to Back', (tester) async {
    await fixture.start(tester);
    final read = fixture.holdRead();
    await fixture.open(tester, 1);
    final owner = fixture.owner;
    expect(owner.canRequestExit, isTrue);
    owner.setName('Typed', activation: owner.activation);
    expect(owner.canRequestExit, isFalse);
    read.complete(Result.success(fixture.detail(1)));
    await fixture.frames(tester);
    fixture.harness.back(tester);
    await fixture.frames(tester);
    expect(owner.name, 'Typed');
    await tester.tap(find.text('Esci senza salvare'));
    await fixture.frames(tester);
    expect(fixture.editorOpen, isFalse);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('an open picker still refuses Back', (tester) async {
    // Add is refused while a Load is reserved, so the two cannot overlap.
    final native = Completer<XFile?>();
    await fixture.start(
      tester,
      imagePicker: FakeImagePicker(onPickImage: () => native.future),
    );
    await fixture.open(tester, 1);
    final owner = fixture.owner;
    expect(owner.requestAddAsset(activation: owner.activation), isTrue);
    await fixture.frames(tester);
    expect(owner.pickerWaiting, isTrue);
    expect(canPop(tester), isFalse);
    native.complete(null);
    await fixture.frames(tester);
    expect(canPop(tester), isTrue);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('a Save read-back is never a first read', (tester) async {
    await fixture.start(tester);
    await fixture.open(tester, 1);
    final owner = fixture.owner
      ..setCity('Campobasso', activation: fixture.owner.activation)
      ..setName('Saved', activation: fixture.owner.activation);
    fixture.harness.repository.updateResult = Result.error(
      TestException('connection lost'),
    );
    expect(owner.requestSave(activation: owner.activation), isTrue);
    await fixture.frames(tester);
    expect(owner.canRequestSaveReadBack, isTrue);
    fixture.harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Saved',
        description: null,
        startDate: DateTime.utc(2026, 9, 20, 10),
        modifiedAtToken: '2026-08-21T00:00:00.123456Z',
      ),
    );
    final cleanWhileReading = <bool>[];
    void observe() {
      if (owner.loading && !owner.hasDiscardableWork) {
        cleanWhileReading.add(owner.canRequestExit);
      }
    }

    owner.addListener(observe);
    expect(owner.requestSaveReadBack(activation: owner.activation), isTrue);
    await fixture.frames(tester);
    owner.removeListener(observe);
    expect(cleanWhileReading, isNotEmpty);
    expect(cleanWhileReading, everyElement(isFalse));
    expect(fixture.local.state!.hydrationPending, isFalse);
    expect(owner.canRequestExit, isTrue);
  }, disposeOwners: () => fixture.dispose());

  testOwnerUI('publication does not turn a first read into a reload', (
    tester,
  ) async {
    await fixture.start(tester);
    final first = fixture.holdRead();
    await fixture.open(tester, 1);
    final owner = fixture.owner;
    final whilePublished = <bool>[];
    final whileLoading = <bool>[];
    void observe() {
      if (!owner.loading) return;
      whileLoading.add(owner.canRequestExit);
      if (owner.hasLoadedDetail) whilePublished.add(owner.canRequestExit);
    }

    owner.addListener(observe);
    first.complete(Result.success(fixture.detail(1)));
    await tester.pump();
    // The detail is on screen while the runtime still holds the reservation.
    expect(owner.hasLoadedDetail, isTrue);
    expect(owner.loading, isTrue);
    expect(canPop(tester), isTrue);
    expect(whilePublished, isNotEmpty);
    expect(whileLoading, everyElement(isTrue));
    // The mark never overrides work that appears in the same interval.
    owner.setName('Typed', activation: owner.activation);
    expect(owner.canRequestExit, isFalse);
    owner.setName('Detail 1', activation: owner.activation);
    expect(owner.canRequestExit, isTrue);
    await fixture.frames(tester);
    expect(owner.loading, isFalse);

    // The next read is a reload from admission until its settlement.
    whileLoading.clear();
    whilePublished.clear();
    final reload = fixture.holdRead();
    expect(owner.requestLoad(activation: owner.activation), isTrue);
    await fixture.frames(tester);
    expect(canPop(tester), isFalse);
    reload.complete(Result.success(fixture.detail(1)));
    await tester.pump();
    expect(owner.loading, isTrue);
    expect(canPop(tester), isFalse);
    await fixture.frames(tester);
    owner.removeListener(observe);
    expect(whileLoading, isNotEmpty);
    expect(whileLoading, everyElement(isFalse));
    expect(canPop(tester), isTrue);
  }, disposeOwners: () => fixture.dispose());
}
