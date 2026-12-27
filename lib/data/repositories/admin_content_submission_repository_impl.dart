import 'package:moliseis/data/mappers/admin_submission_mapper.dart';
import 'package:moliseis/data/mappers/submission_asset_mapper.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/data/services/api/supabase_functions_fetch_error.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/repositories/admin_dispatch_authority.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Edge Function implementation of the admin submissions repository.
final class AdminContentSubmissionRepositoryImpl
    implements AdminContentSubmissionRepository {
  AdminContentSubmissionRepositoryImpl({
    required Logger logger,
    required SupabaseClient supabaseClient,
    required AdminDispatchAuthority dispatchAuthority,
  }) : _logger = logger,
       _supabaseClient = supabaseClient,
       _dispatchAuthority = dispatchAuthority;

  static const _functionName = 'admin-content-submissions';

  final Logger _logger;
  final SupabaseClient _supabaseClient;
  final AdminDispatchAuthority _dispatchAuthority;

  @override
  Future<Result<List<AdminSubmission>>> list() {
    return _invoke(
      operation: 'list',
      body: <String, dynamic>{'operation': 'list'},
      parse: _listFromEnvelope,
    );
  }

  @override
  Future<Result<AdminSubmission>> getById(int id) {
    return _invoke(
      operation: 'getById',
      body: <String, dynamic>{'operation': 'getById', 'submission_id': id},
      parse: _submissionFromEnvelope,
    );
  }

  @override
  Future<Result<AdminSubmissionCreateResult>> create(
    AdminSubmissionInput input, {
    String? clientSubmissionId,
  }) {
    if (clientSubmissionId == null ||
        !RegExp(
          '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-'
          r'[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ).hasMatch(clientSubmissionId)) {
      return Future.value(
        const Result.error(
          FormatException('clientSubmissionId must be a UUID-v4'),
        ),
      );
    }
    return _invoke(
      operation: 'create',
      body: <String, dynamic>{
        'operation': 'create',
        'client_submission_id': clientSubmissionId,
        'input': adminSubmissionInputToWireMap(input),
      },
      parse: _createFromEnvelope,
    );
  }

  @override
  Future<Result<AdminSubmission>> update(
    int id,
    AdminSubmissionInput input, {
    String? expectedModifiedAt,
  }) {
    if (expectedModifiedAt == null ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$',
        ).hasMatch(expectedModifiedAt)) {
      return Future.value(
        const Result.error(
          AdminUpdateNotDispatched(
            FormatException(
              'expectedModifiedAt must be an exact backend token',
            ),
          ),
        ),
      );
    }
    return _invoke(
      operation: 'update',
      body: <String, dynamic>{
        'operation': 'update',
        'submission_id': id,
        'expected_modified_at': expectedModifiedAt,
        'input': adminSubmissionInputToWireMap(input),
      },
      parse: _submissionFromEnvelope,
    );
  }

  @override
  Future<Result<AdminEventResolution>> reject(
    int id, {
    bool? ignoreSource,
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) {
    return _invoke(
      operation: 'changeStatus',
      body: <String, dynamic>{
        'operation': 'changeStatus',
        'submission_id': id,
        // Rejection is the only final transition this repository can express;
        // Acceptance uses the explicit promotion/link/apply operations.
        'status': AdminSubmissionStatus.rejected.name,
        'ignore_source': ?ignoreSource,
        ..._sourceAcknowledgement(acknowledgeCurrentSource, expectedSourceHash),
      },
      parse: _rejectFromEnvelope,
    );
  }

  @override
  Future<Result<AdminSubmissionPromotion>> promote(
    int id,
    AdminPromotionTarget target, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) {
    return _invoke(
      operation: 'promote',
      body: <String, dynamic>{
        'operation': 'promote',
        'submission_id': id,
        'target': target.name,
        ..._sourceAcknowledgement(acknowledgeCurrentSource, expectedSourceHash),
      },
      parse: _promotionFromEnvelope,
    );
  }

  @override
  Future<Result<AdminEventCandidates>> eventCandidates(
    int id, {
    String? searchName,
    int? targetEventId,
  }) => _invoke(
    operation: 'eventCandidates',
    body: {
      'operation': 'eventCandidates',
      'submission_id': id,
      'search_name': ?searchName,
      'target_event_id': ?targetEventId,
    },
    parse: (value) => adminEventCandidatesFromWire(
      _object(value, 'candidates response')['candidates'],
    ),
  );

  @override
  Future<Result<AdminEventMergePreview>> mergePreview(
    int id,
    int targetEventId,
  ) => _invoke(
    operation: 'mergePreview',
    body: {
      'operation': 'mergePreview',
      'submission_id': id,
      'target_event_id': targetEventId,
    },
    parse: (value) => adminEventMergePreviewFromWire(
      _object(value, 'preview response')['preview'],
    ),
  );

  @override
  Future<Result<AdminEventResolution>> link(
    int id,
    int targetEventId, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) => _invoke(
    operation: 'link',
    body: {
      'operation': 'link',
      'submission_id': id,
      'target_event_id': targetEventId,
      ..._sourceAcknowledgement(acknowledgeCurrentSource, expectedSourceHash),
    },
    parse: (value) => adminEventResolutionFromWire(
      _object(value, 'link response')['resolution'],
    ),
  );

  @override
  Future<Result<AdminEventResolution>> apply(
    int id,
    AdminEventMergePreview preview, {
    bool? acknowledgeCurrentSource,
    String? expectedSourceHash,
  }) => _invoke(
    operation: 'apply',
    body: {
      'operation': 'apply',
      'submission_id': id,
      'target_event_id': preview.targetEventId,
      'submission_version_token': preview.submissionVersionToken,
      'event_version_token': preview.eventVersionToken,
      ..._sourceAcknowledgement(acknowledgeCurrentSource, expectedSourceHash),
    },
    parse: (value) => adminEventResolutionFromWire(
      _object(value, 'apply response')['resolution'],
    ),
  );

  @override
  Future<Result<List<AdminIgnoredSource>>> listIgnoredSources() => _invoke(
    operation: 'listIgnoredSources',
    body: {'operation': 'listIgnoredSources'},
    parse: (value) {
      final sources = _object(value, 'ignored sources')['sources'];
      if (sources is! List) throw const FormatException('sources is invalid');
      return sources.map(adminIgnoredSourceFromWire).toList();
    },
  );

  @override
  Future<Result<AdminEventResolution>> unIgnoreSource(int recordId) => _invoke(
    operation: 'unIgnoreSource',
    body: {'operation': 'unIgnoreSource', 'external_event_record_id': recordId},
    parse: adminEventResolutionFromWire,
  );

  @override
  Future<Result<AdminSubmissionAsset>> addAsset(
    int submissionId,
    SubmissionAsset asset,
  ) {
    return _invoke(
      operation: 'addAsset',
      body: <String, dynamic>{
        'operation': 'addAsset',
        'submission_id': submissionId,
        'asset': asset.toDto().toMap(),
      },
      parse: _assetFromEnvelope,
    );
  }

  @override
  Future<Result<AdminSubmissionAsset>> associateStagedAsset(
    int submissionId,
    SubmissionAsset asset,
  ) => _invoke(
    operation: 'associateStagedAsset',
    body: {
      'operation': 'associateStagedAsset',
      'submission_id': submissionId,
      'asset': asset.toDto().toMap(),
    },
    parse: (value) {
      final envelope = _object(value, 'staged association response');
      if (envelope['outcome'] != 'created' &&
          envelope['outcome'] != 'replayed') {
        throw const FormatException('association outcome is invalid');
      }
      final confirmed = adminSubmissionAssetFromWire(envelope['asset']);
      // The server stores its own copy, so nothing here equals the receipt.
      final uri = Uri.tryParse(confirmed.url);
      if (confirmed.id <= 0 ||
          uri == null ||
          uri.scheme != 'https' ||
          uri.host != 'res.cloudinary.com' ||
          !uri.path.contains('/image/upload/') ||
          confirmed.width <= 0 ||
          confirmed.height <= 0) {
        throw const FormatException('association asset is invalid');
      }
      try {
        _logger.log(
          AdminStagedAssetAssociated(
            replayed: envelope['outcome'] == 'replayed',
          ),
        );
      } on Object catch (_) {
        // Diagnostic failure cannot revoke a validated association receipt.
      }
      return confirmed;
    },
  );

  @override
  Future<Result<void>> deleteAsset(int submissionId, int assetId) {
    return _invoke<void>(
      operation: 'deleteAsset',
      body: <String, dynamic>{
        'operation': 'deleteAsset',
        'submission_id': submissionId,
        'asset_id': assetId,
      },
      parse: _deleteAssetFromEnvelope,
    );
  }

  Future<Result<T>> _invoke<T>({
    required String operation,
    required Map<String, dynamic> body,
    required T Function(Object? data) parse,
  }) async {
    Result<T> refused(Exception cause) => Result.error(
      operation == 'update' ? AdminUpdateNotDispatched(cause) : cause,
    );
    final gate = _dispatchAuthority;
    final authority = gate.currentDispatchAuthority;
    if (authority == null) return refused(_unauthorized());
    // Shares any SDK refresh. The Auth boundary owns preparation diagnostics.
    final prepared = await gate.prepareDispatchCredential();
    if (prepared case Error<void>(:final error)) return refused(error);
    // Final checks, capture and invocation entry share one synchronous span.
    // Functions Client merges request headers before its first async gap, and
    // the SDK HTTP wrapper only fills an absent Authorization header.
    final token = gate.admitDispatch(authority);
    if (token == null) return refused(_unauthorized());
    try {
      final response = await _supabaseClient.functions.invoke(
        _functionName,
        headers: {'Authorization': 'Bearer $token'},
        body: body,
      );
      return Result.success(parse(response.data));
    } on FunctionsFetchException catch (error, stackTrace) {
      final transportError = recoverSupabaseFunctionsFetchError(error);
      _logFailure(operation, transportError, stackTrace);
      return Result.error(transportError);
    } on FunctionException catch (error, stackTrace) {
      final normalized = _normalizeFunctionException(error);
      if (normalized.statusCode == 403 && normalized.code == 'ADMIN_REQUIRED') {
        gate.reportAdminDenied(authority, token);
      }
      _logFailure(operation, normalized, stackTrace);
      return Result.error(normalized);
    } on Exception catch (error, stackTrace) {
      _logFailure(operation, error, stackTrace);
      return Result.error(error);
    }
  }

  void _logFailure(String operation, Exception error, StackTrace stackTrace) {
    _logger.log(
      AdminBackendRequestFailed(
        operation: operation,
        outcome:
            operation == 'associateStagedAsset' &&
                error is AdminContentSubmissionApiException &&
                const {
                  (400, 'INVALID_JSON'),
                  (400, 'VALIDATION_ERROR'),
                  (401, 'UNAUTHORIZED'),
                  (403, 'ADMIN_REQUIRED'),
                  (404, 'NOT_FOUND'),
                  (405, 'METHOD_NOT_ALLOWED'),
                  (409, 'INVALID_STATUS_TRANSITION'),
                  (409, 'ASSET_LIMIT_REACHED'),
                  (409, 'ASSET_METADATA_CONFLICT'),
                  (409, 'ASSET_UNAVAILABLE'),
                  (413, 'REQUEST_TOO_LARGE'),
                }.contains((error.statusCode, error.code))
            ? AssociationOutcome.rejected
            : AssociationOutcome.unconfirmed,
        statusCode: error is AdminContentSubmissionApiException
            ? error.statusCode
            : null,
      ),
      error: error,
      stackTrace: stackTrace,
    );
  }
}

/// Local refusal before dispatch; carries no credential or session detail.
AdminContentSubmissionApiException _unauthorized() =>
    const AdminContentSubmissionApiException(
      statusCode: 401,
      code: 'ADMIN_SESSION_UNAVAILABLE',
      message: 'Sessione amministratore non disponibile.',
    );

AdminContentSubmissionApiException _normalizeFunctionException(
  FunctionException exception,
) {
  final details = exception.details;
  final mapDetails = details is Map ? details : null;
  final code = _nonEmptyString(mapDetails?['code']);
  final message =
      _nonEmptyString(mapDetails?['message']) ??
      (details is String ? _nonEmptyString(details) : null) ??
      _nonEmptyString(exception.reasonPhrase) ??
      'Admin content submission request failed.';

  return AdminContentSubmissionApiException(
    statusCode: exception.status,
    code: code,
    message: message,
  );
}

String? _nonEmptyString(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  return null;
}

List<AdminSubmission> _listFromEnvelope(Object? value) {
  final envelope = _object(value, 'list response');
  final submissions = envelope['submissions'];
  if (submissions is! List) {
    throw const FormatException('submissions is invalid');
  }
  return submissions.map(adminSubmissionFromWire).toList(growable: false);
}

AdminSubmission _submissionFromEnvelope(Object? value) {
  final envelope = _object(value, 'submission response');
  return adminSubmissionFromWire(envelope['submission']);
}

AdminSubmissionAsset _assetFromEnvelope(Object? value) {
  final envelope = _object(value, 'add asset response');
  return adminSubmissionAssetFromWire(envelope['asset']);
}

void _deleteAssetFromEnvelope(Object? value) {
  final envelope = _object(value, 'delete asset response');
  if (envelope['ok'] != true) {
    throw const FormatException('ok is invalid');
  }
}

/// Requires the reject-only success contract of the changeStatus operation.
AdminEventResolution _rejectFromEnvelope(Object? value) {
  final envelope = _object(value, 'changeStatus response');
  if (envelope['ok'] != true) {
    throw const FormatException('ok is invalid');
  }
  if (adminSubmissionStatusFromWire(envelope['status']) !=
      AdminSubmissionStatus.rejected) {
    throw const FormatException('status does not match request');
  }
  final pending = envelope['pending_submission_id'];
  if (pending != null && (pending is! int || pending <= 0)) {
    throw const FormatException('pending_submission_id is invalid');
  }
  return AdminEventResolution(outcome: 'rejected', pendingId: pending as int?);
}

AdminSubmissionPromotion _promotionFromEnvelope(Object? value) {
  final envelope = _object(value, 'promotion response');
  return adminSubmissionPromotionFromWire(envelope['promotion']);
}

Map<String, dynamic> _object(Object? value, String path) {
  if (value is! Map) {
    throw FormatException('$path must be an object');
  }

  final object = <String, dynamic>{};
  for (final MapEntry(:key, :value) in value.entries) {
    if (key is! String) {
      throw FormatException('$path has a non-string key');
    }
    object[key] = value;
  }
  return object;
}

Map<String, dynamic> _sourceAcknowledgement(bool? acknowledge, String? hash) =>
    {'acknowledge_current_source': ?acknowledge, 'expected_source_hash': ?hash};

AdminSubmissionCreateResult _createFromEnvelope(Object? value) {
  final envelope = _object(value, 'create response');
  final outcome = envelope['outcome'];
  if (outcome != 'created' && outcome != 'replayed') {
    throw const FormatException('create outcome is invalid');
  }
  return AdminSubmissionCreateResult(
    submission: adminSubmissionFromWire(envelope['submission']),
    replayed: outcome == 'replayed',
  );
}
