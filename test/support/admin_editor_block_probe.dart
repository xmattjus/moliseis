import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_selected_asset.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/utils/result.dart';

import 'admin_save_route_harness.dart';
import 'command_test_support.dart';
import 'fake_image_picker.dart';
import 'fake_repositories.dart';
import 'mock_logger.dart';
import 'submission_image_fixtures.dart';
import 'test_image_files.dart';

/// A request that the Admin endpoint refused.
Result<T> refusedRequest<T>(int statusCode, [String code = 'ERROR']) =>
    Result.error(adminRefusal(statusCode, code));

/// Brings the real editor into one state and reads what the operator sees.
///
/// It looks at texts and buttons only, so a row of the block table does not
/// depend on how the editor stores the state.
final class AdminEditorBlockProbe {
  AdminEditorBlockProbe(this.tester) {
    tester.view
      ..physicalSize = const Size(1400, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(files.dispose);
    addTearDown(installCommandTestReporting(logger));
  }

  static const saved = 'Nome salvato';
  static const typed = 'Nome scritto';
  static const _token = '2026-08-21T00:00:00.000000Z';
  static const _digest = 'dddddddddddddddddddddddddddddddddddddddd';

  static const updateLabel = 'Salva modifiche';
  static const createLabel = 'Crea contributo';
  static const readBackLabel = 'Verifica esito remoto';

  final WidgetTester tester;
  final logger = MockLogger();
  final files = TestImageFiles.create();
  late final _picker = FakeImagePicker(onPickImage: () async => null);
  late final harness = AdminSaveRouteHarness(
    persistedTargets: const [1],
    imagePicker: _picker,
  );

  FakeAdminContentSubmissionRepository get remote => harness.repository;

  /// The remote submission as the next reads find it.
  AdminSubmission submission({
    String name = 'Target 1',
    String? token = _token,
    AdminSubmissionStatus status = AdminSubmissionStatus.pending,
    int photos = 0,
  }) => sampleAdminSubmission(
    name: name,
    description: null,
    modifiedAtToken: token,
    status: status,
    assets: [for (var id = 1; id <= photos; id++) submissionCopy(id)],
  );

  void answerRead(Result<AdminSubmission> answer) =>
      remote.getByIdResults[1] = answer;

  /// Opens the submission with unsaved fields, or a clean one.
  Future<void> openExisting({bool dirty = false}) async {
    await harness.openEditor(tester, target: 1);
    if (dirty) await type(typed);
  }

  Future<void> type(String name) async {
    harness.owner.fields.setName(name, activation: harness.owner.activation);
    await tester.pumpAndSettle();
  }

  Future<void> openNew({bool photo = false}) async {
    await harness.openEditor(tester);
    final activation = harness.owner.activation!;
    for (final (field, text) in [('city', 'Campobasso'), ('name', saved)]) {
      await tester.enterText(
        find.byKey(
          ValueKey<(int?, String)>((harness.owner.hydrationRevision, field)),
        ),
        text,
      );
    }
    harness.owner.fields.setCategory(
      ContentCategory.history,
      activation: activation,
    );
    remote.createResult = Result.success(submission(name: saved));
    answerRead(Result.success(submission(name: saved, photos: photo ? 1 : 0)));
    if (photo) {
      final session = harness.local.session;
      session.acquire(
        File(files.createPng().path),
        digest: _digest,
        capacity: session.capacityContext,
        activation: activation,
      );
      harness.content.uploadImageTaskResult = FakeImageUploadTask.completed(
        Result.success(submissionUpload(1)),
      );
      remote.addAssetResult = Result.success(submissionCopy(1));
    }
    await tester.pumpAndSettle();
  }

  /// Saves unsaved fields, whose Update ends with [reply].
  Future<void> saveUpdate(
    Result<AdminSubmission> reply, {
    Result<AdminSubmission>? read,
  }) async {
    await openExisting(dirty: true);
    remote.updateResult = reply;
    if (read != null) answerRead(read);
    await tap(updateLabel);
  }

  /// An Update that may have been applied, then what reading again finds.
  Future<void> saveUnknown({Result<AdminSubmission>? read}) async {
    await saveUpdate(Result.error(TimeoutException('lost')));
    if (read != null) await readBack(read);
  }

  /// Asks what became of the last Update.
  Future<void> readBack(Result<AdminSubmission> read) async {
    answerRead(read);
    await tap(readBackLabel);
  }

  /// Saves the unsaved fields, whose Update ends with an unexpected error.
  Future<void> crashUpdate() async {
    final reply = remote.pendingUpdate = Completer();
    await tester.tap(find.text(updateLabel));
    await pumpCommandTurns(tester);
    reply.completeError(StateError('controlled'));
    await settle();
  }

  /// A Create whose photo or final read does not end well.
  Future<void> createWithPhoto({
    Result<AdminSubmission>? read,
    void Function()? arrange,
  }) async {
    await openNew(photo: true);
    arrange?.call();
    if (read != null) answerRead(read);
    await tap(createLabel);
  }

  /// Saved fields, then other saved fields, with one photo still to send.
  Future<void> updateWithRefusedPhoto() async {
    await createWithPhoto(
      arrange: () => remote.addAssetResult = refusedAssociation(
        503,
        'ASSET_COPY_UNAVAILABLE',
      ),
    );
    await tap('Torna all’editor');
    await type(typed);
    remote.updateResult = Result.success(submission(name: typed));
    await tap(updateLabel);
  }

  /// Removes the only selected photo from the editor.
  Future<void> removeSelected() async {
    final photos = harness.owner.photos;
    photos.requestRemoveSelected(
      photos.selected.single,
      activation: harness.owner.activation,
    );
    await settle();
  }

  /// Deletes a photo of the submission.
  Future<void> deletePhoto(int id) async {
    harness.owner.photos.requestDelete(
      id,
      activation: harness.owner.activation,
    );
    await settle();
  }

  /// Keeps a confirmed photo that later reads do not contain.
  void associateSelected() => harness.local.session.saveAssetProgress(
    harness.owner.photos.selected.single,
    AdminSelectedAssetProgress(
      upload: submissionUpload(1),
      association: submissionCopy(1),
    ),
    activation: harness.owner.activation!,
  );

  Future<void> reload() async {
    expect(
      harness.owner.requestLoad(activation: harness.owner.activation),
      isTrue,
    );
    await settle();
  }

  /// Taps one visible button and lets the operation finish.
  Future<void> tap(String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await settle();
  }

  Future<void> settle() async {
    await pumpCommandTurns(tester);
    await tester.pumpAndSettle();
  }

  bool get onProgress =>
      find.byType(AdminSubmissionSaveProgressScreen).evaluate().isNotEmpty;

  /// The texts of [known] that the current page shows.
  Set<String> shown(Iterable<String> known) => {
    for (final text in known)
      if (find.text(text).evaluate().isNotEmpty) text,
  };

  /// The buttons of [known] that can be pressed.
  Set<String> enabled(Iterable<String> known) => {
    for (final label in known)
      if (find
          .ancestor(
            of: find.text(label),
            matching: find.byWidgetPredicate(
              (widget) => widget is ButtonStyleButton && widget.enabled,
            ),
          )
          .evaluate()
          .isNotEmpty)
        label,
  };

  bool get canAddPhoto => find
      .byKey(const ValueKey('admin_submission_add_asset'))
      .evaluate()
      .isNotEmpty;

  /// Whether a rejection asked now reaches the server.
  Future<bool> rejects() async {
    final before = remote.rejectIds.length;
    harness.owner.moderation.requestReject(
      activation: harness.owner.activation,
    );
    await pumpCommandTurns(tester);
    return remote.rejectIds.length > before;
  }

  /// Whether an addition asked now opens the picker.
  Future<bool> picks() async {
    int calls() =>
        _picker.pickImageSources.length + _picker.pickMultiImageLimits.length;
    final before = calls();
    harness.owner.photos.requestAdd(activation: harness.owner.activation);
    await pumpCommandTurns(tester);
    return calls() > before;
  }

  void dispose() => harness.dispose();
}
