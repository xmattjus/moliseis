import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Creates a real SDK client on a controlled [httpClient], without automatic
/// session refresh, and disposes it when the current test ends.
///
/// The SDK never closes an injected [httpClient]; its creator still owns it.
/// Call this from `setUp` or a plain test body, not inside `testWidgets`:
/// disposal waits for an isolate that the fake-async zone would never start.
SupabaseClient createTestSupabaseClient(
  http.Client httpClient, {
  String url = 'https://test-project.supabase.co',
}) {
  final client = SupabaseClient(
    url,
    'test-publishable-key',
    httpClient: httpClient,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
  addTearDown(client.dispose);
  return client;
}

/// Configurable HTTP stub for `SupabaseClient` query calls.
///
/// Intercepts every HTTP request from the Supabase client and returns either a
/// configured success payload or a [PostgrestException]-shaped error response.
/// All responses use `application/json; charset=utf-8` so that postgrest can
/// parse them correctly. A request that no test configured throws a
/// [StateError], which repositories never convert into a `Result`.
final class _StubHttpClient extends http.BaseClient {
  List<Map<String, dynamic>>? _data;
  List<List<Map<String, dynamic>>>? _pages;
  int _pageIndex = 0;
  int? _errorPage;
  PostgrestException? _error;
  Exception? _networkError;
  String? _rpcBody;
  PostgrestException? _rpcError;
  Exception? _rpcNetworkError;
  final requests = <Uri>[];

  void configureSuccess(List<Map<String, dynamic>> data) {
    _data = data;
    _pages = null;
    _error = null;
    _networkError = null;
  }

  void configurePages(
    List<List<Map<String, dynamic>>> pages, {
    int? errorPage,
    PostgrestException? error,
  }) {
    _pages = pages;
    _pageIndex = 0;
    _errorPage = errorPage;
    _error = error;
    _networkError = null;
  }

  void configureError(PostgrestException error) {
    _error = error;
    _errorPage = null;
    _pages = null;
    _networkError = null;
  }

  void configureNetworkError(Exception error) {
    _networkError = error;
    _error = null;
    _pages = null;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request.url);
    if (request.url.path.startsWith('/rest/v1/rpc/')) {
      if (_rpcNetworkError != null) throw _rpcNetworkError!;
      if (_rpcError != null) return _errorResponse(_rpcError!, request);
      return _stream(_rpcBody ?? _unexpected(request), 200, request: request);
    }
    if (!request.url.path.startsWith('/rest/v1/') || request.method != 'GET') {
      _unexpected(request);
    }
    if (_networkError != null) throw _networkError!;
    final pageIndex = _pageIndex++;
    if (_error != null && (_errorPage == null || _errorPage == pageIndex)) {
      return _errorResponse(_error!, request);
    }
    if (_pages != null) {
      final page = pageIndex < _pages!.length
          ? _pages![pageIndex]
          : <Map<String, dynamic>>[];
      return _stream(jsonEncode(page), 200, request: request);
    }
    final parameters = request.url.queryParameters;
    var rows = List<Map<String, dynamic>>.of(_data ?? _unexpected(request));
    final idFilter = parameters['id'];
    if (idFilter != null && idFilter.startsWith('gt.')) {
      final lastId = int.parse(idFilter.substring(3));
      rows = rows.where((row) => (row['id'] as int) > lastId).toList();
    }
    final markerFilter = parameters['modified_at'];
    if (markerFilter != null && markerFilter.startsWith('gte.')) {
      final lowerBound = DateTime.parse(markerFilter.substring(4));
      rows = rows.where((row) {
        final marker = DateTime.parse(row['modified_at'] as String);
        return !marker.isBefore(lowerBound);
      }).toList();
    }
    if (parameters['order']?.startsWith('id.asc') ?? false) {
      rows.sort((a, b) => (a['id'] as int).compareTo(b['id'] as int));
    }
    final limit = int.tryParse(parameters['limit'] ?? '');
    if (limit != null) rows = rows.take(limit).toList();
    return _stream(jsonEncode(rows), 200, request: request);
  }

  static Never _unexpected(http.BaseRequest request) =>
      throw StateError('Unexpected ${request.method} ${request.url}');

  static http.StreamedResponse _errorResponse(
    PostgrestException error,
    http.BaseRequest request,
  ) => _stream(
    jsonEncode({
      'message': error.message,
      'code': error.code ?? '',
      'details': error.details,
      'hint': error.hint,
    }),
    400,
    request: request,
  );

  static http.StreamedResponse _stream(
    String body,
    int statusCode, {
    required http.BaseRequest? request,
  }) => http.StreamedResponse(
    Stream.value(utf8.encode(body)),
    statusCode,
    request: request,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

/// Real [SupabaseClient] backed by an in-memory [_StubHttpClient].
///
/// ```dart
/// test('synchronize inserts a new city', () async {
///   final env = MockSupabaseEnvironment()
///     ..stubSelectResponse([
///       {
///         'id': 1,
///         'name': 'Campobasso',
///         'created_at': '2024-01-01T00:00:00.000',
///         'modified_at': '2024-01-01T00:00:00.000',
///       },
///     ]);
///
///   final repo = CityRepositoryImpl(supabaseClient: env.client, ...);
///   expect(await repo.prepareSync(), isA<Success<List<CityDto>>>());
/// });
/// ```
///
/// Create a fresh instance in `setUp` or directly inside each test; its client
/// is disposed when that test ends. An unconfigured environment suits local
/// tests: any request fails with a [StateError].
class MockSupabaseEnvironment {
  MockSupabaseEnvironment() {
    client = createTestSupabaseClient(_httpClient);
  }

  final _httpClient = _StubHttpClient();

  /// Real client backed by this environment's recording transport.
  late final SupabaseClient client;

  /// Request URIs in arrival order, including cursor RPC calls.
  List<Uri> get requests => List.unmodifiable(_httpClient.requests);

  /// Scripts successive pages; an exhausted script returns an empty page.
  ///
  /// [errorPage] is zero-based and fails only that page with [error].
  void stubSelectPages(
    List<List<Map<String, dynamic>>> pages, {
    int? errorPage,
    PostgrestException? error,
  }) => _httpClient.configurePages(pages, errorPage: errorPage, error: error);

  /// Configures a scalar RPC result, including malformed or null payloads.
  void stubRpcResponse(Object? value) {
    _httpClient._rpcBody = jsonEncode(value);
    _httpClient._rpcError = null;
    _httpClient._rpcNetworkError = null;
  }

  /// Configures a recoverable PostgREST RPC failure.
  void stubRpcError(PostgrestException error) {
    _httpClient._rpcError = error;
    _httpClient._rpcNetworkError = null;
  }

  /// Configures a transport exception before any RPC response.
  void stubRpcNetworkError(Exception error) {
    _httpClient._rpcNetworkError = error;
    _httpClient._rpcError = null;
  }

  /// Configures `from(table).select()` to return [data] successfully.
  void stubSelectResponse(List<Map<String, dynamic>> data) {
    _httpClient.configureSuccess(data);
  }

  /// Configures `from(table).select()` to return a [PostgrestException].
  void stubSelectError(PostgrestException error) {
    _httpClient.configureError(error);
  }

  /// Makes `from(table).select()` throw [error] before any response.
  ///
  /// `SupabaseClient.from` ignores the client's PostgREST retry options, so
  /// the SDK retries a failed GET with 1, 2 and 4 second delays. Await the
  /// result under a fake clock.
  void stubSelectNetworkError(Exception error) {
    _httpClient.configureNetworkError(error);
  }
}
