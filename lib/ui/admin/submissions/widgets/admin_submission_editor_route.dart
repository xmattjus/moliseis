import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/use_cases/admin_draft_session.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_save_progress_screen.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_page_route.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

/// Result of a local Editor visit that asks Dashboard to reopen the active
/// checkpoint session under ordinary admission.
const adminEditorResumeActive = #adminEditorResumeActive;

/// One local Editor page of the private Workspace Navigator.
///
/// It binds the application-owned Editor to the Dashboard's [authority] and
/// owns the single voluntary departure decision. Rebuilding never admits a
/// Save or picker operation, and nothing here is restorable.
class AdminSubmissionEditorRoute extends StatefulWidget {
  /// Selects a target, or resumes its stable local [sessionId] after adoption.
  const AdminSubmissionEditorRoute({
    required this.viewModel,
    required this.auth,
    required this.authority,
    this.submissionId,
    this.sessionId,
    this.navigationNonce,
    this.onRecoveryAttempt,
    this.workspaceActive,
    super.key,
  });

  final AdminSubmissionEditorViewModel viewModel;
  final AdminAuthViewModel auth;

  /// The originating Dashboard's interval; never rebound.
  final AdminAuthority authority;
  final int? submissionId;
  final String? sessionId;

  /// Exact navigation request selected on the originating Dashboard.
  final String? navigationNonce;

  /// Reports the current authoritative activation outcome, including retry.
  final ValueChanged<bool>? onRecoveryAttempt;

  /// Qualifies the owning Workspace Page independently of local route coverage.
  final bool Function()? workspaceActive;

  @override
  State<AdminSubmissionEditorRoute> createState() =>
      _AdminSubmissionEditorRouteState();
}

