import 'dart:async' show Completer, TimeoutException;
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/data/repositories/admin_content_submission_repository_impl.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/models/admin_external_event.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/admin_editor_session_harness.dart';
import '../../support/admin_moderation_error_cases.dart';
import '../../support/application_reporting_harness.dart';
import '../../support/command_test_support.dart';
import '../../support/fake_admin_dispatch_authority.dart';
import '../../support/fake_repositories.dart';
import '../../support/mock_gotrue_client.dart';
import '../../support/mock_logger.dart';
import '../../support/recording_supabase_functions_http_client.dart';

const _copyUrl =
    'https://res.cloudinary.com/demo/image/upload/v2/submissions/copy.webp';

void main() {
  const clientSubmissionId = '12345678-1234-4234-8234-123456789abc';
  const exactToken = '2026-08-22T11:00:00.123456+00:00';
  final submission = <String, dynamic>{
    'id': 7,
    'city': 'Isernia',
    'name': 'Palazzo storico',
    'description': null,
    'description_delta': null,
    'start_date': null,
    'end_date': null,
    'category': 'history',
    'status': 'pending',
    'created_at': '2026-08-22T10:00:00Z',
    'modified_at': '2026-08-22T11:00:00Z',
    'assets': <Object?>[],
  };

  late RecordingSupabaseFunctionsHttpClient httpClient;
  late MockLogger logger;
  late SupabaseClient client;
  late AdminContentSubmissionRepositoryImpl repository;
  late FakeAdminDispatchAuthority dispatch;

  setUp(() {
    dispatch = FakeAdminDispatchAuthority();
    httpClient = RecordingSupabaseFunctionsHttpClient();
    logger = MockLogger();
    client = SupabaseClient(
      'https://test-project.supabase.co',
      'test-publishable-key',
      httpClient: httpClient,
      accessToken: () async => 'test-staff-access-token',
    );
    repository = AdminContentSubmissionRepositoryImpl(
      logger: logger,
      supabaseClient: client,
      dispatchAuthority: dispatch,
    );
  });

  tearDown(() => client.dispose());

  group('privileged dispatch boundary', () {
    const admitted = 'admitted-interval-token';

    setUp(() => dispatch.token = admitted);

    for (final retireDuringRefresh in [false, true]) {
      test('first Update with held malformed GoTrue refresh '
          '(retire=$retireDuringRefresh)', () async {
        addTearDown(installCommandTestReporting(logger));
        const account = AdminEditorSessionHarness.accountA;
        final local = AdminEditorSessionHarness();
        final user = makeAuthUser(id: account, isAdmin: true);
        final fresh = makeAuthSession(user);
        final refreshEntered = Completer<void>();
        final refresh = Completer<http.Response>();
        final authClient = GoTrueClient(
          autoRefreshToken: false,
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/token')) {
              refreshEntered.complete();
              return await refresh.future;
            }
            return http.Response(jsonEncode(user.toJson()), 200);
          }),
        );
        addTearDown(authClient.dispose);
        await authClient.setInitialSession(jsonEncode(fresh.toJson()));
        final auth = AdminAuthViewModel(
          authClient: authClient,
          admission: SupabaseAuthAdmission(),
          logger: logger,
        );
        addTearDown(auth.dispose);
        expect(auth.requestVerification(), isTrue);
        await pumpEventQueue();
        expect(auth.authority, isNotNull);
        final editor = AdminSubmissionEditorViewModel(
          repository: AdminContentSubmissionRepositoryImpl(
            logger: logger,
            supabaseClient: client,
            dispatchAuthority: auth,
          ),
          contentSubmissionRepository: FakeContentSubmissionRepository(),
          editorSession: local.session,
          auth: auth,
        );
        addTearDown(editor.dispose);
        Future<void> untilSettled(bool Function() running) async {
          final settled = Completer<void>();
          void onChanged() {
            if (!running() && !settled.isCompleted) settled.complete();
          }

          editor.addListener(onChanged);
          onChanged();
          try {
            await settled.future.timeout(const Duration(seconds: 5));
          } finally {
            editor.removeListener(onChanged);
          }
        }

        expect(
          editor.activate(accountId: account, submissionId: 7),
          isA<Success<void>>(),
        );
        httpClient.queueJson({
          'submission': {...submission, 'modified_at': exactToken},
        });
        expect(editor.requestLoad(activation: editor.activation), isTrue);
        await untilSettled(() => editor.loading);
        expect(editor.hasLoadedDetail, isTrue);
        expect(httpClient.requests, hasLength(1));

        final expired = fresh.copyWith(
          accessToken: makeAccessToken(
            subject: account,
            sessionId: authSessionIdOf(fresh.accessToken),
            expiresAt: 1,
          ),
          refreshToken: 'held-refresh',
        );
        await authClient.setInitialSession(jsonEncode(expired.toJson()));
        editor.setName('Captured A', activation: editor.activation);
        expect(editor.requestSave(activation: editor.activation), isTrue);
        await refreshEntered.future;
        final captured = local.session.state!.fieldWriteIntent!;
        expect(captured.snapshot.name, 'Captured A');
        editor.setName('Newer B', activation: editor.activation);
        if (retireDuringRefresh) {
          await authClient.setInitialSession(
            jsonEncode(makeAuthSession(user).toJson()),
          );
          await pumpEventQueue();
          expect(editor.activation, isNull);
        }
        refresh.complete(http.Response('[]', 200));
        await untilSettled(() => editor.isSaveRunning);
        expect(
          httpClient.requests,
          hasLength(1),
          reason: 'Only initial detail entered the endpoint',
        );
        if (retireDuringRefresh) {
          expect(local.session.state, isNull);
          return;
        }
        expect(editor.savePhase, AdminSavePhase.failed);
        expect(editor.recoveryState, AdminEditorRecoveryState.retryable);
        expect(
          editor.saveSnapshot.data,
          isA<Error<void>>().having(
            (result) => result.error,
            'error',
            isA<AdminUpdateNotDispatched>().having(
              (error) => error.cause,
              'cause',
              isA<FormatException>(),
            ),
          ),
        );
        expect(local.session.state!.fieldWriteIntent, isNull);
        expect(local.session.state!.current.name, 'Newer B');
        expect(editor.name, 'Newer B');
        expect(editor.canRequestSave, isFalse);
        expect(editor.canRequestSaveReadBack, isFalse);
        await authClient.setInitialSession(jsonEncode(fresh.toJson()));
        httpClient.queueJson({
          'submission': {...submission, 'modified_at': exactToken},
        });
        expect(editor.requestLoad(activation: editor.activation), isTrue);
        await untilSettled(() => editor.loading);
        expect(editor.name, 'Newer B');
        expect(editor.recoveryObservation, isNull);
        expect(editor.canRequestSave, isTrue);
        final updatedDetail = {
          ...submission,
          'name': 'Newer B',
          'modified_at': '2026-08-22T11:00:01.123456+00:00',
        };
        httpClient
          ..queueJson({'submission': updatedDetail})
          ..queueJson({'submission': updatedDetail});
        expect(editor.requestSave(activation: editor.activation), isTrue);
        await untilSettled(() => editor.isSaveRunning);
        expect(editor.savePhase, AdminSavePhase.completed);
        expect(httpClient.requests, hasLength(4));
        final updated = httpClient.requests[2].body! as Map;
        expect(updated['operation'], 'update');
        expect(updated['expected_modified_at'], exactToken);
        expect((updated['input'] as Map)['name'], 'Newer B');
      });
    }

    for (final refusal in ['no interval', 'no usable credential']) {
      test('Update proves pre-invocation refusal: $refusal', () async {
        if (refusal == 'no interval') {
          dispatch.authority = null;
        } else {
          dispatch.token = null;
        }
        final result = await repository.update(
          7,
          AdminSubmissionInput(
            city: 'Isernia',
            name: 'Updated',
            category: ContentCategory.history,
          ),
          expectedModifiedAt: exactToken,
        );
        expect(
          result,
          isA<Error<AdminSubmission>>().having(
            (value) => value.error,
            'error',
            isA<AdminUpdateNotDispatched>(),
          ),
        );
        expect(httpClient.requests, isEmpty);
      });
    }

    test('binds the admitted credential instead of the SDK default', () async {
      httpClient.queueJson({'submissions': <Object?>[]});
      final result = await repository.list();
      expect(result, isA<Success<List<AdminSubmission>>>());
      expect(
        httpClient.requests.single.headers['authorization'],
        'Bearer $admitted',
      );
    });

    test('negative control: without request binding the SDK substitutes '
        'its own current credential', () async {
      httpClient.queueJson({'submissions': <Object?>[]});
      await client.functions.invoke('admin-content-submissions', body: {});
      expect(
        httpClient.requests.single.headers['authorization'],
        'Bearer test-staff-access-token',
      );
    });

    test('no established authority admits zero invocations', () async {
      dispatch.authority = null;
      final result = await repository.list();
      expect(result, isA<Error<List<AdminSubmission>>>());
      expect(httpClient.requests, isEmpty);
      expect(dispatch.prepareCalls, 0);
    });

    test(
      'revocation during held preparation admits zero invocations',
      () async {
        final held = Completer<void>();
        dispatch.onPrepare = () => held.future;
        final pending = repository.list();
        await pumpEventQueue();
        dispatch.authority = Object(); // successor interval
        held.complete();
        final result = await pending;
        expect(result, isA<Error<List<AdminSubmission>>>());
        expect(httpClient.requests, isEmpty);
        expect('$result', isNot(contains(admitted)));
      },
    );

    test('unusable credentials fail safely before dispatch', () async {
      dispatch.onPrepare = () async =>
          throw const AuthApiException('refresh failed', statusCode: '400');
      final result = await repository.getById(7);
      expect(result, isA<Error<AdminSubmission>>());
      expect(httpClient.requests, isEmpty);
    });

    test('revocation after invocation but before transmission keeps the '
        'original credential', () async {
      // The SDK HTTP wrapper awaits its own token lookup after entry: revoke
      // there, and offer a successor credential it must not substitute.
      final racing = SupabaseClient(
        'https://test-project.supabase.co',
        'test-publishable-key',
        httpClient: httpClient,
        accessToken: () async {
          dispatch.authority = Object();
          return 'successor-token';
        },
      );
      addTearDown(racing.dispose);
      repository = AdminContentSubmissionRepositoryImpl(
        logger: logger,
        supabaseClient: racing,
        dispatchAuthority: dispatch,
      );
      httpClient.queueJson({'submissions': <Object?>[]});
      await repository.list();
      expect(
        httpClient.requests.single.headers['authorization'],
        'Bearer $admitted',
      );
    });

    test('revocation before a later phase admits no new invocation', () async {
      httpClient.queueJson({'submissions': <Object?>[]});
      await repository.list();
      dispatch.authority = null; // revoked between phases
      final later = await repository.getById(7);
      expect(later, isA<Error<AdminSubmission>>());
      expect(httpClient.requests, hasLength(1));
    });

    test('403 ADMIN_REQUIRED reports correlated denial evidence', () async {
      final interval = dispatch.authority!;
      httpClient.queueJson({
        'code': 'ADMIN_REQUIRED',
        'message': 'Administrator access is required.',
      }, status: 403);
      final result = await repository.list();
      expect(result, isA<Error<List<AdminSubmission>>>());
      expect(dispatch.denials, hasLength(1));
      expect(dispatch.denials.single.authority, same(interval));
      expect(dispatch.denials.single.token, admitted);
    });

    test(
      'denial reaches its authority even when failure logging throws',
      () async {
        final interval = dispatch.authority!;
        httpClient.queueJson({
          'code': 'ADMIN_REQUIRED',
          'message': 'Administrator access is required.',
        }, status: 403);
        final failure = StateError('logging failed');
        logger.onLogRecorded = (_) => throw failure;
        await expectLater(repository.list(), throwsA(same(failure)));
        expect(dispatch.denials, hasLength(1));
        expect(dispatch.denials.single.authority, same(interval));
        expect(dispatch.denials.single.token, admitted);
      },
    );

    for (final (status, code) in [
      (403, 'FORBIDDEN'),
      (401, 'UNAUTHORIZED'),
      (500, 'INTERNAL_ERROR'),
      (409, 'ADMIN_REQUIRED'),
    ]) {
      test('$status $code is not denial evidence', () async {
        httpClient.queueJson({'code': code, 'message': 'x'}, status: status);
        await repository.list();
        expect(dispatch.denials, isEmpty);
      });
    }

    test('transport failure is not denial evidence', () async {
      httpClient.error = const SocketException('offline');
      await repository.list();
      expect(dispatch.denials, isEmpty);
    });

    test('diagnostics carry no credential', () async {
      httpClient.queueJson({
        'code': 'ADMIN_REQUIRED',
        'message': 'Administrator access is required.',
      }, status: 403);
      await repository.list();
      for (final call in logger.calls) {
        expect('${call.event} ${call.error}', isNot(contains(admitted)));
      }
    });
  });

  for (final replayed in [false, true]) {
    for (final failure in [
      Exception('logger failed'),
      StateError('logger failed'),
    ]) {
      test(
        'association replay=$replayed survives logger ${failure.runtimeType}',
        () async {
          const asset = SubmissionAsset(
            secureUrl: 'https://example.com/a.jpg',
            width: 100,
            height: 90,
          );
          httpClient.queueJson({
            'outcome': replayed ? 'replayed' : 'created',
            'asset': {'id': 9, 'url': _copyUrl, 'width': 80, 'height': 72},
          });
          logger.onLogRecorded = (event) {
            if (event is AdminStagedAssetAssociated) {
              if (failure is Exception) throw failure;
              if (failure is StateError) throw failure;
            }
          };
          final result = await repository.associateStagedAsset(7, asset);
          final receipt = (result as Success<AdminSubmissionAsset>).value;
          expect(
            (receipt.id, receipt.url, receipt.width, receipt.height),
            (9, _copyUrl, 80, 72),
          );
          expect(httpClient.requests, hasLength(1));
          expect(logger.eventsOfType<AdminBackendRequestFailed>(), isEmpty);
          expect(
            logger.eventsOfType<AdminStagedAssetAssociated>(),
            hasLength(1),
          );
        },
      );
    }
  }

  for (final rejection in [
    (400, 'VALIDATION_ERROR', true),
    (422, 'ADMIN_PROFILE_INCOMPLETE', true),
    (422, 'START_DATE_REQUIRED', false),
    (409, 'SUBMISSION_CHANGED', false),
    (409, 'INVALID_STATUS_TRANSITION', false),
    (404, 'NOT_FOUND', false),
    (500, 'DATABASE_ERROR', false),
    (409, 'UNKNOWN_SERVER_ERROR', false),
  ]) {
    test('field-write error normalization preserves ${rejection.$2}', () async {
      httpClient.queueJson({
        'code': rejection.$2,
        'message': 'Controlled endpoint response',
      }, status: rejection.$1);
      final input = AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Isernia',
        name: 'Palazzo',
      );
      final Result<dynamic> result = rejection.$3
          ? await repository.create(
              input,
              clientSubmissionId: clientSubmissionId,
            )
          : await repository.update(7, input, expectedModifiedAt: exactToken);
      final error = (result as Error).error;
      expect(error, isA<AdminContentSubmissionApiException>());
      expect((error as AdminContentSubmissionApiException).code, rejection.$2);
      expect(error.statusCode, rejection.$1);
      expect(httpClient.requests, hasLength(1));
    });
  }

  test(
    'preview tokens survive Edge JSON to Apply request byte for byte',
    () async {
      const submissionToken = '2026-10-02 10:30:00.123456+02';
      const eventToken = '2026-10-02T08:30:00.000001Z';
      httpClient.queueJson({
        'preview': {
          'target_event_id': 42,
          'submission_version_token': submissionToken,
          'event_version_token': eventToken,
          'groups': <Object?>[],
        },
      });
      final preview = (await repository.mergePreview(7, 42)).getOrNull()!;
      httpClient.queueJson({
        'resolution': {
          'outcome': 'applied',
          'target_event_id': 42,
          'pending_submission_id': 8,
        },
      });
      final result = (await repository.apply(7, preview)).getOrNull()!;
      expect(result.pendingId, 8);
      expect(httpClient.requests.last.body, {
        'operation': 'apply',
        'submission_id': 7,
        'target_event_id': 42,
        'submission_version_token': submissionToken,
        'event_version_token': eventToken,
      });
      expect(result, isA<AdminEventResolution>());
    },
  );

  test(
    'candidate discovery keeps canonical targets separate from warnings',
    () async {
      httpClient.queueJson({
        'candidates': {
          'events': [
            {'id': 42, 'name': 'Event', 'city': null},
          ],
          'pending_warnings': [
            {'id': 8, 'name': 'Pending', 'city': 'Termoli'},
          ],
        },
      });
      final matches = (await repository.eventCandidates(
        7,
        searchName: 'festa',
      )).getOrNull()!;
      expect(matches.events.single.id, 42);
      expect(matches.events.single.city, isNull);
      expect(matches.pendingWarnings.single.id, 8);
      expect(httpClient.requests.single.body, {
        'operation': 'eventCandidates',
        'submission_id': 7,
        'search_name': 'festa',
      });
    },
  );

  for (final (code, status, _) in adminModerationErrorCases) {
    test('preserves $code API status/message on resolution failure', () async {
      httpClient.queueJson({
        'code': code,
        'message': 'Original backend message',
      }, status: status);
      final result = await repository.link(7, 42);
      final error =
          (result as Error<AdminEventResolution>).error
              as AdminContentSubmissionApiException;
      expect(error.statusCode, status);
      expect(error.code, code);
      expect(error.message, 'Original backend message');
    });
  }

  test(
    'already linked source stays API error and never parses promotion success',
    () async {
      httpClient.queueJson({
        'code': 'PROMOTION_SOURCE_ALREADY_LINKED',
        'message': 'Use Link or Apply',
        'promotion': {'target_type': 'wrong', 'entity_id': -1},
      }, status: 409);
      final result = await repository.promote(7, AdminPromotionTarget.event);
      expect(result, isA<Error<AdminSubmissionPromotion>>());
      final error =
          (result as Error<AdminSubmissionPromotion>).error
              as AdminContentSubmissionApiException;
      expect(error.code, 'PROMOTION_SOURCE_ALREADY_LINKED');
      expect(error.statusCode, 409);
      expect(error.message, 'Use Link or Apply');
      expect(error, isNot(isA<FormatException>()));
    },
  );

  test(
    'source options preserve displayed hash across all resolution envelopes',
    () async {
      final hash = 'abcdef0123456789' * 4;
      httpClient.queueJson({
        'ok': true,
        'status': 'rejected',
        'pending_submission_id': 9,
      });
      final rejected = (await repository.reject(
        7,
        ignoreSource: true,
        acknowledgeCurrentSource: true,
        expectedSourceHash: hash,
      )).getOrNull()!;
      expect(rejected.outcome, 'rejected');
      expect(rejected.pendingId, 9);
      expect(httpClient.requests.last.body, {
        'operation': 'changeStatus',
        'submission_id': 7,
        'status': 'rejected',
        'ignore_source': true,
        'acknowledge_current_source': true,
        'expected_source_hash': hash,
      });
      httpClient.queueJson({
        'promotion': {'target_type': 'event', 'entity_id': 42},
      });
      await repository.promote(
        7,
        AdminPromotionTarget.event,
        acknowledgeCurrentSource: true,
        expectedSourceHash: hash,
      );
      expect(httpClient.requests.last.body, {
        'operation': 'promote',
        'submission_id': 7,
        'target': 'event',
        'acknowledge_current_source': true,
        'expected_source_hash': hash,
      });
      httpClient.queueJson({
        'resolution': {
          'outcome': 'linked',
          'target_event_id': 42,
          'pending_submission_id': 10,
        },
      });
      await repository.link(
        7,
        42,
        acknowledgeCurrentSource: true,
        expectedSourceHash: hash,
      );
      expect(httpClient.requests.last.body, {
        'operation': 'link',
        'submission_id': 7,
        'target_event_id': 42,
        'acknowledge_current_source': true,
        'expected_source_hash': hash,
      });
      httpClient.queueJson({
        'resolution': {
          'outcome': 'already_resolved',
          'target_event_id': 42,
          'pending_submission_id': null,
        },
      });
      final applied = (await repository.apply(
        7,
        AdminEventMergePreview(
          targetEventId: 42,
          submissionVersionToken: 'raw s',
          eventVersionToken: 'raw e',
          groups: [],
        ),
        acknowledgeCurrentSource: true,
        expectedSourceHash: hash,
      )).getOrNull()!;
      expect(applied.outcome, 'already_resolved');
      expect(httpClient.requests.last.body, {
        'operation': 'apply',
        'submission_id': 7,
        'target_event_id': 42,
        'submission_version_token': 'raw s',
        'event_version_token': 'raw e',
        'acknowledge_current_source': true,
        'expected_source_hash': hash,
      });
      for (final request in httpClient.requests) {
        expect(request.body! as Map, isNot(contains('handled_by')));
        expect(
          request.headers['authorization'],
          'Bearer test-staff-access-token',
        );
      }
    },
  );

  test(
    'ignored sources and un-ignore are authenticated minimal operations',
    () async {
      httpClient.queueJson({
        'sources': [
          {
            'id': 12,
            'name': 'Ignored',
            'provider': 'eventimolise',
            'external_id': 'a',
            'occurrence_key': null,
            'ignored_at': '2026-10-02T10:00:00Z',
            'event_id': null,
          },
        ],
      });
      final sources = (await repository.listIgnoredSources()).getOrNull()!;
      expect(sources.single.externalId, 'a');
      expect(sources.single.eventId, isNull);
      expect(httpClient.requests.last.body, {
        'operation': 'listIgnoredSources',
      });
      httpClient.queueJson({
        'outcome': 'unignored',
        'pending_submission_id': 8,
      });
      final result = (await repository.unIgnoreSource(12)).getOrNull()!;
      expect(result.outcome, 'unignored');
      expect(result.pendingId, 8);
      expect(httpClient.requests.last.body, {
        'operation': 'unIgnoreSource',
        'external_event_record_id': 12,
      });
      httpClient.queueJson({
        'code': 'FORBIDDEN',
        'message': 'Admin only',
      }, status: 403);
      final denied = await repository.unIgnoreSource(12);
      expect(
        (denied as Error<AdminEventResolution>).error,
        isA<AdminContentSubmissionApiException>(),
      );
      expect(
        httpClient.requests.last.headers['authorization'],
        'Bearer test-staff-access-token',
      );
    },
  );

  group('successful Function operations', () {
    test(
      'list sends the exact request and maps submissions without logging',
      () async {
        httpClient.queueJson(<String, dynamic>{
          'submissions': <Object?>[submission],
        });

        final result = await repository.list();

        expect(result, isA<Success<List<AdminSubmission>>>());
        expect((result as Success<List<AdminSubmission>>).value.single.id, 7);
        expect(httpClient.requests, hasLength(1));
        final request = httpClient.requests.single;
        expect(request.method, 'POST');
        expect(request.url.path, '/functions/v1/admin-content-submissions');
        expect(
          request.headers['authorization'],
          'Bearer test-staff-access-token',
        );
        expect(request.headers['apikey'], 'test-publishable-key');
        expect(request.headers['content-type'], contains('application/json'));
        expect(request.body, <String, dynamic>{'operation': 'list'});
        expect(logger.eventsOfType<AdminBackendRequestFailed>(), isEmpty);
      },
    );

    test('getById maps read-only assets in one request', () async {
      httpClient.queueJson(<String, dynamic>{
        'submission': <String, dynamic>{
          ...submission,
          'assets': <Object?>[
            <String, dynamic>{
              'id': 5,
              'url': 'https://example.com/image.jpg',
              'width': 1200,
              'height': 800,
            },
          ],
        },
      });

      final result = await repository.getById(7);

      expect((result as Success<AdminSubmission>).value.assets.single.id, 5);
      expect(httpClient.requests.single.body, <String, dynamic>{
        'operation': 'getById',
        'submission_id': 7,
      });
      expect(httpClient.requests, hasLength(1));
    });

    test('writes reject missing or invalid identity before HTTP', () async {
      final input = AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Isernia',
        name: 'Palazzo',
      );
      expect(
        await repository.create(input),
        isA<Error<AdminSubmissionCreateResult>>(),
      );
      expect(
        await repository.create(input, clientSubmissionId: 'not-a-uuid'),
        isA<Error<AdminSubmissionCreateResult>>(),
      );
      expect(await repository.update(7, input), isA<Error<AdminSubmission>>());
      expect(
        await repository.update(7, input, expectedModifiedAt: 'today'),
        isA<Error<AdminSubmission>>(),
      );
      expect(httpClient.requests, isEmpty);
    });

    test(
      'the fake Create refuses the identities the repository refuses',
      () async {
        final input = AdminSubmissionInput(
          category: ContentCategory.history,
          city: 'Isernia',
          name: 'Palazzo',
        );
        final fake = FakeAdminContentSubmissionRepository(
          createResult: Result.success(sampleAdminSubmission()),
        );
        for (final (id, refused) in [
          (null, true),
          ('', true),
          ('not-a-uuid', true),
          ('12345678-1234-1234-8234-123456789abc', true),
          ('12345678-1234-4234-7234-123456789abc', true),
          (clientSubmissionId.toUpperCase(), true),
          (' $clientSubmissionId', true),
          (clientSubmissionId, false),
        ]) {
          httpClient.queueJson({
            'outcome': 'created',
            'submission': submission,
          });
          final results = [
            await repository.create(input, clientSubmissionId: id),
            await fake.create(input, clientSubmissionId: id),
          ];
          for (final result in results) {
            expect(
              result,
              refused ? isA<Error<dynamic>>() : isA<Success<dynamic>>(),
              reason: '$id',
            );
            if (result case Error(:final error)) {
              expect(
                error,
                isA<FormatException>().having(
                  (e) => e.message,
                  'message',
                  'clientSubmissionId must be a UUID-v4',
                ),
              );
            }
          }
        }
        expect(httpClient.requests, hasLength(1));
        expect(fake.createClientSubmissionIds, [clientSubmissionId]);
      },
    );

    test(
      'Create replay retains current moderated detail, assets and raw token',
      () async {
        httpClient.queueJson({
          'outcome': 'replayed',
          'submission': {
            ...submission,
            'status': 'accepted',
            'modified_at': exactToken,
            'assets': [
              {
                'id': 9,
                'url': 'https://example.com/a.jpg',
                'width': 100,
                'height': 90,
              },
            ],
          },
        });
        final result = await repository.create(
          AdminSubmissionInput(
            category: ContentCategory.history,
            city: 'Isernia',
            name: 'different retry',
          ),
          clientSubmissionId: clientSubmissionId,
        );
        final confirmed =
            (result as Success<AdminSubmissionCreateResult>).value;
        expect(confirmed.replayed, isTrue);
        expect(confirmed.submission.name, 'Palazzo storico');
        expect(confirmed.submission.status.name, 'accepted');
        expect(confirmed.submission.assets.single.id, 9);
        expect(confirmed.submission.modifiedAtToken, exactToken);
        expect(
          (httpClient.requests.single.body! as Map)['client_submission_id'],
          clientSubmissionId,
        );
      },
    );

    test(
      'Create rejects unknown replay outcome rather than assuming success',
      () async {
        httpClient.queueJson({'outcome': 'unknown', 'submission': submission});
        expect(
          await repository.create(
            AdminSubmissionInput(
              category: ContentCategory.history,
              city: 'Isernia',
              name: 'Palazzo',
            ),
            clientSubmissionId: clientSubmissionId,
          ),
          isA<Error<AdminSubmissionCreateResult>>(),
        );
      },
    );

    test(
      'stale Update and receipt metadata conflict retain typed API codes',
      () async {
        httpClient.queueJson({
          'code': 'SUBMISSION_CHANGED',
          'message': 'Changed',
        }, status: 409);
        final stale = await repository.update(
          7,
          AdminSubmissionInput(
            category: ContentCategory.history,
            city: 'Isernia',
            name: 'Palazzo',
          ),
          expectedModifiedAt: exactToken,
        );
        expect(
          ((stale as Error).error as AdminContentSubmissionApiException).code,
          'SUBMISSION_CHANGED',
        );
        expect(
          (httpClient.requests.single.body! as Map)['expected_modified_at'],
          exactToken,
        );
        httpClient.queueJson({
          'code': 'ASSET_METADATA_CONFLICT',
          'message': 'Conflict',
        }, status: 409);
        final conflict = await repository.associateStagedAsset(
          7,
          const SubmissionAsset(
            secureUrl: 'https://example.com/a.jpg',
            width: 100,
            height: 90,
          ),
        );
        expect(
          ((conflict as Error).error as AdminContentSubmissionApiException)
              .code,
          'ASSET_METADATA_CONFLICT',
        );
      },
    );

    test('staged association accepts the stored server copy', () async {
      const asset = SubmissionAsset(
        secureUrl: 'https://example.com/a.jpg',
        width: 100,
        height: 90,
      );
      for (final outcome in ['created', 'replayed']) {
        httpClient.queueJson({
          'outcome': outcome,
          'asset': {'id': 9, 'url': _copyUrl, 'width': 80, 'height': 72},
        });
        expect(
          (await repository.associateStagedAsset(7, asset)).getOrNull(),
          const AdminSubmissionAsset(
            id: 9,
            url: _copyUrl,
            width: 80,
            height: 72,
          ),
        );
      }
      expect(
        (httpClient.requests.first.body! as Map)['operation'],
        'associateStagedAsset',
      );
    });

    for (final replayed in [false, true]) {
      test(
        'staged association reports validated replay=$replayed once',
        () async {
          const asset = SubmissionAsset(
            secureUrl: 'https://example.com/a.jpg',
            width: 100,
            height: 90,
          );
          httpClient.queueJson({
            'outcome': replayed ? 'replayed' : 'created',
            'asset': {'id': 9, 'url': _copyUrl, 'width': 80, 'height': 72},
          });
          final result = await repository.associateStagedAsset(7, asset);
          expect(result.getOrNull()!.id, 9);
          expect(httpClient.requests, hasLength(1));
          expect(logger.calls, hasLength(1));
          final event = logger
              .eventsOfType<AdminStagedAssetAssociated>()
              .single;
          expect(event.replayed, replayed);
          expect(event.level, AppLogLevel.info);
          expect(event.data, {'outcome': replayed ? 'replayed' : 'confirmed'});
          expect(logger.eventsOfType<AdminBackendRequestFailed>(), isEmpty);
        },
      );
    }

    for (final failure in [
      (400, 'VALIDATION_ERROR', AssociationOutcome.rejected),
      (401, 'UNAUTHORIZED', AssociationOutcome.rejected),
      (403, 'ADMIN_REQUIRED', AssociationOutcome.rejected),
      (404, 'NOT_FOUND', AssociationOutcome.rejected),
      (409, 'INVALID_STATUS_TRANSITION', AssociationOutcome.rejected),
      (409, 'ASSET_LIMIT_REACHED', AssociationOutcome.rejected),
      (409, 'ASSET_METADATA_CONFLICT', AssociationOutcome.rejected),
      (409, 'ASSET_UNAVAILABLE', AssociationOutcome.rejected),
      (409, 'UNKNOWN_FAILURE', AssociationOutcome.unconfirmed),
      (503, 'ASSET_COPY_UNAVAILABLE', AssociationOutcome.unconfirmed),
      (500, 'ASSET_LIMIT_REACHED', AssociationOutcome.unconfirmed),
      (500, 'INTERNAL_ERROR', AssociationOutcome.unconfirmed),
    ]) {
      test(
        'staged association classifies ${failure.$1}/${failure.$2}',
        () async {
          httpClient.queueJson({
            'code': failure.$2,
            'message': 'private backend message',
          }, status: failure.$1);
          final result = await repository.associateStagedAsset(
            7,
            const SubmissionAsset(
              secureUrl: 'https://example.com/a.jpg',
              width: 100,
              height: 90,
            ),
          );
          final error =
              (result as Error).error as AdminContentSubmissionApiException;
          expect(
            (error.statusCode, error.code, error.message),
            (failure.$1, failure.$2, 'private backend message'),
          );
          expect(httpClient.requests, hasLength(1));
          expect(logger.calls, hasLength(1));
          final event = logger.eventsOfType<AdminBackendRequestFailed>().single;
          expect(event.outcome, failure.$3);
          expect(event.data, {
            'operation': 'associateStagedAsset',
            'outcome': failure.$3.name,
            'status_code': failure.$1,
          });
          expect(
            logger.firstCallOfType<AdminBackendRequestFailed>()!.error,
            same(error),
          );
          expect(logger.eventsOfType<AdminStagedAssetAssociated>(), isEmpty);
        },
      );
    }

    for (final malformed in [
      null,
      {'outcome': 'created'},
      {
        'outcome': 'unknown',
        'asset': {'id': 9, 'url': _copyUrl, 'width': 80, 'height': 72},
      },
      for (final invalid in <Map<String, Object>>[
        {'id': 0},
        {'width': 0},
        {'height': -1},
        {'url': 'https://example.com/a.jpg'},
        {'url': _copyUrl.replaceFirst('https', 'http')},
        {'url': _copyUrl.replaceFirst('image/upload', 'raw/upload')},
      ])
        {
          'outcome': 'created',
          'asset': {
            'id': 9,
            'url': _copyUrl,
            'width': 80,
            'height': 72,
            ...invalid,
          },
        },
    ]) {
      test(
        'staged malformed acknowledgement remains unconfirmed: $malformed',
        () async {
          httpClient.queueJson(malformed);
          final result = await repository.associateStagedAsset(
            7,
            const SubmissionAsset(
              secureUrl: 'https://example.com/a.jpg',
              width: 100,
              height: 90,
            ),
          );
          expect(result, isA<Error<AdminSubmissionAsset>>());
          expect(httpClient.requests, hasLength(1));
          expect(logger.calls, hasLength(1));
          expect(
            logger.eventsOfType<AdminBackendRequestFailed>().single.outcome,
            AssociationOutcome.unconfirmed,
          );
          expect(logger.eventsOfType<AdminStagedAssetAssociated>(), isEmpty);
        },
      );
    }

    for (final (scenario, cause) in [
      ('client', http.ClientException('private transport message')),
      ('socket', const SocketException('private transport message')),
      ('timeout', TimeoutException('private transport message')),
      ('rejected', null),
      ('invalid receipt', null),
    ]) {
      test(
        'T2 Admin association $scenario preserves reporting policy',
        () async {
          final reporting = ApplicationReportingHarness();
          await reporting.start();
          repository = AdminContentSubmissionRepositoryImpl(
            logger: reporting.logger,
            supabaseClient: client,
            dispatchAuthority: dispatch,
          );
          switch (scenario) {
            case 'client' || 'socket' || 'timeout':
              httpClient.error = cause;
            case 'rejected':
              httpClient.queueJson({
                'code': 'ASSET_LIMIT_REACHED',
                'message': 'PRIVATE_ADMIN_RESPONSE',
              }, status: 409);
            case 'invalid receipt':
              httpClient.queueJson({
                'outcome': 'created',
                'asset': {
                  'id': 9,
                  'url': 'https://example.com/a.jpg',
                  'width': 100,
                  'height': 90,
                },
              });
          }
          final result = await repository.associateStagedAsset(
            7,
            const SubmissionAsset(
              secureUrl: 'https://example.com/a.jpg',
              width: 100,
              height: 90,
            ),
          );
          final error = (result as Error<AdminSubmissionAsset>).error;
          expect(error, switch (scenario) {
            'client' || 'socket' || 'timeout' => same(cause),
            'rejected' => isA<AdminContentSubmissionApiException>(),
            _ => isA<FormatException>(),
          });
          expect(httpClient.requests, hasLength(1));
          await reporting
              .expectTerminal('admin_backend_request_failed', error, {
                'operation': 'associateStagedAsset',
                'outcome': scenario == 'rejected' ? 'rejected' : 'unconfirmed',
                if (scenario == 'rejected') 'status_code': 409,
              }, captures: cause == null);
          if (cause == null) {
            expect(
              await reporting.transport.serializedEnvelope(0),
              isNot(contains('PRIVATE_ADMIN_RESPONSE')),
            );
          }
          expect(
            reporting.talker.history.any(
              (entry) =>
                  entry.message?.contains('admin_staged_asset_associated') ??
                  false,
            ),
            isFalse,
          );
        },
      );
    }

    test('create sends only the twelve editor-owned fields', () async {
      httpClient.queueJson(<String, dynamic>{
        'outcome': 'created',
        'submission': submission,
      });
      final input = AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Isernia',
        name: 'Palazzo storico',
      );

      final result = await repository.create(
        input,
        clientSubmissionId: clientSubmissionId,
      );

      expect(result, isA<Success<AdminSubmissionCreateResult>>());
      final Map<String, dynamic> body;
      switch (httpClient.requests.single.body) {
        case final Map<String, dynamic> value:
          body = value;
        default:
          fail('Expected JSON object request body.');
      }
      expect(body['operation'], 'create');
      expect(
        (body['input'] as Map<String, dynamic>).keys,
        unorderedEquals(<String>[
          'category',
          'city',
          'name',
          'description',
          'description_delta',
          'all_day',
          'start_calendar_date',
          'end_calendar_date',
          'start_date',
          'end_date',
          'latitude',
          'longitude',
        ]),
      );
      expect(body['input'], isNot(contains('user_email')));
      expect(body['input'], isNot(contains('status')));
      expect(httpClient.requests, hasLength(1));
    });

    test('create and update include populated coordinates when set', () async {
      httpClient
        ..queueJson(<String, dynamic>{
          'outcome': 'created',
          'submission': submission,
        })
        ..queueJson(<String, dynamic>{
          'outcome': 'created',
          'submission': submission,
        });
      final input = AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Isernia',
        name: 'Palazzo storico',
        latitude: 41.5575078,
        longitude: 14.6485406,
      );

      await repository.create(input, clientSubmissionId: clientSubmissionId);
      await repository.update(7, input, expectedModifiedAt: exactToken);

      for (final request in httpClient.requests) {
        final body = request.body! as Map<String, dynamic>;
        final payload = body['input'] as Map<String, dynamic>;
        expect(payload['latitude'], 41.5575078);
        expect(payload['longitude'], 14.6485406);
      }
    });

    test('update maps its response without a follow-up request', () async {
      httpClient.queueJson(<String, dynamic>{
        'outcome': 'created',
        'submission': submission,
      });

      final result = await repository.update(
        7,
        AdminSubmissionInput(
          category: ContentCategory.history,
          city: 'Isernia',
          name: 'Palazzo aggiornato',
        ),
        expectedModifiedAt: exactToken,
      );

      expect((result as Success<AdminSubmission>).value.assets, isEmpty);
      expect(httpClient.requests.single.body, <String, dynamic>{
        'operation': 'update',
        'submission_id': 7,
        'expected_modified_at': exactToken,
        'input': <String, dynamic>{
          'category': 'history',
          'city': 'Isernia',
          'name': 'Palazzo aggiornato',
          'description': null,
          'description_delta': null,
          'all_day': false,
          'start_calendar_date': null,
          'end_calendar_date': null,
          'start_date': null,
          'end_date': null,
          'latitude': null,
          'longitude': null,
        },
      });
      expect(httpClient.requests, hasLength(1));
    });

    test('maps response coordinates from JSON numbers to doubles', () async {
      httpClient.queueJson(<String, dynamic>{
        'submission': <String, dynamic>{
          ...submission,
          'latitude': 41,
          'longitude': 14.5,
        },
      });

      final result = await repository.getById(7);

      expect((result as Success<AdminSubmission>).value.latitude, 41.0);
      expect(result.value.longitude, 14.5);
      expect(httpClient.requests, hasLength(1));
    });

    test('invalid response coordinate types fail once without retry', () async {
      httpClient.queueJson(<String, dynamic>{
        'submission': <String, dynamic>{...submission, 'latitude': '41'},
      });

      final result = await repository.getById(7);

      expect(result, isA<Error<AdminSubmission>>());
      expect(httpClient.requests, hasLength(1));
      final failedCalls = logger.calls
          .where((call) => call.event is AdminBackendRequestFailed)
          .toList();
      expect(failedCalls, hasLength(1));
      expect(failedCalls.single.error, isA<FormatException>());
    });

    test('reject sends the exact reject-only request body', () async {
      httpClient.queueJson(<String, dynamic>{'ok': true, 'status': 'rejected'});

      final result = await repository.reject(7);

      expect(result, isA<Success<void>>());
      expect(httpClient.requests.single.body, <String, dynamic>{
        'operation': 'changeStatus',
        'submission_id': 7,
        'status': 'rejected',
      });
    });

    test('promote sends the exact request and parses the promotion', () async {
      for (final target in AdminPromotionTarget.values) {
        final entityId = target == AdminPromotionTarget.place ? 42 : 43;
        httpClient.queueJson(<String, dynamic>{
          'promotion': <String, dynamic>{
            'target_type': target.name,
            'entity_id': entityId,
          },
        });

        final result = await repository.promote(7, target);

        expect(
          (result as Success<AdminSubmissionPromotion>).value,
          AdminSubmissionPromotion(target: target, entityId: entityId),
        );
        expect(httpClient.requests.last.body, <String, dynamic>{
          'operation': 'promote',
          'submission_id': 7,
          'target': target.name,
        });
      }
    });

    test('list responses preserve durable promotion linkage', () async {
      httpClient.queueJson(<String, dynamic>{
        'submissions': <Object?>[
          <String, dynamic>{
            ...submission,
            'promoted_place_id': null,
            'promoted_event_id': 43,
          },
        ],
      });

      final result = await repository.list();

      expect(
        (result as Success<List<AdminSubmission>>).value.single.promotion,
        const AdminSubmissionPromotion(
          target: AdminPromotionTarget.event,
          entityId: 43,
        ),
      );
    });

    test('addAsset serializes metadata and maps the confirmed asset', () async {
      httpClient.queueJson(<String, dynamic>{
        'asset': <String, dynamic>{
          'id': 11,
          'url': 'https://res.cloudinary.com/moliseis/image/upload/photo.webp',
          'width': 1600,
          'height': 1200,
        },
      });
      const uploadedAsset = SubmissionAsset(
        secureUrl:
            'https://res.cloudinary.com/moliseis/image/upload/photo.webp',
        width: 1600,
        height: 1200,
        mimeType: 'image/webp',
      );

      final result = await repository.addAsset(7, uploadedAsset);

      expect(result, isA<Success<AdminSubmissionAsset>>());
      expect((result as Success<AdminSubmissionAsset>).value.id, 11);
      expect(httpClient.requests.single.body, <String, dynamic>{
        'operation': 'addAsset',
        'submission_id': 7,
        'asset': <String, dynamic>{
          'url': uploadedAsset.secureUrl,
          'width': 1600,
          'height': 1200,
          'mime_type': 'image/webp',
          'duration_seconds': null,
        },
      });
    });

    test('deleteAsset sends the exact request and requires ok true', () async {
      httpClient.queueJson(<String, dynamic>{'ok': true});

      final result = await repository.deleteAsset(7, 11);

      expect(result, isA<Success<void>>());
      expect(httpClient.requests.single.body, <String, dynamic>{
        'operation': 'deleteAsset',
        'submission_id': 7,
        'asset_id': 11,
      });
    });
  });

  group('contract and transport failures', () {
    test(
      'malformed successes are errors, log once, and do not retry',
      () async {
        httpClient
          ..queueJson(<String, dynamic>{})
          ..queueJson(<String, dynamic>{'submission': <Object?>[]})
          ..queueJson(<String, dynamic>{'submission': <Object?>[]})
          ..queueJson(<String, dynamic>{'submission': <Object?>[]})
          ..queueJson(<String, dynamic>{'ok': false, 'status': 'rejected'})
          ..queueJson(<String, dynamic>{
            'promotion': <String, dynamic>{
              'target_type': 'venue',
              'entity_id': 1,
            },
          })
          ..queueJson(<String, dynamic>{
            'promotion': <String, dynamic>{'target_type': 'place'},
          });

        final list = await repository.list();
        final detail = await repository.getById(7);
        final create = await repository.create(
          AdminSubmissionInput(
            category: ContentCategory.history,
            city: 'Isernia',
            name: 'Palazzo',
          ),
          clientSubmissionId: clientSubmissionId,
        );
        final update = await repository.update(
          7,
          AdminSubmissionInput(
            category: ContentCategory.history,
            city: 'Isernia',
            name: 'Palazzo',
          ),
          expectedModifiedAt: exactToken,
        );
        final invalidStatus = await repository.reject(7);
        final malformedPromotion = await repository.promote(
          7,
          AdminPromotionTarget.place,
        );
        final malformedEnvelope = await repository.promote(
          8,
          AdminPromotionTarget.event,
        );

        expect(list, isA<Error<List<dynamic>>>());
        expect(detail, isA<Error<AdminSubmission>>());
        expect(create, isA<Error<AdminSubmissionCreateResult>>());
        expect(update, isA<Error<AdminSubmission>>());
        expect(invalidStatus, isA<Error<void>>());
        expect(malformedPromotion, isA<Error<AdminSubmissionPromotion>>());
        expect(malformedEnvelope, isA<Error<AdminSubmissionPromotion>>());
        expect(httpClient.requests, hasLength(7));
        expect(logger.eventsOfType<AdminBackendRequestFailed>(), hasLength(7));
        for (final call in logger.calls) {
          expect(call.error, isA<FormatException>());
          expect(call.stackTrace, isNotNull);
          expect(call.extra, isNull);
          expect(call.event.data.keys, <String>['operation']);
        }
      },
    );

    test('malformed asset mutation responses become logged errors', () async {
      httpClient
        ..queueJson(<String, dynamic>{'asset': <Object?>[]})
        ..queueJson(<String, dynamic>{'ok': false});

      final addResult = await repository.addAsset(
        7,
        const SubmissionAsset(
          secureUrl:
              'https://res.cloudinary.com/moliseis/image/upload/photo.jpg',
          width: 1600,
          height: 1200,
        ),
      );
      final deleteResult = await repository.deleteAsset(7, 11);

      expect(addResult, isA<Error<AdminSubmissionAsset>>());
      expect(deleteResult, isA<Error<void>>());
      expect(logger.eventsOfType<AdminBackendRequestFailed>(), hasLength(2));
    });

    test(
      'preserves custom Function API errors and safe gateway errors',
      () async {
        httpClient
          ..queueJson(<String, dynamic>{
            'code': 'NOT_FOUND',
            'message': 'Submission not found.',
          }, status: 404)
          ..queueJson(<String, dynamic>{
            'code': 'ADMIN_PROFILE_INCOMPLETE',
            'message': 'Profile is incomplete.',
          }, status: 422)
          ..queueJson(<String, dynamic>{
            'code': 'INVALID_STATUS_TRANSITION',
            'message': 'Already moderated.',
          }, status: 409)
          ..queueText('Invalid JWT', status: 401);

        final missing = await repository.getById(7);
        final incomplete = await repository.create(
          AdminSubmissionInput(
            category: ContentCategory.history,
            city: 'Isernia',
            name: 'Palazzo',
          ),
          clientSubmissionId: clientSubmissionId,
        );
        final invalidTransition = await repository.promote(
          7,
          AdminPromotionTarget.place,
        );
        final gateway = await repository.list();

        final missingError =
            (missing as Error).error as AdminContentSubmissionApiException;
        final incompleteError =
            (incomplete as Error).error as AdminContentSubmissionApiException;
        final transitionError =
            (invalidTransition as Error).error
                as AdminContentSubmissionApiException;
        final gatewayError =
            (gateway as Error).error as AdminContentSubmissionApiException;
        expect(
          (missingError.statusCode, missingError.code, missingError.message),
          (404, 'NOT_FOUND', 'Submission not found.'),
        );
        expect(
          (
            incompleteError.statusCode,
            incompleteError.code,
            incompleteError.message,
          ),
          (422, 'ADMIN_PROFILE_INCOMPLETE', 'Profile is incomplete.'),
        );
        expect(
          (
            transitionError.statusCode,
            transitionError.code,
            transitionError.message,
          ),
          (409, 'INVALID_STATUS_TRANSITION', 'Already moderated.'),
        );
        expect(
          (gatewayError.statusCode, gatewayError.code, gatewayError.message),
          (401, null, 'Invalid JWT'),
        );
        expect(httpClient.requests, hasLength(4));
        expect(logger.eventsOfType<AdminBackendRequestFailed>(), hasLength(4));
      },
    );

    test('normalizes addAsset API errors and logs the operation', () async {
      httpClient.queueJson(<String, dynamic>{
        'code': 'ASSET_LIMIT_REACHED',
        'message': 'A submission can have at most five assets.',
      }, status: 409);

      final result = await repository.addAsset(
        7,
        const SubmissionAsset(
          secureUrl:
              'https://res.cloudinary.com/moliseis/image/upload/photo.jpg',
          width: 1600,
          height: 1200,
        ),
      );

      final error =
          (result as Error).error as AdminContentSubmissionApiException;
      expect((error.statusCode, error.code), (409, 'ASSET_LIMIT_REACHED'));
      expect(
        logger.firstCallOfType<AdminBackendRequestFailed>()?.event.data,
        <String, Object?>{'operation': 'addAsset'},
      );
    });

    test('uses reason phrases for malformed Function error maps', () async {
      httpClient.queueJson(
        <String, dynamic>{'code': 9, 'message': <Object?>[]},
        status: 400,
        reasonPhrase: 'Bad Request',
      );

      final result = await repository.list();
      final error =
          (result as Error).error as AdminContentSubmissionApiException;

      expect(error.statusCode, 400);
      expect(error.code, isNull);
      expect(error.message, 'Bad Request');
    });

    test('returns transport failures without retrying', () async {
      httpClient.error = http.ClientException('network unavailable');

      final result = await repository.list();

      expect(result, isA<Error<List<dynamic>>>());
      expect(httpClient.requests, hasLength(1));
      final call = logger.firstCallOfType<AdminBackendRequestFailed>();
      expect(call?.event.name, 'admin_backend_request_failed');
      expect(call?.event.level.name, 'error');
      expect(call?.event.data, <String, Object?>{'operation': 'list'});
      expect(call?.error, isA<http.ClientException>());
      expect(call?.stackTrace, isNotNull);
      expect(call?.extra, isNull);
    });
  });
  test(
    'Admin all-day full input and stored response retain the mode',
    () async {
      httpClient.queueJson({
        'outcome': 'created',
        'submission': {
          ...submission,
          'all_day': true,
          'start_date': '2026-10-11T22:00:00Z',
          'end_date': null,
        },
      });
      final result = await repository.create(
        AdminSubmissionInput(
          category: ContentCategory.history,
          city: 'Campobasso',
          name: 'Event',
          allDay: true,
          startDate: DateTime.utc(2026, 10, 11, 22),
        ),
        clientSubmissionId: clientSubmissionId,
      );
      expect(result.getOrNull()!.submission.allDay, isTrue);
      final body = httpClient.requests.single.body! as Map<String, dynamic>;
      final input = body['input'] as Map<String, dynamic>;
      expect(input['all_day'], isTrue);
      expect(input['start_date'], isNull);
      expect(input['end_date'], isNull);
      expect(input['start_calendar_date'], '2026-10-12');
      expect(input['end_calendar_date'], isNull);
    },
  );
}
