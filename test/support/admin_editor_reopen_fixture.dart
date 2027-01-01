import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart' show ImagePicker;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/utils/result.dart';

import 'admin_save_route_harness.dart';
import 'command_test_support.dart';
import 'fake_repositories.dart';
import 'mock_logger.dart';

/// Work an Editor can leave physically pending when it is retired.
enum EarlierWork { deletePhoto, reject, publish, load }

/// How controlled repository work ends.
enum WorkOutcome { success, expected, raw }

/// Opens submissions 1, 2 and 3 from the real Dashboard with held requests.
///
/// List rows are named `Target N` and remote details `Detail N`, so a list
/// name can never be mistaken for a loaded detail.
final class AdminEditorReopenFixture {
  late AdminSaveRouteHarness harness;
  late MockLogger logger;

  // Lazy: a test must create its requests inside its own fake-async zone.
  late final deletePhoto = Completer<Result<void>>();
  late final reject = Completer<Result<void>>();
  late final publish = Completer<Result<AdminSubmissionPromotion>>();
  late final load = Completer<Result<AdminSubmission>>();

  static final rawError = StateError('original raw failure');
  static final rawStack = StackTrace.fromString('originalRepository:7:3');

  static final Finder waitingText = find.textContaining(
    'Un’operazione precedente è ancora in corso.',
  );
  static final Finder stoppedText = find.text(
    'L’editor si è interrotto. Chiudi e riavvia l’app.',
  );

  AdminSubmissionEditorViewModel get owner => harness.owner;
  AdminEditorSession get local => harness.local.session;
  List<int> get reads => harness.repository.getByIdIds;
  bool get editorOpen =>
      find.byType(AdminSubmissionEditorRoute).evaluate().isNotEmpty;

  AdminSubmission detail(int id, {String? name}) => sampleAdminSubmission(
    id: id,
    name: name ?? 'Detail $id',
    description: null,
    startDate: DateTime.utc(2026, 9, 20, 10),
    assets: [
      const AdminSubmissionAsset(
        id: 7,
        url: 'https://example.com/asset.jpg',
        width: 1,
        height: 1,
      ),
    ],
    modifiedAtToken: '2026-08-20T00:00:00.123456Z',
  );

  /// Mounts the authorized Dashboard. A [zone] owns commands whose assertions
  /// must surface uncaught without failing the test zone.
  Future<void> start(
    WidgetTester tester, {
    ImagePicker? imagePicker,
    Zone? zone,
    ThemeData? theme,
  }) async {
    logger = MockLogger();
    addTearDown(installCommandTestReporting(logger));
    harness = (zone ?? Zone.current).run(
      () => AdminSaveRouteHarness(imagePicker: imagePicker),
    );
    for (final id in [1, 2, 3]) {
      harness.repository.getByIdResults[id] = Result.success(detail(id));
    }
    harness.repository.listResult = Result.success([
      for (final id in [1, 2, 3])
        sampleAdminSubmission(id: id, name: 'Target $id'),
    ]);
    harness.router.go('/admin');
    await tester.pumpWidget(harness.app(theme: theme));
    await tester.pumpAndSettle();
  }

  /// The installed page route of the open Editor.
  ModalRoute<dynamic> route(WidgetTester tester) =>
      ModalRoute.of(tester.element(find.byType(AdminSubmissionEditorRoute)))!;

  /// Holds every detail read until the returned request is completed.
  Completer<Result<AdminSubmission>> holdRead() {
    final read = Completer<Result<AdminSubmission>>();
    harness.repository.onGetById = (_) => read.future;
    return read;
  }

  /// Advances transitions and command turns without waiting for a spinner.
  Future<void> frames(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester tester, int id) async {
    await tester.tap(find.text('Target $id'));
    await frames(tester);
    expect(editorOpen, isTrue);
  }

  /// Leaves through ordinary Back and proves that it was accepted.
  Future<void> leave(WidgetTester tester) async {
    harness.back(tester);
    await frames(tester);
    expect(editorOpen, isFalse);
  }

