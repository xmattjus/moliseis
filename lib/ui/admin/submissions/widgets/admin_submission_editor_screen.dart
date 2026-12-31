import 'dart:async' show scheduleMicrotask, unawaited;

import 'package:command_it/command_it.dart' as commands;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_decision_area.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_identity_section.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_location_editor.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_media_section.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_recovery_panel.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_fields.dart';
import 'package:moliseis/ui/core/ui/custom_back_button.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/ui/core/ui/text_section_divider.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

enum _ValidationSection { content, location, eventTime }

/// Form screen for creating and editing a moderation submission.
class AdminSubmissionEditorScreen extends StatefulWidget {
  /// Creates an editor backed by application-owned [viewModel] state.
  const AdminSubmissionEditorScreen({
    required this.viewModel,
    required this.onBack,
    required this.onSaveAdmitted,
    required this.onModerationClose,
    required this.sourceActive,
    super.key,
  });

  /// Editor state and commands for this route visit.
  final AdminSubmissionEditorViewModel viewModel;

  /// Explicit Back enters the owning route policy.
  final VoidCallback onBack;

  /// Presents local Progress for the Save this screen just admitted.
  final void Function(AdminEditorActivation activation, int execution)
  onSaveAdmitted;

  /// Allows only the consumed, source-qualified successful moderation effect.
  final bool Function(AdminEditorActivation?, String, int?) onModerationClose;

  /// Checks the originating route and live Admin authority for private effects.
  final bool Function() sourceActive;

  @override
  State<AdminSubmissionEditorScreen> createState() =>
      _AdminSubmissionEditorScreenState();
}

