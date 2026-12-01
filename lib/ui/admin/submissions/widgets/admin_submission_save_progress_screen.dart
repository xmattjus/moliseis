import 'package:material_ui/material_ui.dart';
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
    this.originActive,
    super.key,
  });

  final AdminSubmissionEditorViewModel viewModel;
  final String? sessionId;
  final int? attemptId;

  /// Qualifies the covered Editor and its enclosing Workspace.
  final bool Function()? originActive;

  @override
  State<AdminSubmissionSaveProgressScreen> createState() =>
      _AdminSubmissionSaveProgressScreenState();
}

class _AdminSubmissionSaveProgressScreenState
    extends State<AdminSubmissionSaveProgressScreen> {
  late int? _attemptId = widget.attemptId;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.viewModel,
    builder: (context, _) {
      if (widget.originActive?.call() == false) {
        return const SizedBox.shrink();
      }
      final viewModel = widget.viewModel;
      final sessionId = widget.sessionId;
      final attemptId = _attemptId;
      final matches =
          sessionId != null &&
          sessionId == viewModel.sessionId &&
          attemptId != null &&
          attemptId == viewModel.saveExecutionId;
      final running = matches && viewModel.isSaveRunning;
      final phase = matches ? viewModel.savePhase : AdminSavePhase.idle;
      final activation = viewModel.activation;
      final terminal = !running;
      bool ownsPresentation() =>
          mounted &&
          widget.originActive?.call() != false &&
          ModalRoute.of(context)?.isCurrent == true &&
          sessionId != null &&
          sessionId == viewModel.sessionId &&
          _attemptId != null &&
          _attemptId == viewModel.saveExecutionId &&
          viewModel.isActivationCurrent(activation);
      void returnToEditor() {
        if (!mounted ||
            widget.originActive?.call() == false ||
            viewModel.isSaveRunning) {
          return;
        }
        if (ModalRoute.of(context)?.isCurrent != true) return;
        Navigator.of(context).pop();
      }

      void rebind() {
        if (mounted && viewModel.isActivationCurrent(activation)) {
          setState(() => _attemptId = viewModel.saveExecutionId);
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
                      viewModel.saveSnapshot.unexpectedError != null
                  ? 'Errore imprevisto. La bozza locale è conservata.'
                  : switch (phase) {
                      AdminSavePhase.checkpoint =>
                        'Salvataggio della bozza locale...',
                      AdminSavePhase.fields => 'Salvataggio del contributo...',
                      AdminSavePhase.adoption =>
                        'Conferma dell’identità del contributo...',
                      AdminSavePhase.upload => 'Caricamento delle foto...',
                      AdminSavePhase.association =>
                        'Associazione delle foto...',
                      AdminSavePhase.completed =>
                        'Contributo salvato. '
                            'Puoi continuare a modificarlo.',
                      AdminSavePhase.partialFailure =>
                        'Salvataggio parziale. '
                            'Il lavoro incompleto è conservato.',
                      AdminSavePhase.unknownOutcome =>
                        'Esito remoto da verificare. '
                            'La bozza locale è conservata.',
                      AdminSavePhase.conflict =>
                        'Il contributo remoto è cambiato. '
                            'Le modifiche locali sono conservate.',
                      AdminSavePhase.failed =>
                        'Salvataggio non completato. '
                            'La bozza locale è conservata.',
                      AdminSavePhase.idle =>
                        'Nessun salvataggio in corso. '
                            'Torna all’editor per continuare.',
                    },
            ),
            action: terminal
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (matches && viewModel.canRequestFieldSettlement)
                        TextButton(
                          onPressed: () {
                            if (!ownsPresentation() ||
                                !viewModel.requestFieldSettlement(
                                  activation: activation,
                                )) {
                              return;
                            }
                            rebind();
                          },
                          child: const Text('Ripristina salvataggio locale'),
                        ),
                      if (matches && viewModel.canRequestSaveReadBack)
                        TextButton(
                          onPressed: () {
                            if (ownsPresentation()) {
                              viewModel.requestSaveReadBack(
                                activation: activation,
                              );
                            }
                          },
                          child: const Text('Verifica esito remoto'),
                        ),
                      // Only an explicit VM admission starts retry.
                      // A new operation gets a new presentation identity.
                      if (matches &&
                          phase != AdminSavePhase.completed &&
                          (viewModel.canRequestSave ||
                              viewModel.canResumeCapturedSave))
                        TextButton(
                          onPressed: () {
                            if (!ownsPresentation() ||
                                !viewModel.requestSave(
                                  activation: activation,
                                  resumeCaptured:
                                      viewModel.canResumeCapturedSave,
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
