import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_editor_operations.dart';
import 'package:moliseis/utils/result.dart';

/// Publish and Reject of the saved, pending submission.
final class AdminEditorModeration {
  /// Decides for the presentation that [isCurrent]. [eventTimeReady] says
  /// whether the dates can be published, and shows why not.
  AdminEditorModeration({
    required AdminEditorSession session,
    required AdminEditorOperations operations,
    required AdminContentSubmissionRepository repository,
    required bool Function(AdminEditorActivation?) isCurrent,
    required bool Function() eventTimeReady,
  }) : _session = session,
       _operations = operations,
       _repository = repository,
       _isCurrent = isCurrent,
       _eventTimeReady = eventTimeReady;

  final AdminEditorSession _session;
  final AdminEditorOperations _operations;
  final AdminContentSubmissionRepository _repository;
  final bool Function(AdminEditorActivation?) _isCurrent;
  final bool Function() _eventTimeReady;

  /// Captured before the operation is reserved.
  Exception? _refusal() {
    final state = _session.state;
    if (state?.owner.submissionId == null) {
      return Exception('Non puoi moderare un nuovo contributo.');
    }
    if (state!.detail == null || state.changesBlocked) {
      return Exception('Carica il contributo prima di moderarlo.');
    }
    if (state.isDirty) {
      return Exception('Salva le modifiche prima di pubblicare o rifiutare.');
    }
    if (state.detail!.status != AdminSubmissionStatus.pending) {
      return Exception('Questo contributo è già stato moderato.');
    }
    return null;
  }

  /// Reserves rejection of the clean, pending submission.
  bool requestReject({required AdminEditorActivation? activation}) {
    if (!_isCurrent(activation)) return false;
    final refusal = _refusal();
    return _operations.admit<void>(_operations.reject, () async {
      if (refusal != null) return Result.error(refusal);
      final result = await _repository.reject(activation!.owner.submissionId!);
      if (!_isCurrent(activation)) return editorUnavailable();
      if (result is Success<void>) {
        _session.recordDecision(AdminSubmissionStatus.rejected);
      }
      return result;
    });
  }

  /// Reserves publication to the explicitly selected target.
  bool requestPromote(
    AdminPromotionTarget target, {
    required AdminEditorActivation? activation,
  }) {
    if (!_isCurrent(activation)) return false;
    final category = _session.state?.current.category;
    final reviewed = [...?_session.state?.detail?.assets.map((it) => it.id)];
    final refusal =
        _refusal() ??
        (category == null || category == ContentCategory.unknown
            ? Exception('Seleziona una categoria e salva prima di pubblicare.')
            : null);
    return _operations.admit<AdminSubmissionPromotion>(
      _operations.promote,
      () async {
        if (refusal != null) return Result.error(refusal);
        if (target == AdminPromotionTarget.event && !_eventTimeReady()) {
          return Result.error(
            Exception(
              'Completa i dati temporali prima di pubblicare l’evento.',
            ),
          );
        }
        final result = await _repository.promote(
          activation!.owner.submissionId!,
          target,
          assetIds: reviewed,
        );
        if (!_isCurrent(activation)) return editorUnavailable();
        switch (result) {
          case Success<AdminSubmissionPromotion>(:final value):
            _session.recordDecision(AdminSubmissionStatus.accepted, value);
          case Error(
            error: AdminContentSubmissionApiException(
              code: 'PROMOTION_ASSETS_CHANGED',
            ),
          ):
            _session.blockChanges(const AdminEditorRemoteChanged());
          case Error():
        }
        return result;
      },
    );
  }
}
