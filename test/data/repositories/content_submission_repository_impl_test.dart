// SDK test configuration and scope processors verify actual streaming spans.
// ignore_for_file: invalid_use_of_internal_member

import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io' show File, SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:moliseis/data/repositories/content_submission_api_exception.dart';
import 'package:moliseis/data/repositories/content_submission_repository_impl.dart';
import 'package:moliseis/domain/models/content_submission.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:sentry/sentry.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/application_reporting_harness.dart';
import '../../support/fake_cloudinary_upload_client.dart';
import '../../support/mock_gotrue_client.dart';
import '../../support/mock_logger.dart';
import '../../support/mock_supabase.dart';
import '../../support/recording_sentry_transport.dart';
import '../../support/recording_supabase_functions_http_client.dart';

void main() {
  late RecordingSupabaseFunctionsHttpClient httpClient;
  late MockLogger logger;
  late SupabaseClient client;
  late ContentSubmissionRepositoryImpl repository;
  late Session guestSession;
  const guest = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';

  final submission = ContentSubmission(city: 'Isernia', name: 'Visita guidata');

  Future<Result<void>> submit() => repository.submit(
    clientSubmissionId: '00000000-0000-4000-8000-000000000001',
    contentSubmission: submission,
    submissionAssets: const <SubmissionAsset>[
      SubmissionAsset(
        secureUrl: 'https://res.cloudinary.com/example/image/upload/a.jpg',
        width: 100,
        height: 200,
      ),
    ],
    identity: guest,
  );

  setUp(() async {
    httpClient = RecordingSupabaseFunctionsHttpClient();
    logger = MockLogger();
    client = createTestSupabaseClient(httpClient);
    guestSession = makeAuthSession(makeAuthUser(id: guest, isAnonymous: true));
    await client.auth.setInitialSession(jsonEncode(guestSession.toJson()));
    repository = ContentSubmissionRepositoryImpl(
      logger: logger,
      supabaseClient: client,
      cloudinaryUploadClient: FakeCloudinaryUploadClient(),
    );
  });

  for (final replayed in [false, true]) {
    for (final failure in [
      Exception('logger failed'),
      StateError('logger failed'),
    ]) {
      test(
        'confirmed replay=$replayed survives logger ${failure.runtimeType}',
        () async {
          httpClient.queueJson({'submission_id': 9, 'replayed': replayed});
          logger.onLogRecorded = (event) {
            if (event is ContentSubmissionConfirmed ||
                event is ContentSubmissionReplayAcknowledged) {
              if (failure is Exception) throw failure;
              if (failure is StateError) throw failure;
            }
          };
          expect(await submit(), isA<Success<void>>());
          expect(httpClient.requests, hasLength(1));
          expect(logger.eventsOfType<ContentSubmissionUploadFailed>(), isEmpty);
          expect(logger.calls, hasLength(2));
        },
      );
    }
  }

  test(
    'sends one exact request and accepts a positive acknowledgement',
    () async {
      httpClient.queueJson(<String, dynamic>{
        'submission_id': 1,
        'extra': true,
      });

      final result = await submit();

      expect(result, isA<Success<void>>());
      expect(logger.calls.map((call) => call.event.runtimeType), [
        ContentSubmissionUploadStarted,
        ContentSubmissionConfirmed,
      ]);
      expect(
        logger.eventsOfType<ContentSubmissionConfirmed>().single.data,
        isEmpty,
      );
      expect(httpClient.requests, hasLength(1));
      final request = httpClient.requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/functions/v1/submit-content');
      expect(
        request.headers['authorization'],
        'Bearer ${guestSession.accessToken}',
      );
      expect(request.body, <String, dynamic>{
        'client_submission_id': '00000000-0000-4000-8000-000000000001',
        'category': null,
        'city': 'Isernia',
        'name': 'Visita guidata',
        'description': null,
        'description_delta': null,
        'latitude': null,
        'longitude': null,
        'address': null,
        'all_day': false,
        'start_calendar_date': null,
        'end_calendar_date': null,
        'start_date': null,
        'end_date': null,
        'assets': <Map<String, dynamic>>[
          <String, dynamic>{
            'url': 'https://res.cloudinary.com/example/image/upload/a.jpg',
            'width': 100,
            'height': 200,
            'mime_type': null,
            'duration_seconds': null,
          },
        ],
      });
    },
  );

  test('accepts a replay acknowledgement without retrying', () async {
    httpClient.queueJson(<String, dynamic>{
      'submission_id': 1,
      'replayed': true,
    });

    final result = await submit();

    expect(result, isA<Success<void>>());
    expect(httpClient.requests, hasLength(1));
    final replayEvents = logger
        .eventsOfType<ContentSubmissionReplayAcknowledged>();
    expect(replayEvents, hasLength(1));
    expect(replayEvents.single.name, 'content_submission_replay_acknowledged');
    expect(replayEvents.single.level, AppLogLevel.info);
    expect(replayEvents.single.data, isEmpty);
    expect(logger.eventsOfType<ContentSubmissionConfirmed>(), isEmpty);
    expect(logger.calls.map((call) => call.event.runtimeType), [
      ContentSubmissionUploadStarted,
      ContentSubmissionReplayAcknowledged,
    ]);
    expect(
      httpClient.requests.single.body,
      containsPair(
        'client_submission_id',
        '00000000-0000-4000-8000-000000000001',
      ),
    );
  });

  for (final acknowledgement in <({String name, Map<String, dynamic> data})>[
    (
      name: 'false replay metadata',
      data: <String, dynamic>{'submission_id': 1, 'replayed': false},
    ),
    (
      name: 'missing replay metadata',
      data: <String, dynamic>{'submission_id': 1},
    ),
    (
      name: 'non-boolean replay metadata',
      data: <String, dynamic>{'submission_id': 1, 'replayed': 'true'},
    ),
  ]) {
    test('accepts ${acknowledgement.name} without a replay log', () async {
      httpClient.queueJson(acknowledgement.data);

      final result = await submit();

      expect(result, isA<Success<void>>());
      expect(httpClient.requests, hasLength(1));
      expect(
        logger.eventsOfType<ContentSubmissionReplayAcknowledged>(),
        isEmpty,
      );
    });
  }

  test('does not log replay for an invalid acknowledgement', () async {
    httpClient.queueJson(<String, dynamic>{
      'submission_id': 0,
      'replayed': true,
    });

    final result = await submit();

    expect(result, isA<Error<void>>());
    expect(httpClient.requests, hasLength(1));
    expect(logger.eventsOfType<ContentSubmissionReplayAcknowledged>(), isEmpty);
  });

  for (final invalid in <Object?>[
    null,
    <String, dynamic>{},
    <String, dynamic>{'submission_id': 0},
    <String, dynamic>{'submission_id': -1},
    <String, dynamic>{'submission_id': 1.0},
    <String, dynamic>{'submission_id': '1'},
  ]) {
    test('rejects invalid acknowledgement $invalid', () async {
      httpClient.queueJson(invalid);

      final result = await submit();

      expect(result, isA<Error<void>>());
      expect((result as Error<void>).error, isA<FormatException>());
      expect(httpClient.requests, hasLength(1));
      expect(logger.eventsOfType<ContentSubmissionConfirmed>(), isEmpty);
      expect(
        logger.eventsOfType<ContentSubmissionReplayAcknowledged>(),
        isEmpty,
      );
      expect(
        logger.eventsOfType<ContentSubmissionUploadFailed>().single.outcome,
        AssociationOutcome.unconfirmed,
      );
    });
  }

  test('normalizes map Function failures', () async {
    httpClient.queueJson(<String, dynamic>{
      'code': ' invalid_input ',
      'message': ' Invalid ',
    }, status: 400);

    final result = await submit();

    final error =
        (result as Error<void>).error as ContentSubmissionApiException;
    expect(error.statusCode, 400);
    expect(error.code, 'invalid_input');
    expect(error.message, 'Invalid');
    expect(httpClient.requests, hasLength(1));
    expect(logger.eventsOfType<ContentSubmissionUploadFailed>(), hasLength(1));
  });

  test('keeps a relay response on the Function error path', () async {
    httpClient.queueJson(
      <String, dynamic>{'code': 'RELAY_ERROR', 'message': 'Relay unavailable'},
      status: 502,
      headers: const {'x-relay-error': 'true'},
    );

    final result = await submit();

    final error =
        (result as Error<void>).error as ContentSubmissionApiException;
    expect(error.statusCode, 502);
    expect(error.code, 'RELAY_ERROR');
    expect(error.message, 'Relay unavailable');
    expect(httpClient.requests, hasLength(1));
  });

  for (final failure
      in <({String name, int status, String code, String message})>[
        (
          name: 'validation',
          status: 400,
          code: 'VALIDATION_ERROR',
          message: 'Invalid submission',
        ),
        (
          name: 'authentication',
          status: 401,
          code: 'UNAUTHORIZED',
          message: 'Authentication required',
        ),
        (
          name: 'method',
          status: 405,
          code: 'METHOD_NOT_ALLOWED',
          message: 'Method not allowed',
        ),
        (
          name: 'rate limit',
          status: 429,
          code: 'RATE_LIMIT_EXCEEDED',
          message: 'Rate limit exceeded',
        ),
        (
          name: 'current and legacy internal',
          status: 500,
          code: 'INTERNAL_ERROR',
          message: 'Internal error',
        ),
        (
          name: 'legacy rate-limit read',
          status: 500,
          code: 'RATE_LIMIT_READ_FAILED',
          message: 'Rate-limit read failed',
        ),
        (
          name: 'legacy rate-limit update',
          status: 500,
          code: 'RATE_LIMIT_UPDATE_FAILED',
          message: 'Rate-limit update failed',
        ),
        (
          name: 'legacy submission insert',
          status: 500,
          code: 'SUBMISSION_INSERT_FAILED',
          message: 'Submission insert failed',
        ),
        (
          name: 'legacy asset insert',
          status: 500,
          code: 'ASSET_INSERT_FAILED',
          message: 'Asset insert failed',
        ),
      ]) {
    test('preserves ${failure.name} Function failure fields', () async {
      httpClient.queueJson(<String, dynamic>{
        'code': failure.code,
        'message': failure.message,
      }, status: failure.status);

      final result = await submit();

      expect(result, isA<Error<void>>());
      final error =
          (result as Error<void>).error as ContentSubmissionApiException;
      expect(error.statusCode, failure.status);
      expect(error.code, failure.code);
      expect(error.message, failure.message);
      expect(httpClient.requests, hasLength(1));
      final event = logger.eventsOfType<ContentSubmissionUploadFailed>().single;
      expect(
        event.outcome,
        failure.status < 500
            ? AssociationOutcome.rejected
            : AssociationOutcome.unconfirmed,
      );
      expect(event.data, {
        'outcome': event.outcome.name,
        'status_code': failure.status,
      });
      expect(
        logger.firstCallOfType<ContentSubmissionUploadFailed>()!.error,
        same(error),
      );
      expect(logger.eventsOfType<ContentSubmissionConfirmed>(), isEmpty);
    });
  }

  for (final failure
      in <({String name, int status, Object? details, String? code})>[
        (name: 'missing details', status: 500, details: null, code: null),
        (
          name: 'destroyed upload',
          status: 409,
          details: <String, Object?>{
            'code': 'ASSET_UNAVAILABLE',
            'message': 'An uploaded image is no longer available',
          },
          code: 'ASSET_UNAVAILABLE',
        ),
        (
          name: 'failed server copy',
          status: 503,
          details: <String, Object?>{
            'code': 'ASSET_COPY_UNAVAILABLE',
            'message': 'Unable to store an uploaded image, try again',
          },
          code: 'ASSET_COPY_UNAVAILABLE',
        ),
        (
          name: 'unknown code',
          status: 418,
          details: <String, Object?>{
            'code': 'UNKNOWN_FAILURE',
            'message': 'Unknown',
          },
          code: 'UNKNOWN_FAILURE',
        ),
        (
          name: 'mismatched status and code',
          status: 500,
          details: <String, Object?>{
            'code': 'VALIDATION_ERROR',
            'message': 'Mismatched',
          },
          code: 'VALIDATION_ERROR',
        ),
      ]) {
    test('preserves ${failure.name} as an error', () async {
      httpClient.queueJson(failure.details, status: failure.status);

      final result = await submit();

      expect(result, isA<Error<void>>());
      final error =
          (result as Error<void>).error as ContentSubmissionApiException;
      expect(error.statusCode, failure.status);
      expect(error.code, failure.code);
      expect(httpClient.requests, hasLength(1));
      expect(
        logger.eventsOfType<ContentSubmissionUploadFailed>().single.outcome,
        AssociationOutcome.unconfirmed,
      );
    });
  }

  for (final failure in <({String name, Object cause})>[
    (name: 'timeout', cause: TimeoutException('submit-content timed out')),
    (name: 'client', cause: http.ClientException('transport failed')),
    (name: 'socket', cause: const SocketException('network unavailable')),
    (name: 'opaque fetch', cause: 'PRIVATE_FETCH_DETAIL'),
  ]) {
    test(
      'TASK-46 public ${failure.name} uses the terminal reporting policy',
      () async {
        final reporting = ApplicationReportingHarness();
        await reporting.start();
        repository = ContentSubmissionRepositoryImpl(
          logger: reporting.logger,
          supabaseClient: client,
          cloudinaryUploadClient: FakeCloudinaryUploadClient(),
        );
        httpClient.error = failure.cause;
        final result = await submit();

        final error = (result as Error<void>).error;
        final opaque = failure.cause is! Exception;
        if (opaque) {
          expect(
            (error as FunctionsFetchException).details,
            same(failure.cause),
          );
          expect(error.status, 0);
        } else {
          expect(error, same(failure.cause));
        }
        expect(httpClient.requests, hasLength(1));
        await reporting.expectTerminal(
          'content_submission_upload_failed',
          error,
          {'outcome': 'unconfirmed'},
          captures: opaque,
        );
        if (opaque) {
          expect(
            await reporting.transport.serializedEnvelope(0),
            isNot(contains(failure.cause)),
          );
        }
        expect(
          reporting.talker.history.any(
            (entry) =>
                entry.message?.contains('content_submission_confirmed') ??
                false,
          ),
          isFalse,
        );
      },
    );
  }

  for (final rejected in [true, false]) {
    test('T2 public rejected=$rejected retains one eligible report', () async {
      const private = 'PRIVATE_SUBMISSION_RESPONSE';
      final reporting = ApplicationReportingHarness();
      await reporting.start();
      repository = ContentSubmissionRepositoryImpl(
        logger: reporting.logger,
        supabaseClient: client,
        cloudinaryUploadClient: FakeCloudinaryUploadClient(),
      );
      if (rejected) {
        httpClient.queueJson({
          'code': 'VALIDATION_ERROR',
          'message': private,
        }, status: 400);
      } else {
        httpClient.queueJson({'submission_id': private});
      }

      final result = await submit();

      final error = (result as Error<void>).error;
      if (rejected) {
        final rejection = error as ContentSubmissionApiException;
        expect(
          (rejection.statusCode, rejection.code, rejection.message),
          (400, 'VALIDATION_ERROR', private),
        );
      } else {
        expect(error, isA<FormatException>());
      }
      expect(httpClient.requests, hasLength(1));
      await reporting
          .expectTerminal('content_submission_upload_failed', error, {
            'outcome': rejected ? 'rejected' : 'unconfirmed',
            if (rejected) 'status_code': 400,
          }, captures: true);
      expect(
        await reporting.transport.serializedEnvelope(0),
        isNot(contains(private)),
      );
    });
  }

  for (final assetCount in [0, 2]) {
    test(
      'one whole-submission acknowledgement covers $assetCount assets',
      () async {
        httpClient.queueJson({'submission_id': 9});
        final assets = List<SubmissionAsset>.generate(
          assetCount,
          (index) => SubmissionAsset(
            secureUrl: 'https://example.com/$index.jpg',
            width: 10,
            height: 20,
          ),
        );
        final result = await repository.submit(
          clientSubmissionId: '00000000-0000-4000-8000-000000000001',
          contentSubmission: submission,
          submissionAssets: assets,
          identity: guest,
        );
        expect(result, isA<Success<void>>());
        expect(logger.eventsOfType<ContentSubmissionConfirmed>(), hasLength(1));
        expect(logger.eventsOfType<ContentSubmissionUploadFailed>(), isEmpty);
        expect(httpClient.requests, hasLength(1));
        final body = httpClient.requests.single.body! as Map;
        expect(
          body['client_submission_id'],
          '00000000-0000-4000-8000-000000000001',
        );
        expect(body['assets'], hasLength(assetCount));
      },
    );
  }

  test('normalizes string Function failures and transport failures', () async {
    httpClient.queueText('Bad request', status: 400);

    final functionResult = await submit();
    final functionError =
        (functionResult as Error<void>).error as ContentSubmissionApiException;
    expect(functionError.message, 'Bad request');

    httpClient.error = http.ClientException('transport');
    final transportResult = await submit();
    expect(transportResult, isA<Error<void>>());
    expect(httpClient.requests, hasLength(2));
    expect(logger.eventsOfType<ContentSubmissionUploadFailed>(), hasLength(2));
  });

  test(
    'uses reason phrase and stable fallback for incomplete failures',
    () async {
      httpClient
        ..queueJson(
          <String, dynamic>{'code': '  '},
          status: 403,
          reasonPhrase: 'Forbidden',
        )
        ..queueJson(null, status: 500);

      final reasonResult = await submit();
      final fallbackResult = await submit();

      expect(
        ((reasonResult as Error<void>).error as ContentSubmissionApiException)
            .message,
        'Forbidden',
      );
      expect(
        ((fallbackResult as Error<void>).error as ContentSubmissionApiException)
            .message,
        'Content Submission request failed.',
      );
      expect(httpClient.requests, hasLength(2));
    },
  );
  test(
    'all-day request keeps identity, civil dates and null timestamps',
    () async {
      httpClient.queueJson({'submission_id': 71});
      final result = await repository.submit(
        clientSubmissionId: '00000000-0000-4000-8000-000000000001',
        contentSubmission: ContentSubmission(
          city: 'Campobasso',
          name: 'Event',
          allDay: true,
          startDate: DateTime.utc(2026, 10, 11, 22),
          endDate: DateTime.utc(2026, 10, 14, 21, 59, 59, 999, 999),
        ),
        submissionAssets: [],
        identity: guest,
      );
      expect(result.isSuccess, isTrue);
      expect(httpClient.requests, hasLength(1));
      final body = httpClient.requests.single.body! as Map<String, dynamic>;
      expect(
        body['client_submission_id'],
        '00000000-0000-4000-8000-000000000001',
      );
      expect(body['all_day'], isTrue);
      expect(body['start_date'], isNull);
      expect(body['end_date'], isNull);
      expect(body['start_calendar_date'], '2026-10-12');
      expect(body['end_calendar_date'], '2026-10-14');
    },
  );

  group('streaming traces', () {
    late RecordingSentryTransport transport;

    setUp(() async {
      transport = RecordingSentryTransport();
      await Sentry.init((options) {
        options
          ..dsn = 'https://abc@example.test/1'
          ..automatedTestMode = true
          ..traceLifecycle = SentryTraceLifecycle.stream
          ..tracesSampleRate = 1.0
          ..transport = transport
          ..beforeSendSpan = transport.recordSpan;
      });
      Sentry.currentHub.scope.addEventProcessor(transport);
    });

    tearDown(Sentry.close);

    for (final outcome in ['success', 'normalized', 'transport', 'format']) {
      test(
        'records real $outcome span without extra exception capture',
        () async {
          switch (outcome) {
            case 'success':
              httpClient.queueJson({'submission_id': 1});
            case 'normalized':
              httpClient.queueJson({
                'code': 'INVALID',
                'message': 'Invalid',
              }, status: 400);
            case 'transport':
              httpClient.error = const SocketException('network unavailable');
            case 'format':
              httpClient.queueJson({'submission_id': 0});
          }

          final result = await submit();
          await transport.settleSpans(1);
          final span = transport.spans.single;
          expect(span.name, 'content-submission');
          expect(span.isEnded, isTrue);
          expect(
            span.status,
            outcome == 'success'
                ? SentrySpanStatusV2.ok
                : SentrySpanStatusV2.error,
          );
          expect(result.isSuccess, outcome == 'success');
          expect(httpClient.requests, hasLength(1));
          expect(
            logger.eventsOfType<ContentSubmissionUploadStarted>(),
            hasLength(1),
          );
          expect(
            logger.eventsOfType<ContentSubmissionUploadFailed>(),
            hasLength(outcome == 'success' ? 0 : 1),
          );
          await transport.settleCaptures();
          expect(transport.events, isEmpty);
          await Sentry.close();
          expect(transport.envelopes, isNotEmpty);
        },
      );
    }
  });

  test("upload forwards the caller's identity choice", () {
    final uploads = FakeCloudinaryUploadClient();
    final forwarding = ContentSubmissionRepositoryImpl(
      logger: MockLogger(),
      supabaseClient: client,
      cloudinaryUploadClient: uploads,
    );
    final image = File('unused.jpg');
    for (final identity in ['guest-a', null]) {
      expect(
        () => forwarding.uploadImageTask(image, identity: identity),
        throwsUnsupportedError,
      );
    }
    expect(uploads.identities, ['guest-a', null]);
  });

  group('bound identity at the HTTP boundary', () {
    const successor = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    Future<void> install(Session session) =>
        client.auth.setInitialSession(jsonEncode(session.toJson()));
    Session expired(String account) => makeAuthSession(
      makeAuthUser(id: account, isAnonymous: true),
      expiresAt: 1,
      refreshToken: 'refresh-$account',
    );
    Iterable<String> functionPaths() => httpClient.requests
        .map((request) => request.url.path)
        .where((path) => path.startsWith('/functions/'));

    test('a successor session is refused before sending', () async {
      await install(
        makeAuthSession(makeAuthUser(id: successor, isAnonymous: true)),
      );
      final result = await submit();
      expect(
        (result as Error<void>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(httpClient.requests, isEmpty);
      expect(logger.calls, isEmpty);
    });

    test('an expired successor is refused without refreshing it', () async {
      final successorSession = expired(successor);
      await install(successorSession);
      final result = await submit();
      expect(
        (result as Error<void>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(httpClient.requests, isEmpty);
      expect(
        client.auth.currentSession?.accessToken,
        successorSession.accessToken,
      );
    });

    test('no remaining session is refused before sending', () async {
      httpClient.queueJson(null, status: 204);
      await client.auth.signOut();
      httpClient.requests.clear();
      final result = await submit();
      expect(
        (result as Error<void>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(functionPaths(), isEmpty);
    });

    test('a same-identity refresh sends the refreshed bearer', () async {
      await install(expired(guest));
      final refreshed = makeAuthSession(
        makeAuthUser(id: guest, isAnonymous: true),
        refreshToken: 'refresh-next',
      );
      httpClient
        ..queueJson(refreshed.toJson())
        ..queueJson({'submission_id': 5, 'replayed': true});
      expect(await submit(), isA<Success<void>>());
      expect(httpClient.requests.map((request) => request.url.path), [
        '/auth/v1/token',
        '/functions/v1/submit-content',
      ]);
      expect(
        httpClient.requests.last.headers['authorization'],
        'Bearer ${refreshed.accessToken}',
      );
    });

    test('a transient refresh failure sends nothing and keeps '
        'the identity', () async {
      await install(expired(guest));
      httpClient.error = const SocketException('offline');
      final result = await submit();
      expect((result as Error<void>).error, isA<AuthRetryableFetchException>());
      expect(functionPaths(), isEmpty);
      expect(client.auth.currentUser?.id, guest);
    });

    test('a rejected refresh ends the identity before sending', () async {
      await install(expired(guest));
      httpClient.queueJson({
        'code': 'refresh_token_not_found',
        'message': 'Invalid Refresh Token',
      }, status: 400);
      final result = await submit();
      expect(
        (result as Error<void>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(functionPaths(), isEmpty);
      expect(client.auth.currentSession, isNull);
    });

    // Pins the installed SDK: an explicit bearer survives another current
    // session, and a failing refresh of that session aborts before sending.
    test('SDK keeps an explicit bearer under a successor session', () async {
      await install(
        makeAuthSession(makeAuthUser(id: successor, isAnonymous: true)),
      );
      httpClient.queueJson({'ok': true});
      await client.functions.invoke(
        'submit-content',
        headers: {'Authorization': 'Bearer ${guestSession.accessToken}'},
        body: const <String, Object?>{},
      );
      expect(
        httpClient.requests.single.headers['authorization'],
        'Bearer ${guestSession.accessToken}',
      );
    });

    test('SDK aborts when a successor session fails to refresh', () async {
      await install(expired(successor));
      httpClient.error = const SocketException('offline');
      await expectLater(
        client.functions.invoke(
          'submit-content',
          headers: {'Authorization': 'Bearer ${guestSession.accessToken}'},
          body: const <String, Object?>{},
        ),
        throwsA(
          isA<FunctionsFetchException>().having(
            (error) => error.details,
            'details',
            isA<AuthRetryableFetchException>(),
          ),
        ),
      );
      // GoTrue retries the refresh; no Function request is ever sent.
      expect(
        httpClient.requests.map((request) => request.url.path),
        allOf(isNotEmpty, everyElement('/auth/v1/token')),
      );
    });
  });
}