class _AdminSubmissionEditorRouteState
    extends State<AdminSubmissionEditorRoute> {
  var _binding = 0;
  var _ready = false;
  Exception? _error;
  AdminDraftActivation? _activation;
  AdminDraftExitReview? _decision;
  var _closed = false;
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_authChanged);
    widget.viewModel.addListener(_ownerChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_route != null) return;
    _route = ModalRoute.of(context);
    unawaited(_activate());
  }

  @override
  void dispose() {
    _binding++;
    // Mandatory retirement bypasses the voluntary decision without waiting.
    final decision = _decision;
    if (decision != null) {
      widget.viewModel.endExitDecision(decision, notify: false);
    }
    widget.auth.removeListener(_authChanged);
    widget.viewModel.removeListener(_ownerChanged);
    super.dispose();
  }

  bool _authorityCurrent() => widget.auth.ownsLiveAuthority(
    widget.authority,
    deferNotification:
        SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks,
  );

  bool _sourceActive() =>
      mounted &&
      _route?.isActive == true &&
      widget.workspaceActive?.call() != false &&
      _authorityCurrent();

  void _authChanged() {
    if (!mounted || _authorityCurrent()) return;
    // The Workspace retires this subtree; publish nothing in the meantime.
    setState(() => _ready = false);
  }

  void _ownerChanged() {
    if (!mounted || !_ready || !_sourceActive()) return;
    final owner = widget.viewModel;
    if (owner.isActivationCurrent(_activation)) return;
    final next = owner.activation;
    final old = _activation;
    // Create adoption keeps the same durable session.
    if (old != null &&
        next != null &&
        old.owner.submissionId == null &&
        next.owner.submissionId != null &&
        old.owner.accountId == next.owner.accountId &&
        old.owner.sessionId == next.owner.sessionId) {
      _activation = next;
      return;
    }
    setState(() {
      _ready = false;
      _error = Exception('La bozza locale non è disponibile.');
      if (!owner.needsDraftReadinessRecovery(old)) _activation = null;
    });
  }

  Future<void> _recoverReadiness(AdminDraftActivation activation) async {
    if (!mounted || !_sourceActive()) return;
    final owner = widget.viewModel;
    final binding = ++_binding;
    bool sourceActive() => binding == _binding && _sourceActive();
    setState(() => _error = null);
    final result = await owner.recoverDraftReadiness(
      activation,
      ownerValid: sourceActive,
    );
    if (!mounted || !sourceActive()) return;
    setState(() {
      _ready = result is Success<void> && owner.isActivationCurrent(activation);
      _error = result is Error<void>
          ? result.error
          : _ready
          ? null
          : Exception('La bozza locale non è disponibile.');
    });
  }

  Future<void> _activate() async {
    if (!mounted) return;
    final owner = widget.viewModel;
    final auth = widget.auth;
    final binding = ++_binding;
    bool sourceActive() => binding == _binding && _sourceActive();
    setState(() {
      _ready = false;
      _error = null;
    });
    if (!sourceActive()) return;
    final result = await owner.activate(
      accountId: widget.authority.accountId,
      submissionId: widget.submissionId,
      sessionId: widget.sessionId,
      navigationNonce: widget.navigationNonce,
      creatorName: auth.displayName ?? auth.email,
      creatorEmail: auth.email,
      ownerValid: sourceActive,
    );
    if (!mounted || !sourceActive()) return;
    setState(() {
      _ready = result is Success<void>;
      if (_ready) _activation = owner.activation;
      _error = result is Error<void> ? result.error : null;
    });
    widget.onRecoveryAttempt?.call(_ready);
    if (_ready &&
        sourceActive() &&
        owner.isEditMode &&
        !owner.hasLoadedDetail) {
      owner.requestLoad(activation: owner.activation, ownerValid: sourceActive);
    }
  }

  /// This page still owns its interval, activation and local route.
  bool _current(AdminDraftActivation? activation) =>
      _sourceActive() && widget.viewModel.isActivationCurrent(activation);

  /// One voluntary departure decision; mandatory retirement bypasses it.
  Future<void> _requestExit() async {
    final owner = widget.viewModel;
    final activation = _activation;
    if (_decision != null ||
        !_current(activation) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final review = owner.beginExitDecision(activation);
    if (review == null) return;
    _decision = review;
    var leaving = false;
    try {
      if (!owner.hasUncheckpointedChanges) {
        leaving = true;
        return;
      }
      final choice = await showDialog<UnsavedChangesDecision>(
        context: context,
        useRootNavigator: false,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        builder: (_) => const UnsavedChangesDialog(
          supportingText:
              'Salva ed esci conserva i campi nella bozza locale '
              'su questo dispositivo: '
              'non salva il contributo sul server. '
              'Usa Salva per inviare le modifiche. '
              'Esci senza salvare annulla solo le modifiche ai campi '
              'successive alla '
              'bozza locale o alla versione remota accettata. '
              'Foto in attesa e lavoro '
              'già salvato nella bozza restano conservati.',
        ),
      );
      if (!mounted || !identical(_decision, review) || !_current(activation)) {
        return;
      }
      bool ownsDecision() =>
          mounted && identical(_decision, review) && _current(activation);
      final result = switch (choice) {
        UnsavedChangesDecision.saveAndExit => await owner.checkpointForExit(
          review,
          ownerValid: ownsDecision,
        ),
        UnsavedChangesDecision.discardAndExit => await owner.discardForExit(
          review,
          ownerValid: ownsDecision,
        ),
        UnsavedChangesDecision.cancel || null => null,
      };
      if (!mounted ||
          result == null ||
          !identical(_decision, review) ||
          !_current(activation)) {
        return;
      }
      final confirmed = choice == UnsavedChangesDecision.saveAndExit
          ? owner.isExitCheckpointConfirmed(review)
          : owner.isExitDiscardConfirmed(review);
      if (result is Error<void> || !confirmed) {
        showSnackBarGenericError(context: context);
        return;
      }
      leaving = true;
    } finally {
      if (identical(_decision, review)) {
        _decision = null;
        owner.endExitDecision(review, notify: !leaving);
        if (leaving &&
            mounted &&
            _current(activation) &&
            ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).pop();
        }
      }
    }
  }

  /// Qualifies a consumed moderation effect before its own single pop.
  bool _closeAfterModeration(
    AdminDraftActivation? activation,
    String lane,
    int? execution,
  ) {
    final owner = widget.viewModel;
    if (_closed ||
        _decision != null ||
        activation == null ||
        execution == null ||
        !_current(activation) ||
        ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    final valid = switch (lane) {
      'reject' =>
        execution == owner.rejectExecutionId && owner.rejectSnapshot.completed,
      'promote' =>
        execution == owner.promoteExecutionId &&
            owner.promoteSnapshot.completed,
      'link' =>
        execution == owner.linkExecutionId && owner.linkSnapshot.completed,
      'apply' =>
        execution == owner.applyExecutionId && owner.applySnapshot.completed,
      _ => false,
    };
    if (!valid) return false;
    _closed = true;
    Navigator.of(context).pop(true);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!_sourceActive()) return const SizedBox.shrink();
    final owner = widget.viewModel;
    if (!_ready) {
      final active = owner.activation;
      final recovery = _activation;
      final canReturn =
          _error != null &&
          _authorityCurrent() &&
          active != null &&
          active.owner.accountId == widget.authority.accountId &&
          owner.isActivationCurrent(active);
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: SingleChildScrollView(
            primary: false,
            child: _error == null
                ? const EmptyView.loading(text: Text('Apertura editor...'))
                : EmptyView.error(
                    text: const Text(
                      'Impossibile aprire il contributo. '
                      'Il lavoro già salvato nella bozza locale '
                      'resta conservato.',
                    ),
                    action: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => unawaited(
                            recovery == null
                                ? _activate()
                                : _recoverReadiness(recovery),
                          ),
                          child: const Text('Riprova'),
                        ),
                        if (canReturn)
                          TextButton(
                            key: const ValueKey('admin_return_active_editor'),
                            // Dashboard reopens the exact active session.
                            onPressed: () {
                              if (!mounted ||
                                  !_current(active) ||
                                  _route?.isCurrent != true) {
                                return;
                              }
                              Navigator.of(
                                context,
                              ).pop(adminEditorResumeActive);
                            },
                            child: const Text('Torna all’editor corrente'),
                          ),
                      ],
                    ),
                  ),
          ),
        ),
      );
    }
    void requestBack() {
      if (mounted) Navigator.maybePop(context);
    }

    return ListenableBuilder(
      listenable: owner,
      builder: (context, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(
            LogicalKeyboardKey.escape,
            includeRepeats: false,
          ): requestBack,
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: PopScope<Object?>(
            // Clean, settled work leaves directly; anything else asks or waits.
            canPop:
                _decision == null &&
                owner.canRequestExit &&
                !owner.hasUncheckpointedChanges,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) unawaited(_requestExit());
            },
            child: AdminSubmissionEditorScreen(
              viewModel: owner,
              onBack: requestBack,
              onSaveAdmitted: _openSaveProgress,
              onModerationClose: _closeAfterModeration,
              sourceActive: _sourceActive,
            ),
          ),
        ),
      ),
    );
  }

  /// Presents ordinary local Progress for the execution just admitted.
  void _openSaveProgress(AdminDraftActivation activation, int execution) {
    if (!mounted) return;
    final owner = widget.viewModel;
    if (!_current(activation) ||
        ModalRoute.of(context)?.isCurrent != true ||
        owner.saveExecutionId != execution) {
      return;
    }
    Navigator.of(context).push<void>(
      AdminWorkspacePageRoute(
        builder: (_) => AdminSubmissionSaveProgressScreen(
          viewModel: owner,
          sessionId: activation.owner.sessionId,
          attemptId: execution,
          originActive: _sourceActive,
        ),
      ),
    );
  }
}
