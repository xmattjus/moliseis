import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_save.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/core/ui/empty_box.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/utils/result_command.dart';

/// Ordinary local Progress page observing one admitted Admin Save.
///
/// Construction never starts remote work. Explicit Retry or repair rebinds
/// this page to the execution it admitted; dismissal reveals the same Editor.
class AdminSubmissionSaveProgressScreen extends StatefulWidget {
  const AdminSubmissionSaveProgressScreen({
    required this.viewModel,
    required this.sessionId,
    required this.attemptId,
    required this.originActive,
    super.key,
  });

  final AdminSubmissionEditorViewModel viewModel;
  final String? sessionId;
  final int? attemptId;

  /// Qualifies the covered Editor and its enclosing Workspace.
  final bool Function() originActive;

  @override
  State<AdminSubmissionSaveProgressScreen> createState() =>
      _AdminSubmissionSaveProgressScreenState();
}

class _AdminSubmissionSaveProgressScreenState
    extends State<AdminSubmissionSaveProgressScreen> {
  late int? _attemptId = widget.attemptId;

  static String _message(
    AdminSaveProgress progress,
    AdminSubmissionEditorViewModel viewModel,
  ) => switch ((progress, viewModel.block)) {
    (AdminSaveProgress.notStarted, _) =>
      'Nessun salvataggio in corso. Torna all’editor per continuare.',
    (AdminSaveProgress.fields, _) => 'Salvataggio del contributo...',
    (AdminSaveProgress.adoption, _) =>
      'Conferma dell’identità del contributo...',
    (AdminSaveProgress.upload, _) => 'Caricamento delle foto...',
    (AdminSaveProgress.association, _) => 'Associazione delle foto...',
    (AdminSaveProgress.completed, _) when viewModel.isDirty =>
      'Contributo salvato. Restano modifiche da salvare.',
    (AdminSaveProgress.completed, _) =>
      'Contributo salvato. Puoi continuare a modificarlo.',
    (
      _,
      AdminEditorRemoteChanged() ||
          AdminEditorRemoteFinal() ||
          AdminEditorRemoteMissing(),
    ) =>
      'Il contributo remoto è cambiato. Le modifiche restano nell’editor.',
    _ when viewModel.hasPendingWrite =>
      'Esito remoto da verificare. Le modifiche restano nell’editor.',
    (_, AdminEditorDetailUnusable()) =>
      'Il contributo remoto è cambiato. Le modifiche restano nell’editor.',
    (AdminSaveProgress.partial, _) =>
      'Salvataggio parziale. Il lavoro incompleto resta nell’editor.',
    (AdminSaveProgress.failed, _) =>
      'Salvataggio non completato. Le modifiche restano nell’editor.',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.viewModel,
    builder: (context, _) {
      if (!widget.originActive()) {
        return const SizedBox.shrink();
      }
      final viewModel = widget.viewModel;
      final sessionId = widget.sessionId;
      final attemptId = _attemptId;
      final matches =
          sessionId != null &&
          sessionId == viewModel.sessionId &&
          attemptId != null &&
          attemptId == viewModel.operations.save.executionId;
      final running = matches && viewModel.operations.save.isRunning;
      final AdminEditorOperations(:save, :load) = viewModel.operations;
      // A later read, which settled, describes the outcome better than the
      // error that ended the Save.
      final readLater =
          matches &&
          (load.executionId ?? 0) > attemptId &&
          !load.snapshot.isRunning &&
          load.snapshot.unexpectedError == null;
      final progress = matches
          ? viewModel.save.progress
          : AdminSaveProgress.notStarted;
      final activation = viewModel.activation;
      final terminal = !running;
      bool ownsPresentation() =>
          mounted &&
          widget.originActive() &&
          ModalRoute.of(context)?.isCurrent == true &&
          sessionId != null &&
          sessionId == viewModel.sessionId &&
          _attemptId != null &&
          _attemptId == viewModel.operations.save.executionId &&
          viewModel.isActivationCurrent(activation);
      void returnToEditor() {
        if (!mounted ||
            !widget.originActive() ||
            viewModel.operations.save.isRunning) {
          return;
        }
        if (ModalRoute.of(context)?.isCurrent != true) return;
        Navigator.of(context).pop();
      }

      void rebind() {
        if (mounted && viewModel.isActivationCurrent(activation)) {
          setState(() => _attemptId = viewModel.operations.save.executionId);
        }
      }

      return PopScope(
        // Running Progress owns Back and refuses ordinary dismissal.
        canPop: terminal,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Salvataggio contributo'),
            leading: terminal
                ? BackButton(onPressed: returnToEditor)
                : const EmptyBox(),
          ),
          body: EmptyView(
            icon: running ? const CircularProgressIndicator() : null,
            text: Text(
              matches &&
                      !running &&
                      !readLater &&
                      save.snapshot.unexpectedError != null
                  ? progress == AdminSaveProgress.partial
                        ? 'Errore imprevisto. Salvataggio parziale: '
                              'il lavoro incompleto resta nell’editor.'
                        : 'Errore imprevisto. Le modifiche restano nell’editor.'
                  : _message(progress, viewModel),
            ),
            action: terminal
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (matches && viewModel.save.canRequestReadBack)
                        TextButton(
                          onPressed: () {
                            if (ownsPresentation()) {
                              viewModel.save.requestReadBack(
                                activation: activation,
                              );
                            }
                          },
                          child: const Text('Verifica esito remoto'),
                        ),
                      // Only an explicit VM admission starts retry.
                      // A new operation gets a new presentation identity.
                      if (matches &&
                          progress != AdminSaveProgress.completed &&
                          (viewModel.save.canRequest ||
                              viewModel.save.canResume))
                        TextButton(
                          onPressed: () {
                            if (!ownsPresentation() ||
                                !viewModel.save.request(
                                  activation: activation,
                                  resumeCaptured: viewModel.save.canResume,
                                )) {
                              return;
                            }
                            rebind();
                          },
                          child: const Text('Riprova'),
                        ),
                      TextButton(
                        onPressed: returnToEditor,
                        child: const Text('Torna all’editor'),
                      ),
                    ],
                  )
                : null,
          ),
        ),
      );
    },
  );
}
