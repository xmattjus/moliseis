import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/utils/result.dart';

import '../support/admin_editor_interactions.dart';
import '../support/admin_save_route_harness.dart';
import '../support/command_test_support.dart';
import '../support/fake_repositories.dart';
import '../support/test_image_files.dart';

void main() {
  const version = '2026-08-20T00:00:00.123456Z';
  const nextVersion = '2026-08-21T00:00:00.654321Z';
  late AdminSaveRouteHarness harness;

  Future<void> startComparison(
    WidgetTester tester, {
    String local = 'Local fields',
    String remote = 'Remote fields',
  }) async {
    await harness.openEditor(tester, target: 1);
    harness.owner.fields.setName(local, activation: harness.owner.activation);
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: remote,
        description: null,
        modifiedAtToken: nextVersion,
      ),
    );
    expect(
      harness.owner.requestLoad(activation: harness.owner.activation),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('admin_recovery_comparison')),
      findsOneWidget,
    );
  }

  final accept = find.byKey(const ValueKey('admin_accept_remote'));
  final keep = find.byKey(const ValueKey('admin_keep_local'));

  testOwnerUI('Accept uses the observed fields and reopen gets a new owner', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
    await startComparison(tester);
    expect(find.text('Local fields'), findsWidgets);
    expect(find.text('Remote fields'), findsOneWidget);
    final first = harness.owner.sessionId;
    await revealAdminEditorWidget(tester, accept);
    await tester.tap(accept);
    await tester.pumpAndSettle();
    expect(harness.owner.fields.name, 'Remote fields');
    expect(harness.owner.hasDiscardableWork, isFalse);
    expect(harness.repository.rejectIds, isEmpty);
    await harness.reopen(tester, target: 1);
    expect(harness.owner.sessionId, isNot(first));
    expect(harness.owner.fields.name, 'Remote fields');
    await harness.reopen(tester, target: 2);
    expect(harness.owner.submissionId, 2);
    await harness.reopen(tester, target: 1);
    expect(harness.owner.fields.name, 'Remote fields');
    expect(harness.repository.updateIds, isEmpty);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('Retired Editor receives no late Accept feedback', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    await startComparison(tester);
    final old = tester.widget<FilledButton>(accept).onPressed!;
    expect(harness.auth.viewModel.requestLogout(), isTrue);
    await tester.pumpAndSettle();
    old();
    await tester.pumpAndSettle();
    expect(harness.owner.activation, isNull);
    expect(harness.owner.operations.reconcile.executionId, isNull);
    expect(harness.owner.operations.reconcile.snapshot.data, isNull);
    expect(find.byType(AdminSubmissionEditorScreen), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('Keep sends nothing and only a separate Save uses reviewed V', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1, 2]);
    await startComparison(tester, local: 'Retained local', remote: 'Remote W');
    final obsoleteAccept = tester.widget<FilledButton>(accept).onPressed!;
    await revealAdminEditorWidget(tester, keep);
    expect(find.text('Mantieni i miei campi'), findsOneWidget);
    await tester.tap(keep);
    await tester.pumpAndSettle();
    expect(harness.owner.fields.name, 'Retained local');
    expect(
      harness.local.session.state!.remoteBaseline!.modifiedAtToken,
      nextVersion,
    );
    expect(harness.repository.updateIds, isEmpty);
    obsoleteAccept();
    await tester.pumpAndSettle();
    expect(harness.owner.fields.name, 'Retained local');

    final saved = sampleAdminSubmission(
      name: 'Retained local',
      description: null,
      modifiedAtToken: '2026-08-22T00:00:00.654321Z',
    );
    harness.repository
      ..updateResult = Result.success(saved)
      ..getByIdResults[1] = Result.success(saved);
    final save = find.text('Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
    expect(harness.repository.updateExpectedModifiedAt, [nextVersion]);
    expect(harness.repository.updateInputs.single.name, 'Retained local');
    await tester.tap(find.text('Torna all’editor'));
    await tester.pumpAndSettle();
    await harness.reopen(tester, target: 2);
    await harness.reopen(tester, target: 1);
    obsoleteAccept();
    await tester.pumpAndSettle();
    expect(harness.owner.fields.name, 'Retained local');
    expect(harness.repository.updateIds, [1]);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('Unmounted recovery button cannot change a closed editor', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    await startComparison(tester, local: 'Local to preserve');
    final old = tester.widget<FilledButton>(accept).onPressed!;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    old();
    await tester.pumpAndSettle();
    expect(harness.owner.activation, isNull);
    expect(harness.repository.updateIds, isEmpty);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  for (final failure in [
    const AdminContentSubmissionApiException(
      statusCode: 404,
      code: 'NOT_FOUND',
      message: 'missing',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 401,
      code: 'UNAUTHORIZED',
      message: 'unauthorized',
    ),
    const AdminContentSubmissionApiException(
      statusCode: 403,
      code: 'FORBIDDEN',
      message: 'forbidden',
    ),
    TestException('network unavailable'),
  ]) {
    testOwnerUI('initial $failure settles with return and explicit retry', (
      tester,
    ) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      harness.repository.getByIdResults[1] = Result.error(failure);
      harness.pushEditor(tester, target: 1);
      await tester.pumpWidget(harness.app());
      await tester.pumpAndSettle();
      expect(find.text('Revisiona contributo'), findsOneWidget);
      expect(find.text('Salva bozza locale'), findsNothing);
      await showAdminEditorActions(tester);
      final reload = find.byKey(const ValueKey('admin_recovery_reload'));
      await revealAdminEditorWidget(tester, reload);
      expect(
        find.byKey(const ValueKey('admin_recovery_return')),
        findsOneWidget,
      );
      expect(reload, findsOneWidget);
      expect(harness.owner.save.canRequest, isFalse);
      final reads = harness.repository.getByIdIds.length;
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Target 1',
          description: null,
          modifiedAtToken: nextVersion,
        ),
      );
      await revealAdminEditorWidget(
        tester,
        find.byKey(const ValueKey('admin_recovery_reload')),
      );
      await tester.tap(find.byKey(const ValueKey('admin_recovery_reload')));
      await tester.pumpAndSettle();
      expect(harness.repository.getByIdIds.length, reads + 1);
      expect(harness.owner.block, isNull);
      expect(harness.repository.updateIds, isEmpty);
      expect(tester.takeException(), isNull);
    }, disposeOwners: () => harness.dispose());
  }

  for (final status in [
    AdminSubmissionStatus.accepted,
    AdminSubmissionStatus.rejected,
  ]) {
    testOwnerUI(
      'final ${status.name} retains local fields and local photo removal',
      (tester) async {
        harness = AdminSaveRouteHarness(persistedTargets: [1]);
        await harness.openEditor(tester, target: 1);
        final activation = harness.owner.activation!;
        harness.owner.fields.setName(
          'Local unfinished',
          activation: activation,
        );
        final files = TestImageFiles.create();
        addTearDown(files.dispose);
        final session = harness.local.session;
        final localFile = File(files.createPng().path);
        final asset = session
            .acquire(
              localFile,
              digest: 'a' * 40,
              capacity: session.capacityContext,
              activation: activation,
            )
            .getOrNull()!;
        harness.repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            status: status,
            name: 'Final remote',
            description: null,
            modifiedAtToken: nextVersion,
          ),
        );
        expect(harness.owner.requestLoad(activation: activation), isTrue);
        await tester.pumpAndSettle();
        expect(find.text('Stato remoto: ${status.label}'), findsOneWidget);
        expect(harness.owner.fields.name, 'Local unfinished');
        expect(harness.owner.save.canRequest, isFalse);
        expect(
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey('admin_keep_local')),
              )
              .onPressed,
          isNull,
        );
        final item = find.byKey(ValueKey('admin_selected_${asset.digest}'));
        await revealAdminEditorWidget(tester, item);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(
            of: item,
            matching: find.byWidgetPredicate(
              (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(harness.owner.photos.selected, isEmpty);
        expect(harness.repository.deleteAssetCalls, isEmpty);
        expect(harness.owner.fields.name, 'Local unfinished');
        expect(tester.takeException(), isNull);
      },
      disposeOwners: () => harness.dispose(),
    );
  }

  testOwnerUI('recovery invalidates an already-open moderation confirmation', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1])
      ..pushEditor(tester, target: 1);
    await tester.pumpWidget(harness.app());
    await tester.pumpAndSettle();
    await revealAdminEditorWidget(
      tester,
      find.widgetWithText(FilledButton, 'Rifiuta'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Rifiuta'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    harness.owner.fields.setName(
      'Later local',
      activation: harness.owner.activation,
    );
    harness.repository.getByIdResults[1] = Result.success(
      sampleAdminSubmission(
        name: 'Remote changed',
        description: null,
        modifiedAtToken: nextVersion,
      ),
    );
    harness.owner.requestLoad(activation: harness.owner.activation);
    await tester.pumpAndSettle();
    final observation = harness.owner.block!.comparison!;
    harness.owner.requestReconcile(
      observation,
      acceptRemote: true,
      activation: harness.owner.activation,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
    await tester.pumpAndSettle();
    expect(harness.repository.rejectIds, isEmpty);
    expect(harness.owner.fields.name, 'Remote changed');
    expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI('live unchanged V offers captured A retry despite incomplete B', (
    tester,
  ) async {
    harness = AdminSaveRouteHarness(persistedTargets: [1]);
    await harness.openEditor(tester, target: 1);
    final activation = harness.owner.activation;
    final session = harness.owner.sessionId;
    harness.owner.fields.setName('Captured A', activation: activation);
    harness.repository.updateResult = Result.error(
      TimeoutException('response lost'),
    );
    final save = find.text('Salva modifiche');
    await revealAdminEditorWidget(tester, save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
    await tester.tap(find.text('Torna all’editor'));
    await tester.pumpAndSettle();
    harness.owner
      ..fields.setName('Newer B', activation: activation)
      ..fields.setLatitudeText('-', activation: activation);
    await tester.pumpAndSettle();
    expect(harness.repository.updateIds, [1]);
    expect(harness.owner.save.canRequest, isFalse);
    final readBack = find.text('Verifica esito remoto');
    await revealAdminEditorWidget(tester, readBack);
    await tester.tap(readBack);
    await tester.pumpAndSettle();
    expect(harness.repository.updateIds, [1]);
    expect(harness.owner.save.canRequest, isFalse);
    final retry = find.text('Riprendi salvataggio');
    expect(retry, findsOneWidget);
    final pending = Completer<Result<AdminSubmission>>();
    harness.repository.pendingUpdate = pending;
    await revealAdminEditorWidget(tester, retry);
    await tester.tap(retry);
    await pumpCommandTurns(tester);
    await tester.pump(const Duration(milliseconds: 400));
    final progress = tester.widget<AdminSubmissionSaveProgressScreen>(
      find.byType(AdminSubmissionSaveProgressScreen),
    );
    expect(progress.sessionId, session);
    expect(progress.attemptId, harness.owner.operations.save.executionId);
    expect(harness.repository.updateIds, [1, 1]);
    expect(harness.repository.updateInputs.map((input) => input.name), [
      'Captured A',
      'Captured A',
    ]);
    expect(harness.repository.updateExpectedModifiedAt, [version, version]);
    final confirmed = sampleAdminSubmission(
      name: 'Captured A',
      description: null,
      modifiedAtToken: nextVersion,
    );
    harness.repository.getByIdResults[1] = Result.success(confirmed);
    pending.complete(Result.success(confirmed));
    await tester.pumpAndSettle();
    expect(harness.repository.updateIds, [1, 1]);
    expect(harness.local.session.state!.current.name, 'Newer B');
    expect(harness.local.session.state!.current.latitudeText, '-');
    expect(harness.local.session.state!.fieldWriteIntent, isNull);
    expect(tester.takeException(), isNull);
  }, disposeOwners: () => harness.dispose());

  testOwnerUI(
    'Conditional rejection requires a fresh read before another Save',
    (tester) async {
      harness = AdminSaveRouteHarness(persistedTargets: [1]);
      await harness.openEditor(tester, target: 1);
      harness.owner.fields.setName(
        'Changed A',
        activation: harness.owner.activation,
      );
      harness.repository.updateResult = const Result.error(
        AdminContentSubmissionApiException(
          statusCode: 409,
          code: 'SUBMISSION_CHANGED',
          message: 'Conditional write rejected.',
        ),
      );
      await tester.pump();
      final save = find.text('Salva modifiche');
      await revealAdminEditorWidget(tester, save);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.byType(AdminSubmissionSaveProgressScreen), findsOneWidget);
      expect(find.text('Ripristina salvataggio locale'), findsNothing);
      expect(find.text('Verifica esito remoto'), findsNothing);
      expect(harness.repository.updateIds, [1]);
      expect(harness.local.session.state!.fieldWriteIntent, isNull);
      expect(harness.owner.save.canRequest, isFalse);
      await tester.tap(find.text('Torna all’editor'));
      await tester.pumpAndSettle();
      final reload = find.text('Ricarica stato remoto');
      await revealAdminEditorWidget(tester, reload);
      harness.repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          name: 'Target 1',
          description: null,
          modifiedAtToken: nextVersion,
        ),
      );
      await tester.tap(reload);
      await tester.pumpAndSettle();
      expect(harness.owner.save.canRequest, isTrue);
      expect(
        harness.local.session.state!.remoteBaseline!.modifiedAtToken,
        nextVersion,
      );
      expect(harness.owner.fields.name, 'Changed A');
      expect(harness.repository.updateIds, [1]);
      expect(tester.takeException(), isNull);
    },
    disposeOwners: () => harness.dispose(),
  );
}