class _AdminSubmissionEditorScreenState
    extends State<AdminSubmissionEditorScreen> {
  final _pickerSource = Object();
  final _formKey = GlobalKey<FormState>();
  final _locationFormKey = GlobalKey<FormState>();
  final GlobalKey _contentTargetKey = GlobalKey();
  final GlobalKey _temporalTargetKey = GlobalKey();
  int _revealCoordinatesRevision = 0;
  String? _validationMessage;
  VoidCallback? _validationReveal;
  _ValidationSection? _validationSection;
  String? _validationContentField;
  AdminEditorActivation? _validationActivation;
  int? _validationHydrationRevision;
  var _validationRevision = 0;
  final _consumed = <String, int?>{};
  late AdminSubmissionEditorViewModel _owner;
  AdminEditorActivation? _boundActivation;
  var _statusDialogOpen = false;
  ModalRoute<dynamic>? _statusDialogRoute;
  var _statusDialogRevoked = false;
  var _dialogSession = 0;
  var _routeExited = false;
  var _decisionsOpen = false;
  FocusNode? _editingFocus;
  ModalRoute<dynamic>? _sourceRoute;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sourceRoute = ModalRoute.of(context);
  }

  @override
  void initState() {
    super.initState();
    _bind(widget.viewModel);
  }

  @override
  void didUpdateWidget(covariant AdminSubmissionEditorScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      _owner.removeListener(_onOwnerChanged);
      _owner.retirePickerPresentation(_pickerSource);
      _bind(widget.viewModel);
    }
  }

  void _bind(AdminSubmissionEditorViewModel owner) {
    _retireStatusDialog();
    _clearValidation();
    _decisionsOpen = false;
    _editingFocus = null;
    _owner = owner;
    _boundActivation = owner.activation;
    _routeExited = false;
    _dialogSession++;
    _statusDialogOpen = false;
    _statusDialogRoute = null;
    _statusDialogRevoked = false;
    // Existing terminals are historical, not new effects for this binding.
    _consumed
      ..clear()
      ..addAll({
        'reconcile': owner.reconcileExecutionId,
        'save': owner.saveExecutionId,
        'reject': owner.rejectExecutionId,
        'promote': owner.promoteExecutionId,
        'addAsset': owner.addAssetExecutionId,
        'deleteAsset': owner.deleteAssetExecutionId,
      });
    // A running execution has not yet delivered its terminal to this binding.
    if (owner.saveSnapshot.isRunning) _consumed.remove('save');
    if (owner.rejectSnapshot.isRunning) _consumed.remove('reject');
    if (owner.promoteSnapshot.isRunning) _consumed.remove('promote');
    if (owner.addAssetSnapshot.isRunning) _consumed.remove('addAsset');
    if (owner.deleteAssetSnapshot.isRunning) _consumed.remove('deleteAsset');
    owner.addListener(_onOwnerChanged);
  }

  bool _owns(AdminSubmissionEditorViewModel owner) =>
      mounted &&
      (_sourceRoute == null || _sourceRoute!.isActive) &&
      widget.sourceActive() &&
      identical(_owner, owner) &&
      identical(widget.viewModel, owner) &&
      !owner.isDisposed &&
      owner.isActivationCurrent(_boundActivation) &&
      !_routeExited;

  bool _hasRouteEffectAuthority(AdminSubmissionEditorViewModel owner) =>
      _owns(owner) && ModalRoute.of(context)?.isCurrent == true;

  void _observeStatusDialogRoute(BuildContext dialogContext, int session) {
    if (!mounted || session != _dialogSession) return;
    // ModalRoute.of subscribes this dialog builder to isCurrent changes. A
    // covering page permanently revokes this session, including an old latch.
    _statusDialogRoute = ModalRoute.of(dialogContext);
    _revokeCoveredStatusDialog();
  }

  void _revokeCoveredStatusDialog() {
    final route = _statusDialogRoute;
    // Normal dialog dismissal makes the route inactive, not covered.
    if (route != null && route.isActive && !route.isCurrent) {
      _statusDialogRevoked = true;
    }
  }

  bool _hasStatusDialogEffectAuthority(AdminSubmissionEditorViewModel owner) {
    if (!_owns(owner) || !_statusDialogOpen) return false;
    _revokeCoveredStatusDialog();
    return !_statusDialogRevoked && _statusDialogRoute?.isCurrent == true;
  }

  void _retireStatusDialog() {
    final dialog = _statusDialogRoute;
    final navigator = dialog?.navigator;
    if (dialog == null || navigator == null) return;
    // Remove only this obsolete dialog, after Navigator's current dispatch.
    // Captured route/navigator references need no disposed State context.
    scheduleMicrotask(() {
      if (navigator.mounted && dialog.isActive) navigator.removeRoute(dialog);
    });
  }

  @override
  void dispose() {
    _retireStatusDialog();
    _dialogSession++;
    _owner.removeListener(_onOwnerChanged);
    _owner.retirePickerPresentation(_pickerSource);
    super.dispose();
  }

  void _request(AdminSubmissionEditorViewModel owner, void Function() action) {
    if (_owns(owner)) action();
  }

  void _closeEditor(
    AdminSubmissionEditorViewModel owner,
    String lane,
    int? execution,
  ) {
    if (!_hasRouteEffectAuthority(owner)) return;
    _routeExited = widget.onModerationClose(_boundActivation, lane, execution);
  }

  void _consume<T>(
    AdminSubmissionEditorViewModel owner,
    String lane,
    int? executionId,
    commands.CommandResult<void, Result<T>?> snapshot,
    void Function() effect,
  ) {
    if (!_owns(owner) ||
        executionId == null ||
        snapshot.isRunning ||
        snapshot.idle ||
        _consumed[lane] == executionId) {
      return;
    }
    _consumed[lane] = executionId;
    // Hidden terminals are consumed, never queued for replay on return. Only
    // Save may feed its editor's currently authoritative confirmation dialog.
    if (_hasRouteEffectAuthority(owner) ||
        lane == 'save' && _hasStatusDialogEffectAuthority(owner)) {
      effect();
    }
  }

  void _onOwnerChanged() {
    if (!mounted) return;
    final owner = _owner;
    final next = owner.activation;
    final previous = _boundActivation;
    if (next != null &&
        previous != null &&
        previous.owner.submissionId == null &&
        next.owner.submissionId != null &&
        previous.owner.accountId == next.owner.accountId &&
        previous.owner.sessionId == next.owner.sessionId) {
      // Adoption changes only the target. Old callbacks retain old tokens.
      _boundActivation = next;
    }
    if (_validationMessage != null &&
        (!owner.isActivationCurrent(_validationActivation) ||
            owner.hydrationRevision != _validationHydrationRevision)) {
      setState(_clearValidation);
    }
    if (!_owns(owner)) return;
    _consume(
      owner,
      'reconcile',
      owner.reconcileExecutionId,
      owner.reconcileSnapshot,
      () {
        if (owner.reconcileSnapshot.hasFailure) _showModerationError(null);
      },
    );
    _consume(owner, 'save', owner.saveExecutionId, owner.saveSnapshot, () {
      // Save never closes the editor, including a completion under a dialog.
      if (owner.saveSnapshot.hasFailure) {
        _showModerationError(owner.saveSnapshot.data);
      }
    });
    _consume(
      owner,
      'reject',
      owner.rejectExecutionId,
      owner.rejectSnapshot,
      () => _handleModerationCompleted(
        owner,
        owner.rejectSnapshot,
        'reject',
        owner.rejectExecutionId,
      ),
    );
    _consume(
      owner,
      'promote',
      owner.promoteExecutionId,
      owner.promoteSnapshot,
      () => _handleModerationCompleted(
        owner,
        owner.promoteSnapshot,
        'promote',
        owner.promoteExecutionId,
      ),
    );
    _consume(
      owner,
      'addAsset',
      owner.addAssetExecutionId,
      owner.addAssetSnapshot,
      () {
        if (owner.addAssetSnapshot.hasFailure) {
          _showModerationError(owner.addAssetSnapshot.data);
        }
      },
    );
    _consume(
      owner,
      'deleteAsset',
      owner.deleteAssetExecutionId,
      owner.deleteAssetSnapshot,
      () {
        if (owner.deleteAssetSnapshot.hasFailure) _showModerationError(null);
      },
    );
  }

  void _handleModerationCompleted<T>(
    AdminSubmissionEditorViewModel owner,
    commands.CommandResult<void, Result<T>?> snapshot,
    String lane,
    int? execution,
  ) {
    if (!_owns(owner)) return;
    if (snapshot.completed) {
      _closeEditor(owner, lane, execution);
    } else if (snapshot.hasFailure) {
      _showModerationError(snapshot.data);
    }
  }

  void _showModerationError(Result<dynamic>? result) {
    if (!_hasRouteEffectAuthority(_owner) &&
        !_hasStatusDialogEffectAuthority(_owner)) {
      return;
    }
    final code = switch (result) {
      Error(:final AdminContentSubmissionApiException error) =>
        error.code?.toUpperCase(),
      _ => null,
    };
    final message = _moderationErrorMessage(code);
    if (message == null) {
      showSnackBarGenericError(context: context);
    } else {
      showSnackBar(
        context: context,
        textContent: message,
        type: SnackBarType.error,
        // A procedure, longer to read than the other messages.
        duration: code == 'PROMOTION_ASSET_NOT_SANITIZED'
            ? SnackBarDuration.long
            : SnackBarDuration.medium,
      );
    }
  }

  /// Maps known promotion failure codes to actionable Italian copy; unknown
  /// codes fall back to the generic snackbar.
  String? _moderationErrorMessage(String? code) => switch (code) {
    'ADMIN_PROFILE_INCOMPLETE' =>
      "Il profilo amministratore richiede un nome e un'email validi.",
    'COORDINATES_REQUIRED' ||
    'INVALID_COORDINATES' ||
    'PROMOTION_COORDINATES_REQUIRED' ||
    'PROMOTION_INVALID_COORDINATES' =>
      'Imposta coordinate valide e salva prima di pubblicare.',
    'PROMOTION_CITY_NOT_FOUND' =>
      'La città non corrisponde a una località disponibile. '
          'Correggila e salva.',
    'PROMOTION_PLACE_HAS_EVENT_DATES' =>
      "Rimuovi le date dell'evento e salva prima di pubblicare "
          'come luogo.',
    'START_DATE_REQUIRED' || 'PROMOTION_START_DATE_REQUIRED' =>
      'Imposta una data di inizio e salva prima di pubblicare '
          "l'evento.",
    'PROMOTION_INVALID_DATE_RANGE' =>
      "Correggi le date dell'evento e salva prima di pubblicare.",
    'PROMOTION_INVALID_NAME' =>
      'Inserisci un nome valido e salva prima di pubblicare.',
    'PROMOTION_INVALID_ASSET' =>
      'Una foto associata non è valida e impedisce la pubblicazione.',
    'PROMOTION_ASSET_NOT_SANITIZED' => switch (_owner.hasPhotoCapacity) {
      true =>
        'Una foto può contenere dati personali. Aggiungila di nuovo, '
            'controlla che ci sia, poi elimina la precedente.',
      // Deleting first leaves no trace in the database if it is interrupted.
      false =>
        'Una foto può contenere dati personali e non c’è posto per altre. '
            'Prima di eliminarla salva il file originale e annota la '
            'sostituzione nella checklist privata. Poi aggiungila di nuovo e '
            'chiudi la voce solo quando la vedi nel contributo.',
      null =>
        'Una foto può contenere dati personali. Non eliminarla ancora: '
            'ricarica il contributo per verificare il numero di foto, poi '
            'riprova a pubblicare.',
    },
    'ASSET_UNAVAILABLE' =>
      'La foto caricata non è più disponibile. Prova di nuovo.',
    'ASSET_COPY_UNAVAILABLE' =>
      'Al momento non è possibile salvare la foto. Prova di nuovo.',
    'PROMOTION_CATEGORY_REQUIRED' =>
      'Seleziona una categoria e salva '
          'prima di pubblicare.',
    'PROMOTION_TARGET_CONFLICT' =>
      'Il contributo è già stato pubblicato con un tipo diverso.',
    'SUBMISSION_CHANGED' =>
      'I dati sono cambiati. Ricarica il contributo e riprova.',
    'INVALID_STATUS_TRANSITION' =>
      'Il contributo non è più in attesa. Torna alla lista e riaprilo.',
    _ => null,
  };

  /// Closes the keyboard so an already-focused input cannot swallow edits
  /// after the request snapshot pops the route on success.
  void _unfocus() {
    FocusManager.instance.primaryFocus?.unfocus();
  }

  /// Durable linkage summary shown for promoted accepted submissions, e.g.
  /// "Pubblicato come evento · ID 123".
  String _publishedAs(AdminSubmissionPromotion promotion) {
    final kind = switch (promotion.target) {
      AdminPromotionTarget.event => 'evento',
      AdminPromotionTarget.place => 'luogo',
    };
    return 'Pubblicato come $kind · ID ${promotion.entityId}';
  }

  static void _dismissDialog(BuildContext dialogContext, [bool? result]) {
    if (!dialogContext.mounted ||
        ModalRoute.of(dialogContext)?.isCurrent != true) {
      return;
    }
    Navigator.of(dialogContext).pop(result);
  }

  Future<void> _confirmPublish(
    AdminSubmissionEditorViewModel viewModel,
    AdminPromotionTarget target,
  ) async {
    if (!mounted) return;
    final activation = viewModel.activation;

    if (!_hasRouteEffectAuthority(viewModel) ||
        viewModel.operationRunning ||
        _statusDialogOpen) {
      return;
    }
    final revision = viewModel.editorRevision;
    final session = ++_dialogSession;
    _unfocus();
    _statusDialogOpen = true;
    _statusDialogRoute = null;
    _statusDialogRevoked = false;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (context) {
          _observeStatusDialogRoute(context, session);
          if (!_owns(viewModel)) return const SizedBox.shrink();
          final question = switch (target) {
            AdminPromotionTarget.event =>
              'Confermi di voler pubblicare questo contributo come evento?',
            AdminPromotionTarget.place =>
              'Confermi di voler pubblicare questo contributo come luogo?',
          };
          return AlertDialog(
            content: Text(question),
            actions: <Widget>[
              TextButton(
                onPressed: () => _dismissDialog(context),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () => _dismissDialog(context, true),
                child: const Text('Conferma'),
              ),
            ],
          );
        },
      );
      if (!mounted) return;
      if (!_hasRouteEffectAuthority(viewModel) ||
          session != _dialogSession ||
          _statusDialogRevoked) {
        return;
      }
      if (confirmed != true ||
          viewModel.operationRunning ||
          revision != viewModel.editorRevision) {
        return;
      }

      _request(
        viewModel,
        () => viewModel.requestPromote(target, activation: activation),
      );
    } finally {
      if (session == _dialogSession && identical(_owner, viewModel)) {
        _statusDialogOpen = false;
        _statusDialogRoute = null;
      }
    }
  }

  Future<void> _confirmReject(AdminSubmissionEditorViewModel viewModel) async {
    if (!mounted) return;
    final activation = viewModel.activation;

    if (!_hasRouteEffectAuthority(viewModel) ||
        viewModel.operationRunning ||
        _statusDialogOpen) {
      return;
    }
    final revision = viewModel.editorRevision;
    final session = ++_dialogSession;
    _unfocus();
    _statusDialogOpen = true;
    _statusDialogRoute = null;
    _statusDialogRevoked = false;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        useRootNavigator: false,
        builder: (context) {
          _observeStatusDialogRoute(context, session);
          if (!_owns(viewModel)) return const SizedBox.shrink();
          return AlertDialog(
            content: const Text(
              'Confermi di voler rifiutare questo contributo?',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => _dismissDialog(context),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () => _dismissDialog(context, true),
                child: const Text('Conferma'),
              ),
            ],
          );
        },
      );
      if (!mounted) return;
      if (!_hasRouteEffectAuthority(viewModel) ||
          session != _dialogSession ||
          _statusDialogRevoked) {
        return;
      }
      if (confirmed != true ||
          viewModel.operationRunning ||
          revision != viewModel.editorRevision) {
        return;
      }

      _request(
        viewModel,
        () => viewModel.requestReject(activation: activation),
      );
    } finally {
      if (session == _dialogSession && identical(_owner, viewModel)) {
        _statusDialogOpen = false;
        _statusDialogRoute = null;
      }
    }
  }

  Future<void> _confirmAssetDeletion(
    AdminSubmissionEditorViewModel viewModel,
    int assetId,
  ) async {
    if (!mounted) return;
    final activation = viewModel.activation;

    if (!_hasRouteEffectAuthority(viewModel) || viewModel.operationRunning) {
      return;
    }
    _unfocus();
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: false,
      builder: (context) {
        if (!_owns(viewModel)) return const SizedBox.shrink();
        return AlertDialog(
          content: const Text('Rimuovere questa foto dal suggerimento?'),
          actions: <Widget>[
            TextButton(
              onPressed: () => _dismissDialog(context),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () => _dismissDialog(context, true),
              child: const Text('Conferma'),
            ),
          ],
        );
      },
    );
    if (!mounted) return;
    if (!_hasRouteEffectAuthority(viewModel) ||
        confirmed != true ||
        viewModel.operationRunning ||
        !viewModel.assets.any((asset) => asset.id == assetId)) {
      return;
    }
    _request(
      viewModel,
      () => viewModel.requestDeleteAsset(assetId, activation: activation),
    );
  }

  void _clearValidation() {
    _validationMessage = null;
    _validationReveal = null;
    _validationSection = null;
    _validationContentField = null;
    _validationActivation = null;
    _validationHydrationRevision = null;
    _validationRevision++;
  }

  void _editFields(
    AdminSubmissionEditorViewModel owner,
    _ValidationSection section,
    String? field,
    AdminEditorActivation? activation,
    VoidCallback edit,
  ) {
    if (!_owns(owner) || !owner.isActivationCurrent(activation)) return;
    final before = owner.editorRevision;
    final previousIssue = owner.eventTimeIssue;
    edit();
    if (!_owns(owner)) return;
    if (_validationSection == section &&
        (_validationContentField == null || _validationContentField == field) &&
        (owner.editorRevision != before ||
            owner.eventTimeIssue != previousIssue)) {
      setState(_clearValidation);
    }
  }

  void _save(
    AdminSubmissionEditorViewModel owner,
    AdminEditorActivation? activation, {
    bool validate = true,
  }) {
    if (!_owns(owner)) return;
    if (!owner.isActivationCurrent(activation)) return;
    final contentErrors = validate
        ? _formKey.currentState?.validateGranularly()
        : null;
    final locationErrors = validate
        ? _locationFormKey.currentState?.validateGranularly()
        : null;
    final contentOk = !validate || contentErrors?.isEmpty == true;
    final locationOk = !validate || locationErrors?.isEmpty == true;
    final eventTimeOk = !validate || owner.validateEventTimeForSave();
    if (!contentOk || !locationOk || !eventTimeOk) {
      final location = contentOk && !locationOk;
      final field = !contentOk
          ? contentErrors?.firstOrNull
          : locationErrors?.firstOrNull;
      final revealRevision = ++_validationRevision;
      setState(() {
        _validationSection = !contentOk
            ? _ValidationSection.content
            : location
            ? _ValidationSection.location
            : _ValidationSection.eventTime;
        _validationContentField = !contentOk && field != null
            ? field.widget.key ==
                      ValueKey<(int?, String)>((
                        owner.hydrationRevision,
                        'city',
                      ))
                  ? 'city'
                  : field.widget.key ==
                        ValueKey<(int?, String)>((
                          owner.hydrationRevision,
                          'name',
                        ))
                  ? 'name'
                  : 'description'
            : null;
        _validationActivation = activation;
        _validationHydrationRevision = owner.hydrationRevision;
        _validationMessage = !contentOk
            ? 'Controlla i campi del contributo.'
            : !locationOk
            ? 'Correggi le coordinate della posizione.'
            : 'Controlla data e ora dell’evento.';
        _validationReveal = () {
          if (revealRevision != _validationRevision ||
              !_hasRouteEffectAuthority(owner) ||
              !owner.isActivationCurrent(activation)) {
            return;
          }
          if (_decisionsOpen) _closeDecisions(restoreFocus: false);
          if (location) setState(() => _revealCoordinatesRevision++);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (revealRevision != _validationRevision ||
                !_hasRouteEffectAuthority(owner) ||
                !owner.isActivationCurrent(activation)) {
              return;
            }
            final target = field?.mounted == true
                ? field!.context
                : !eventTimeOk
                ? _temporalTargetKey.currentContext
                : location
                ? _locationFormKey.currentContext
                : _formKey.currentContext;
            if (target != null && target.mounted) {
              Scrollable.ensureVisible(
                target,
                alignment: .5,
                duration: Durations.medium2,
              );
            }
          });
        };
      });
      _validationReveal?.call();
      return;
    }
    if (contentOk && locationOk && eventTimeOk) {
      setState(_clearValidation);
      _unfocus();
      if (!owner.requestSave(
        activation: activation,
        resumeCaptured: !validate,
      )) {
        return;
      }
      _openSaveProgress(owner, activation);
    }
  }

  void _openSaveProgress(
    AdminSubmissionEditorViewModel owner,
    AdminEditorActivation? activation,
  ) {
    if (!mounted) return;
    if (!_owns(owner) ||
        activation == null ||
        !owner.isActivationCurrent(activation)) {
      return;
    }
    // Save holds its synchronous reservation until deferred settlement.
    final execution = owner.saveExecutionId;
    if (execution != null) widget.onSaveAdmitted(activation, execution);
  }

  String _recoveryMessage(AdminEditorRecoveryState state) => switch (state) {
    AdminEditorRecoveryState.conflict =>
      'Il contributo remoto è cambiato. Le modifiche locali sono conservate. '
          'Confronta le versioni prima di proseguire.',
    AdminEditorRecoveryState.finalized =>
      'Il contributo non è più in attesa. '
          'Puoi consultarlo o tornare alla lista.',
    AdminEditorRecoveryState.missing =>
      'Il contributo remoto non è disponibile. '
          'I campi restano disponibili nell’editor. '
          'Puoi verificarne di nuovo lo stato o tornare alla lista.',
    AdminEditorRecoveryState.denied =>
      'Accesso al contributo non autorizzato. Il salvataggio remoto è sospeso. '
          'Verifica l’accesso prima di riprovare; '
          'i campi restano disponibili nell’editor.',
    AdminEditorRecoveryState.incompatible =>
      'La versione remota non è utilizzabile. '
          'Nessun campo locale è stato sostituito. '
          'Puoi riprovare o tornare alla lista.',
    AdminEditorRecoveryState.unresolvedIntent =>
      'L’esito del salvataggio precedente è ancora da verificare. '
          'Le modifiche locali sono conservate: verifica l’esito remoto '
          'prima di un nuovo salvataggio.',
    AdminEditorRecoveryState.none || AdminEditorRecoveryState.retryable =>
      'Impossibile caricare il contributo. '
          'I campi restano disponibili nell’editor. '
          'Puoi riprovare o tornare alla lista.',
  };

  void _revealContent(
    AdminSubmissionEditorViewModel owner,
    AdminEditorActivation? activation,
  ) {
    if (!_hasRouteEffectAuthority(owner) ||
        !owner.isActivationCurrent(activation)) {
      return;
    }
    if (_decisionsOpen) {
      _closeDecisions(restoreFocus: false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _revealContent(owner, activation);
      });
      return;
    }
    final targetContext = _contentTargetKey.currentContext;
    if (targetContext != null) {
      Scrollable.ensureVisible(targetContext, duration: Durations.medium2);
    }
  }

  void _closeDecisions({bool restoreFocus = true}) {
    final focus = _editingFocus;
    _editingFocus = null;
    setState(() => _decisionsOpen = false);
    if (restoreFocus && focus != null) {
      final owner = _owner;
      final activation = owner.activation;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_owns(owner) &&
            owner.isActivationCurrent(activation) &&
            !_decisionsOpen &&
            focus.context != null &&
            focus.canRequestFocus) {
          focus.requestFocus();
        }
      });
    }
  }

  Widget _decisionArea(
    AdminSubmissionEditorViewModel viewModel,
    AdminEditorActivation? activation, {
    required bool expanded,
    bool scrollAll = false,
  }) {
    final pending = viewModel.status == AdminSubmissionStatus.pending;
    final recovery =
        viewModel.recoveryState != AdminEditorRecoveryState.none ||
        viewModel.loadSnapshot.hasFailure ||
        viewModel.canResumeCapturedSave ||
        viewModel.canRequestSaveReadBack ||
        viewModel.canRefreshSaveAuthority;
    final recoverySummary = viewModel.canResumeCapturedSave
        ? 'Puoi riprendere il salvataggio acquisito. '
              'Le modifiche successive restano conservate.'
        : viewModel.canRefreshSaveAuthority
        ? 'Ricarica lo stato remoto prima di proseguire.'
        : _recoveryMessage(viewModel.recoveryState);
    final finalized =
        viewModel.status == AdminSubmissionStatus.accepted ||
        viewModel.status == AdminSubmissionStatus.rejected;
    final save = FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
        foregroundColor: Theme.of(context).colorScheme.onSecondaryContainer,
      ),
      onPressed: !viewModel.canRequestSave
          ? null
          : () => _save(viewModel, activation),
      icon: const Icon(Symbols.save),
      label: Text(viewModel.isEditMode ? 'Salva modifiche' : 'Crea contributo'),
    );
    final publish = FilledButton.tonal(
      onPressed:
          viewModel.isDirty ||
              !viewModel.canRequestPromote ||
              !viewModel.hasPublishableCategory
          ? null
          : () => unawaited(
              _confirmPublish(
                viewModel,
                viewModel.isEvent
                    ? AdminPromotionTarget.event
                    : AdminPromotionTarget.place,
              ),
            ),
      child: Text(
        viewModel.isEvent ? 'Pubblica come evento' : 'Pubblica come luogo',
      ),
    );
    final recoveryActions = <Widget>[
      if (viewModel.canResumeCapturedSave)
        TextButton(
          onPressed: () => _save(viewModel, activation, validate: false),
          child: const Text('Riprendi salvataggio'),
        ),
      if (viewModel.canRequestSaveReadBack)
        TextButton(
          onPressed: () =>
              viewModel.requestSaveReadBack(activation: activation),
          child: const Text('Verifica esito remoto'),
        ),

      if (viewModel.canRefreshSaveAuthority)
        TextButton(
          key: const ValueKey('admin_recovery_reload'),
          onPressed: () => _request(
            viewModel,
            () => viewModel.requestLoad(
              activation: activation,
              ownerValid: () => _owns(viewModel),
            ),
          ),
          child: const Text('Ricarica stato remoto'),
        ),
      if ((viewModel.recoveryState != AdminEditorRecoveryState.none ||
              viewModel.loadSnapshot.hasFailure) &&
          !viewModel.canRefreshSaveAuthority)
        TextButton(
          key: const ValueKey('admin_recovery_reload'),
          onPressed: !viewModel.canRequestLoad
              ? null
              : () => _request(
                  viewModel,
                  () => viewModel.requestLoad(
                    activation: activation,
                    ownerValid: () => _owns(viewModel),
                  ),
                ),
          child: const Text('Riprova'),
        ),
      if (viewModel.recoveryState != AdminEditorRecoveryState.none ||
          viewModel.loadSnapshot.hasFailure)
        TextButton(
          key: const ValueKey('admin_recovery_return'),
          onPressed: () {
            if (!_hasRouteEffectAuthority(viewModel) ||
                !viewModel.isActivationCurrent(activation)) {
              return;
            }
            Navigator.maybePop(context);
          },
          child: const Text('Torna alla lista'),
        ),
    ];
    final actions = <Widget>[];
    Widget? primary;
    if (!viewModel.isEditMode || pending) {
      if (recovery) {
        if (recoveryActions.isNotEmpty) {
          primary = recoveryActions.first;
          actions.addAll(recoveryActions.skip(1));
        }
        actions.add(save);
      } else if (!viewModel.isEditMode || viewModel.isDirty) {
        primary = save;
      } else {
        primary = publish;
        actions.add(save);
      }
      if (pending) {
        if (!identical(primary, publish)) actions.add(publish);
        actions.add(
          FilledButton.tonal(
            onPressed: viewModel.isDirty || !viewModel.canRequestReject
                ? null
                : () => unawaited(_confirmReject(viewModel)),
            child: const Text('Rifiuta'),
          ),
        );
      }
    } else {
      if (recovery && recoveryActions.isNotEmpty) {
        primary = recoveryActions.first;
        actions.addAll(recoveryActions.skip(1));
      } else {
        actions.addAll(recoveryActions);
      }
    }
    if (!recovery && (!viewModel.isEditMode || pending)) {
      actions.addAll(recoveryActions);
    }
    final guidance = <Widget>[
      if (recovery) Text(recoverySummary),
      if (pending && viewModel.isDirty)
        const Text(
          'Salva le modifiche prima di moderare. Il salvataggio non pubblica.',
        ),
      if (pending && !viewModel.isDirty && !viewModel.hasPublishableCategory)
        TextButton(
          onPressed: () => _revealContent(viewModel, activation),
          child: const Text(
            'Seleziona una categoria e salva prima di pubblicare.',
          ),
        ),
    ];
    final status = viewModel.operationRunning
        ? viewModel.saveSnapshot.isRunning
              ? 'Salvataggio in corso…'
              : 'Operazione in corso…'
        : recovery
        ? 'Recupero richiesto'
        : finalized
        ? '${viewModel.status!.label} · sola lettura'
        : pending && !viewModel.isDirty && !viewModel.hasPublishableCategory
        ? 'Categoria da selezionare e salvare'
        : null;
    return AdminSubmissionDecisionArea(
      key: ObjectKey(viewModel),
      expanded: expanded,
      scrollAll: scrollAll,
      primaryAction: primary is ButtonStyleButton
          ? FilledButton(
              key: primary.key,
              onPressed: primary.onPressed,
              child: primary.child,
            )
          : primary,
      secondaryActions: actions,
      guidance: guidance,
      status: status == null ? null : Text(status),
      feedback: _validationMessage == null
          ? null
          : TextButton.icon(
              key: const ValueKey('admin_validation_feedback'),
              onPressed: _validationReveal,
              icon: const Icon(Icons.error_outline),
              label: Text(_validationMessage!),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final viewModel = widget.viewModel;

    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        if (!_owns(viewModel)) return const SizedBox.shrink();
        final activation = viewModel.activation;
        final status = viewModel.status;
        final observation = viewModel.recoveryObservation;

        if (viewModel.isEditMode &&
            viewModel.loading &&
            !viewModel.hasLoadedDetail) {
          return Scaffold(
            appBar: AppBar(leading: CustomBackButton(onPressed: widget.onBack)),
            body: const Center(
              child: SingleChildScrollView(
                primary: false,
                child: EmptyView.loading(text: Text('Caricamento in corso...')),
              ),
            ),
          );
        }
        // New typing may coexist with a captured Save. Other mutation lanes
        // keep their existing interaction protection.
        final lockEditor =
            !viewModel.isEditable ||
            (viewModel.operationRunning && !viewModel.saveSnapshot.isRunning) ||
            viewModel.loading;

        final content = CustomScrollView(
          key: const ValueKey<String>('admin_submission_editor_scroll'),
          slivers: <Widget>[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    AdminSubmissionIdentitySection(
                      name: viewModel.name,
                      city: viewModel.city,
                      isEvent: viewModel.isEvent,
                      status: status,
                      imported: viewModel.isImported,
                      publicationLabel: switch (viewModel.promotion) {
                        final promotion?
                            when status == AdminSubmissionStatus.accepted =>
                          _publishedAs(promotion),
                        _ => null,
                      },
                    ),
                    if (viewModel.recoveryState !=
                            AdminEditorRecoveryState.none ||
                        viewModel.loadSnapshot.hasFailure)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(_recoveryMessage(viewModel.recoveryState)),
                      ),
                    if (observation != null)
                      AdminSubmissionRecoveryPanel(
                        local: observation.localSnapshot,
                        remote: observation.remoteSnapshot,
                        status: observation.detail.status,
                        onAccept:
                            !viewModel.canReconcile(
                              observation,
                              acceptRemote: true,
                            )
                            ? null
                            : () => _request(
                                viewModel,
                                () => viewModel.requestReconcile(
                                  observation,
                                  acceptRemote: true,
                                  activation: activation,
                                  ownerValid: () => _owns(viewModel),
                                ),
                              ),
                        onKeep:
                            !viewModel.canReconcile(
                              observation,
                              acceptRemote: false,
                            )
                            ? null
                            : () => _request(
                                viewModel,
                                () => viewModel.requestReconcile(
                                  observation,
                                  acceptRemote: false,
                                  activation: activation,
                                  ownerValid: () => _owns(viewModel),
                                ),
                              ),
                      ),
                    Focus(
                      canRequestFocus: !lockEditor,
                      descendantsAreFocusable: !lockEditor,
                      child: IgnorePointer(
                        ignoring: lockEditor,
                        child: KeyedSubtree(
                          key: _contentTargetKey,
                          child: ContentSubmissionFields(
                            pickerUseRootNavigator: false,
                            pickerOwnerValid: () =>
                                _owns(viewModel) &&
                                viewModel.isActivationCurrent(activation),
                            key: ObjectKey(viewModel),
                            formKey: _formKey,
                            hydrationRevision: viewModel.hydrationRevision,
                            eventModeLocked: viewModel.isImported,
                            category: viewModel.category,
                            city: viewModel.city,
                            name: viewModel.name,
                            description: viewModel.description,
                            descriptionDelta: viewModel.descriptionDelta,
                            isEvent: viewModel.isEvent,
                            allDay: viewModel.allDay,
                            onAllDayChanged: (allDay) => _editFields(
                              viewModel,
                              _ValidationSection.eventTime,
                              null,
                              activation,
                              () => viewModel.setAllDay(
                                allDay: allDay,
                                activation: activation,
                              ),
                            ),
                            startCalendarDate: viewModel.startCalendarDate,
                            startClockTime: viewModel.startClockTime,
                            endCalendarDate: viewModel.endCalendarDate,
                            eventTimeIssue: viewModel.eventTimeIssue,
                            onCategorySelected: (value) => _request(
                              viewModel,
                              () => viewModel.setCategory(
                                value,
                                activation: activation,
                              ),
                            ),
                            onCategoryDeleted: () => _request(
                              viewModel,
                              () => viewModel.setCategory(
                                null,
                                activation: activation,
                              ),
                            ),
                            onCityChanged: (value) => _editFields(
                              viewModel,
                              _ValidationSection.content,
                              'city',
                              activation,
                              () => viewModel.setCity(
                                value,
                                activation: activation,
                              ),
                            ),
                            onNameChanged: (value) => _editFields(
                              viewModel,
                              _ValidationSection.content,
                              'name',
                              activation,
                              () => viewModel.setName(
                                value,
                                activation: activation,
                              ),
                            ),
                            onDescriptionChanged:
                                ({
                                  required description,
                                  required descriptionDelta,
                                }) => _editFields(
                                  viewModel,
                                  _ValidationSection.content,
                                  'description',
                                  activation,
                                  () => viewModel.setDescription(
                                    activation: activation,
                                    description: description,
                                    descriptionDelta: descriptionDelta,
                                  ),
                                ),
                            onEventChanged: (enabled) => _editFields(
                              viewModel,
                              _ValidationSection.eventTime,
                              null,
                              activation,
                              () => viewModel.setEventEnabled(
                                enabled: enabled,
                                activation: activation,
                              ),
                            ),
                            onStartDateChanged: (value) => _editFields(
                              viewModel,
                              _ValidationSection.eventTime,
                              null,
                              activation,
                              () => viewModel.setStartCalendarDate(
                                value,
                                activation: activation,
                              ),
                            ),
                            onStartTimeChanged: (value) => _editFields(
                              viewModel,
                              _ValidationSection.eventTime,
                              null,
                              activation,
                              () => viewModel.setStartClockTime(
                                value,
                                activation: activation,
                              ),
                            ),
                            onEndDateChanged: (value) => _editFields(
                              viewModel,
                              _ValidationSection.eventTime,
                              null,
                              activation,
                              () => viewModel.setEndCalendarDate(
                                value,
                                activation: activation,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(key: _temporalTargetKey, height: 8),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const TextSectionDivider('Posizione'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Focus(
                      canRequestFocus: !lockEditor,
                      descendantsAreFocusable: !lockEditor,
                      child: IgnorePointer(
                        ignoring: lockEditor,
                        child: AdminSubmissionLocationEditor(
                          ownerValid: () =>
                              _owns(viewModel) &&
                              viewModel.isActivationCurrent(activation),
                          key: ObjectKey(viewModel),
                          latitudeText: viewModel.latitudeText,
                          longitudeText: viewModel.longitudeText,
                          formKey: _locationFormKey,
                          revealCoordinatesRevision: _revealCoordinatesRevision,
                          onLatitudeTextChanged: (value) => _editFields(
                            viewModel,
                            _ValidationSection.location,
                            null,
                            activation,
                            () => viewModel.setLatitudeText(
                              value,
                              activation: activation,
                            ),
                          ),
                          onLongitudeTextChanged: (value) => _editFields(
                            viewModel,
                            _ValidationSection.location,
                            null,
                            activation,
                            () => viewModel.setLongitudeText(
                              value,
                              activation: activation,
                            ),
                          ),
                          onMapCoordinatesSelected: (latitude, longitude) =>
                              _editFields(
                                viewModel,
                                _ValidationSection.location,
                                null,
                                activation,
                                () => viewModel.setCoordinates(
                                  latitude,
                                  longitude,
                                  activation: activation,
                                ),
                              ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SliverToBoxAdapter(
              child: AdminSubmissionMediaSection(
                viewModel: viewModel,
                onAdd: () {
                  _unfocus();
                  _request(
                    viewModel,
                    () => viewModel.requestAddAsset(
                      activation: activation,
                      source: _pickerSource,
                      ownerValid: () => _owns(viewModel),
                    ),
                  );
                },
                onRemoveSelected: (asset) => _request(
                  viewModel,
                  () => viewModel.requestRemoveSelectedAsset(
                    asset,
                    activation: activation,
                  ),
                ),
                onRemoveAsset: (id) =>
                    unawaited(_confirmAssetDeletion(viewModel, id)),
              ),
            ),
            if (viewModel.isEditMode)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: AdminSubmissionMetadataSection(
                    submissionId: viewModel.submissionId,
                    createdAt: viewModel.createdAt,
                    modifiedAt: viewModel.modifiedAt,
                  ),
                ),
              ),
          ],
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            final scale = MediaQuery.textScalerOf(context).scale(16) / 16;
            final expanded =
                constraints.maxWidth >= 840 &&
                constraints.maxWidth >= (520 + 320) * scale + 24;
            final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
            final topInset = MediaQuery.paddingOf(context).top;
            final bottomInset = MediaQuery.paddingOf(context).bottom;
            // These outer constraints include the keyboard and system padding.
            final availableHeight =
                (constraints.maxHeight -
                        keyboardInset -
                        topInset -
                        kToolbarHeight -
                        bottomInset)
                    .clamp(0.0, double.infinity);
            final constrained = availableHeight < 480 * scale;
            final completeSurface = constrained || _decisionsOpen;
            final decisions = _decisionArea(
              viewModel,
              activation,
              expanded: expanded,
              scrollAll: completeSurface,
            );
            return Scaffold(
              bottomNavigationBar: expanded || completeSurface
                  ? null
                  : Padding(
                      padding: EdgeInsets.only(bottom: keyboardInset),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight:
                              availableHeight - 160 * scale + bottomInset,
                        ),
                        child: decisions,
                      ),
                    ),
              body: Column(
                children: [
                  AppBar(
                    leading: CustomBackButton(onPressed: widget.onBack),
                    title: Text(
                      viewModel.isEditMode
                          ? 'Revisiona contributo'
                          : 'Nuovo contributo',
                    ),
                    actions: completeSurface
                        ? [
                            Tooltip(
                              key: const ValueKey('admin_open_decisions'),
                              message: _decisionsOpen
                                  ? 'Torna al contenuto'
                                  : [
                                      'Decisioni',
                                      if (_validationMessage case final issue?)
                                        'Errore: $issue',
                                    ].join(' · '),
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                ),
                                onPressed: () {
                                  if (!_owns(viewModel)) return;
                                  if (_decisionsOpen) {
                                    _closeDecisions();
                                  } else {
                                    _editingFocus =
                                        FocusManager.instance.primaryFocus;
                                    setState(() => _decisionsOpen = true);
                                  }
                                },
                                icon: Icon(
                                  _decisionsOpen
                                      ? Icons.edit_outlined
                                      : _validationMessage != null
                                      ? Icons.error_outline
                                      : Icons.fact_check_outlined,
                                ),
                                label: Text(
                                  _decisionsOpen ? 'Contenuto' : 'Decisioni',
                                ),
                              ),
                            ),
                          ]
                        : null,
                  ),
                  Expanded(
                    child: Semantics(
                      container: true,
                      child: SafeArea(
                        top: false,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ExcludeFocus(
                              excluding: _decisionsOpen,
                              child: Flex(
                                direction: expanded
                                    ? Axis.horizontal
                                    : Axis.vertical,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: Align(
                                      alignment: Alignment.topCenter,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 800,
                                        ),
                                        child: content,
                                      ),
                                    ),
                                  ),
                                  if (expanded && !completeSurface)
                                    SizedBox(
                                      width: 320 * scale,
                                      child: decisions,
                                    ),
                                ],
                              ),
                            ),
                            if (_decisionsOpen)
                              BlockSemantics(
                                child: FocusScope(
                                  autofocus: true,
                                  child: decisions,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
