import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';

/// A real local Supabase account plus its disposable password.
final class AdminBackendAccount {
  const AdminBackendAccount(this.id, this.email, this.password);

  final String id;
  final String email;
  final String password;
}

/// Forwards every request to the disposable backend and controls response
/// publication at the client transport boundary.
final class AdminBackendTransport extends http.BaseClient {
  AdminBackendTransport(this._inner);

  final http.Client _inner;
  final requests = <({String path, String? operation, String? principal})>[];
  final responses =
      <({String path, String? operation, String? principal, int statusCode})>[];
  Completer<void>? refreshResponseEntered;
  Completer<void>? releaseRefreshResponse;
  Completer<void>? functionResponseEntered;
  Completer<void>? releaseFunctionResponse;
  bool _dropNextFunctionResponse = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    final body = request is http.Request ? request.body : '';
    final authorization = request.headers['authorization'];
    final principal = authorization == null
        ? null
        : _jwtSubject(authorization.substring('Bearer '.length));
    String? operation;
    if (path == '/functions/v1/admin-content-submissions' && body.isNotEmpty) {
      operation =
          (jsonDecode(body) as Map<String, dynamic>)['operation'] as String?;
    }
    requests.add((path: path, operation: operation, principal: principal));

    final response = await _inner.send(request);
    responses.add((
      path: path,
      operation: operation,
      principal: principal,
      statusCode: response.statusCode,
    ));
    final refreshGate = refreshResponseEntered;
    if (path == '/auth/v1/token' && refreshGate != null) {
      refreshResponseEntered = null;
      refreshGate.complete();
      await releaseRefreshResponse!.future;
      releaseRefreshResponse = null;
    }
    final functionGate = functionResponseEntered;
    final dropThisFunctionResponse =
        path == '/functions/v1/admin-content-submissions' &&
        _dropNextFunctionResponse;
    if (dropThisFunctionResponse) _dropNextFunctionResponse = false;
    if (path == '/functions/v1/admin-content-submissions' &&
        functionGate != null) {
      functionResponseEntered = null;
      functionGate.complete();
      await releaseFunctionResponse!.future;
      releaseFunctionResponse = null;
    }
    if (dropThisFunctionResponse) {
      await response.stream.drain<void>();
      throw const SocketException(
        'Controlled loss after the real backend response',
      );
    }
    return response;
  }

  int get privilegedInvocations => requests
      .where(
        (request) => request.path == '/functions/v1/admin-content-submissions',
      )
      .length;

  void holdNextRefreshResponse() {
    refreshResponseEntered = Completer<void>();
    releaseRefreshResponse = Completer<void>();
  }

  void holdNextFunctionResponse({bool dropAfterRelease = false}) {
    functionResponseEntered = Completer<void>();
    releaseFunctionResponse = Completer<void>();
    _dropNextFunctionResponse = dropAfterRelease;
  }

  static String? _jwtSubject(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payload =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              )
              as Map<String, dynamic>;
      return payload['sub'] as String?;
    } on Object {
      return null;
    }
  }

  @override
  void close() => _inner.close();
}

/// Disposable Auth administration for the local acceptance project.
final class AdminBackendFixture {
  AdminBackendFixture({
    required this.url,
    required this.publishableKey,
    required this.serviceRoleKey,
  });

  final String url;
  final String publishableKey;
  final String serviceRoleKey;
  final accounts = <AdminBackendAccount>[];
  final _adminClient = http.Client();

  Future<AdminBackendAccount> createAdmin(String label) async {
    final entropy = Random.secure();
    final suffix = List.generate(
      12,
      (_) => entropy.nextInt(16).toRadixString(16),
    ).join();
    final password = 'Disposable-$suffix-Password!';
    final account = await _adminRequest(
      '/auth/v1/admin/users',
      method: 'POST',
      body: {
        'email': 'pr54-$label-$suffix@example.invalid',
        'password': password,
        'email_confirm': true,
        'app_metadata': {'admin': true},
        'user_metadata': {'name': 'PR54 disposable $label'},
      },
    );
    final created = AdminBackendAccount(
      account['id'] as String,
      account['email'] as String,
      password,
    );
    accounts.add(created);
    return created;
  }

  Future<void> setAdmin(
    AdminBackendAccount account, {
    required bool enabled,
  }) async {
    await _adminRequest(
      '/auth/v1/admin/users/${account.id}',
      method: 'PUT',
      body: {
        'app_metadata': {'admin': enabled},
      },
    );
  }

  Future<Map<String, dynamic>> _adminRequest(
    String path, {
    String method = 'GET',
    Map<String, Object?>? body,
  }) async {
    final request = http.Request(method, Uri.parse('$url$path'))
      ..headers.addAll({
        'apikey': serviceRoleKey,
        'Authorization': 'Bearer $serviceRoleKey',
        'Content-Type': 'application/json',
      });
    if (body != null) request.body = jsonEncode(body);
    final streamed = await _adminClient.send(request);
    final response = await http.Response.fromStream(streamed);
    final data = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Map<String, dynamic>;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('Local Auth admin call returned ${response.statusCode}');
    }
    return data;
  }

  Future<void> _deleteSubmissions(String userId) async {
    final request =
        http.Request(
            'DELETE',
            Uri.parse('$url/rest/v1/content_submissions?user_id=eq.$userId'),
          )
          ..headers.addAll({
            'apikey': serviceRoleKey,
            'Authorization': 'Bearer $serviceRoleKey',
            'Prefer': 'return=minimal',
          });
    final response = await http.Response.fromStream(
      await _adminClient.send(request),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'Local acceptance cleanup returned ${response.statusCode}',
      );
    }
  }

  Future<void> close() async {
    final failures = <AsyncError>[];
    try {
      for (final account in accounts) {
        try {
          await _deleteSubmissions(account.id);
          await _adminRequest(
            '/auth/v1/admin/users/${account.id}',
            method: 'DELETE',
          );
        } on Object catch (error, stackTrace) {
          failures.add(AsyncError(error, stackTrace));
        }
      }
    } finally {
      try {
        _adminClient.close();
      } on Object catch (error, stackTrace) {
        failures.add(AsyncError(error, stackTrace));
      }
    }
    if (failures.isEmpty) return;
    final first = failures.first;
    if (failures.length == 1) {
      Error.throwWithStackTrace(first.error, first.stackTrace);
    }
    throw ParallelWaitError<void, List<AsyncError>>(
      null,
      failures,
      errorCount: failures.length,
      defaultError: first,
    );
  }
}

Future<void> waitForAdminAuthority(AdminAuthViewModel auth) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (auth.authority == null && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  if (auth.authority == null) {
    throw StateError('Disposable local Auth did not grant Admin authority');
  }
}
