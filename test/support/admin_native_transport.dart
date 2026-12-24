import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'mock_gotrue_client.dart';
import 'recording_tile_http_client.dart';

/// Initializes the Flutter SDK for [AdminNativeTransport.host] on a controlled
/// [httpClient], without session persistence or automatic refresh.
///
/// The SDK is disposed when the current test ends; [httpClient] is not closed.
Future<SupabaseClient> initializeNativeTestSupabase(
  http.Client httpClient,
) async {
  final supabase = await Supabase.initialize(
    url: 'https://${AdminNativeTransport.host}',
    publishableKey: 'fixture-only',
    authOptions: const FlutterAuthClientOptions(
      autoRefreshToken: false,
      persistSession: false,
    ),
    httpClient: httpClient,
    debug: false,
  );
  addTearDown(supabase.dispose);
  return supabase.client;
}

/// Controlled responses for the production Supabase SDK and repositories.
final class AdminNativeTransport {
  static const host = 'admin-acceptance.invalid';
  static const original = '11111111-1111-4111-8111-111111111111';
  static const successor = '22222222-2222-4222-8222-222222222222';
  static const cursor = '2026-11-30T12:00:00Z';

  /// Identity and version of the one row a `create` answers with.
  static const createdId = 43;
  static const createdAt = '2026-11-30T12:02:00Z';

  final requests = <(String, String?)>[];

  /// Target and expected version sent with each `update`.
  final updates = <(int, String?)>[];
  final verification = Completer<void>();
  Completer<void>? syncResponse;
  Completer<void>? updateResponse;
  Completer<void>? moderationResponse;
  bool failSync = false;
  bool failModeration = false;
  bool denyAdmin = false;
  String name = 'Disposable place';
  String modifiedAt = cursor;
  Map<String, dynamic>? _created;
  int syncCalls = 0;
  int userLookups = 0;

  final _tiles = RecordingTileHttpClient();
  final _principals = <String, ({String account, bool admin})>{};
  late final http.Client client = MockClient(_respond);

  String sessionJson(String account, {bool admin = true}) {
    final session = makeAuthSession(makeAuthUser(id: account, isAdmin: admin));
    final data = session.toJson()..['refresh_token'] = 'fixture-refresh';
    _principals[session.accessToken] = (account: account, admin: admin);
    return jsonEncode(data);
  }

  Future<http.Response> _respond(http.Request request) async {
    final path = request.url.path;
    if (request.url.host == 'api.maptiler.com' && request.method == 'GET') {
      return await http.Response.fromStream(await _tiles.send(request));
    }
    if (request.url.host != host) {
      throw StateError('Unexpected external request in Admin acceptance');
    }
    http.Response json(Object? body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
    switch (path) {
      case '/auth/v1/user':
        final principal = _principal(request);
        if (principal == null) throw StateError('Unknown fixture principal');
        userLookups++;
        await verification.future;
        return json(
          makeAuthUser(
            id: principal.account,
            isAdmin: principal.admin,
          ).toJson(),
        );
      case '/rest/v1/rpc/get_content_sync_cursor':
        syncCalls++;
        await syncResponse?.future;
        if (failSync) return json({'message': 'Controlled Sync failure'}, 400);
        return json(cursor);
      case '/rest/v1/cities':
      case '/rest/v1/places':
      case '/rest/v1/events':
      case '/rest/v1/media':
        return json([]);
      case '/functions/v1/admin-content-submissions':
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final operation = body['operation'] as String;
        final account = _principal(request)?.account;
        requests.add((operation, account));
        if (account == null) throw StateError('Unknown fixture principal');
        if (denyAdmin) return json({'code': 'ADMIN_REQUIRED'}, 403);
        if (operation == 'changeStatus') {
          await moderationResponse?.future;
          if (failModeration) {
            return json({'code': 'CONTROLLED_FAILURE'}, 500);
          }
        }
        final input = body['input'] as Map<String, dynamic>?;
        final onCreated = body['submission_id'] == createdId;
        if (operation == 'create') _storeCreated(input!, createdAt);
        if (operation == 'update') {
          updates.add((
            body['submission_id'] as int,
            body['expected_modified_at'] as String?,
          ));
          await updateResponse?.future;
          if (onCreated) {
            _storeCreated(input!, '2026-11-30T12:03:00Z');
          } else {
            name = input!['name'] as String;
            modifiedAt = '2026-11-30T12:01:00Z';
          }
        }
        final submission = {
          'id': 42,
          'city': 'Campobasso',
          'name': name,
          'category': 'history',
          'description': 'Disposable description',
          'description_delta': [
            {'insert': 'Disposable description\n'},
          ],
          'status': 'pending',
          'assets': <Object>[],
          'created_at': cursor,
          'modified_at': modifiedAt,
        };
        return switch (operation) {
          'list' => json({
            'submissions': [submission],
          }),
          'create' => json({'submission': _created, 'outcome': 'created'}),
          'getById' ||
          'update' => json({'submission': onCreated ? _created : submission}),
          'changeStatus' => json({
            'ok': true,
            'status': 'rejected',
            'pending_submission_id': null,
          }),
          'listIgnoredSources' => json({'sources': <Object>[]}),
          _ => throw StateError(
            'Unexpected fixture Admin operation $operation',
          ),
        };
      default:
        throw StateError('Unexpected fixture endpoint $path');
    }
  }

  void _storeCreated(Map<String, dynamic> input, String version) => _created = {
    ...input,
    'id': createdId,
    'status': 'pending',
    'assets': <Object>[],
    'created_at': createdAt,
    'modified_at': version,
  };

  ({String account, bool admin})? _principal(http.Request request) =>
      _principals[request.headers['authorization']?.substring(
        'Bearer '.length,
      )];
}
