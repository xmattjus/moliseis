import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'admin_editor_session_harness.dart';
import 'command_test_support.dart';
import 'fake_repositories.dart';
import 'mock_gotrue_client.dart';

/// Real Admin Auth on a stable account, disposed when the test ends.
///
/// Its interval is authorized once [ControllableAdminAuth.settle] completes.
ControllableAdminAuth startAdminEditorAuth() => startControllableAdminAuth(
  initialUser: makeAuthUser(
    id: AdminEditorSessionHarness.accountA,
    isAdmin: true,
  ),
);

/// Opens an Editor as production does: real Auth, session and activation.
///
/// The caller disposes the returned owner. [load] also reads the detail of
/// [submissionId]; a widget test passes its [tester] to drive that read.
Future<AdminSubmissionEditorViewModel> openAdminEditor({
  FakeAdminContentSubmissionRepository? repository,
  FakeContentSubmissionRepository? contentSubmissionRepository,
  ImagePicker? imagePicker,
  AdminEditorSession? editorSession,
  int? submissionId,
  bool load = false,
  WidgetTester? tester,
}) async {
  final auth = startAdminEditorAuth();
  final editor = AdminSubmissionEditorViewModel(
    repository: repository ?? FakeAdminContentSubmissionRepository(),
    contentSubmissionRepository:
        contentSubmissionRepository ?? FakeContentSubmissionRepository(),
    imagePicker: imagePicker,
    editorSession: editorSession ?? AdminEditorSession(),
    auth: auth.viewModel,
  );
  await auth.settle();
  expect(
    editor.activate(
      accountId: AdminEditorSessionHarness.accountA,
      submissionId: submissionId,
    ),
    isA<Success<void>>(),
  );
  if (load) {
    expect(editor.requestLoad(activation: editor.activation), isTrue);
    await (tester == null
        ? settleEditorRequest(admitted: true)
        : pumpCommandTurns(tester));
  }
  return editor;
}