  /// Same account, new authentication interval.
  void replaceAuthority() => harness.auth
    ..setUser(harness.auth.client.currentUser)
    ..viewModel.reconcileLiveAuthority();

  /// Admits [work] in the open Editor and proves its repository entry.
  /// [EarlierWork.load] must be held through `onGetById` by the caller.
  Future<void> enter(WidgetTester tester, EarlierWork work) async {
    final activation = owner.activation;
    final repository = harness.repository;
    switch (work) {
      case EarlierWork.deletePhoto:
        repository.pendingDeleteAsset = deletePhoto;
        expect(owner.photos.requestDelete(7, activation: activation), isTrue);
      case EarlierWork.reject:
        repository.pendingReject = reject;
        expect(owner.moderation.requestReject(activation: activation), isTrue);
      case EarlierWork.publish:
        repository.pendingPromote = publish;
        expect(
          owner.moderation.requestPromote(
            AdminPromotionTarget.event,
            activation: activation,
          ),
          isTrue,
        );
      case EarlierWork.load:
        break;
    }
    await frames(tester);
    expectEnteredOnce(work);
  }

  /// The repository received [work] exactly once.
  void expectEnteredOnce(EarlierWork work) => expect(switch (work) {
    EarlierWork.deletePhoto => harness.repository.deleteAssetCalls,
    EarlierWork.reject => harness.repository.rejectIds,
    EarlierWork.publish => harness.repository.promoteCalls,
    EarlierWork.load => reads.where((id) => id == 1),
  }, hasLength(1));

  /// Ends the physical request of [work] with [outcome].
  void settle(EarlierWork work, [WorkOutcome outcome = WorkOutcome.success]) {
    void end<T>(Completer<Result<T>> request, T value) =>
        complete(request, outcome, value);
    switch (work) {
      case EarlierWork.deletePhoto:
        end<void>(deletePhoto, null);
      case EarlierWork.reject:
        end<void>(reject, null);
      case EarlierWork.publish:
        end(
          publish,
          const AdminSubmissionPromotion(
            target: AdminPromotionTarget.event,
            entityId: 99,
          ),
        );
      case EarlierWork.load:
        end(load, detail(1, name: 'Obsolete 1'));
    }
  }

  static void complete<T>(
    Completer<Result<T>> request,
    WorkOutcome outcome,
    T value,
  ) {
    switch (outcome) {
      case WorkOutcome.success:
        request.complete(Result.success(value));
      case WorkOutcome.expected:
        request.complete(Result.error(TestException('late expected')));
      case WorkOutcome.raw:
        request.completeError(rawError, rawStack);
    }
  }

  /// The one original report owed to a raw failure, and none otherwise.
  void expectReported(WorkOutcome outcome) {
    if (outcome != WorkOutcome.raw) {
      expect(logger.calls, isEmpty);
      return;
    }
    expect(logger.calls.single.error, same(rawError));
    expect(
      logger.calls.single.stackTrace.toString(),
      contains('originalRepository'),
    );
  }

  /// A page that owns no detail request yet: Back only, nothing editable.
  void expectWaiting(WidgetTester tester) {
    expect(waitingText, findsOneWidget);
    expect(find.byType(AdminSubmissionEditorScreen), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AdminSubmissionEditorRoute),
        matching: find.byWidgetPredicate(
          (widget) => widget is EditableText || widget is FilledButton,
        ),
      ),
      findsNothing,
    );
    expect(find.byType(BackButton).hitTestable(), findsOneWidget);
    expect(owner.operations.canAdmit, isFalse);
    expect(owner.canRequestExit, isTrue);
  }

  /// The open Editor publishes exactly the remote detail named [name].
  void expectShown(int id, {String? name}) {
    expect(waitingText, findsNothing);
    expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
    expect(owner.submissionId, id);
    expect(owner.hasLoadedDetail, isTrue);
    expect(owner.fields.name, name ?? 'Detail $id');
    expect(owner.hasDiscardableWork, isFalse);
  }

  void dispose() => harness.dispose();
}
