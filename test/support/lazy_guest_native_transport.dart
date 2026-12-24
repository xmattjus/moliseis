import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_native_transport.dart';
import 'mock_gotrue_client.dart';

/// Holds Auth and upload preparation responses at the SDK HTTP boundary.
final class LazyGuestNativeTransport {
  LazyGuestNativeTransport({this.allowGuestSignup = false});

  final bool allowGuestSignup;

  static final User guest = makeAuthUser(
    id: AdminNativeTransport.original,
    isAnonymous: true,
  );
  static final User admin = makeAuthUser(
    id: AdminNativeTransport.successor,
    isAdmin: true,
  );

  static Map<String, dynamic> session(User user) =>
      makeAuthSession(user, refreshToken: 'fixture-refresh').toJson();

  static String label(String? id) => switch (id) {
    AdminNativeTransport.original => 'A',
    AdminNativeTransport.successor => 'B',
    null => 'none',
    _ => 'unknown',
  };

  final catalog = AdminNativeTransport();

  /// Every SDK request in arrival order, with the headers it was sent with.
  final received = <http.Request>[];
  final loginEntered = Completer<void>();
  final releaseLogin = Completer<void>();
  final releaseSignup = Completer<void>();
  final preparationEntered = Completer<void>();
  final releasePreparation = Completer<void>();
  final attempts = <(String, String)>[];
  int anonymousSignups = 0;
  final logoutPrincipals = <String>[];
  String? submissionId;
  late final http.Client client = MockClient(_respond);

  Future<http.Response> _respond(http.Request request) async {
    received.add(request);
    http.Response json(Object? body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (request.url.host != AdminNativeTransport.host) {
      return await _catalogResponse(request);
    }
    switch (request.url.path) {
      case '/auth/v1/token'
          when request.url.queryParameters['grant_type'] == 'password':
        loginEntered.complete();
        await releaseLogin.future.timeout(const Duration(seconds: 60));
        return allowGuestSignup
            ? json(jsonDecode(catalog.sessionJson(admin.id)))
            : json(session(admin));
      case '/auth/v1/signup':
        anonymousSignups++;
        if (!allowGuestSignup || anonymousSignups != 1) {
          return json({'message': 'Unexpected guest signup'}, 400);
        }
        await releaseSignup.future.timeout(const Duration(seconds: 60));
        return json(session(guest));
      case '/auth/v1/logout' when allowGuestSignup && request.method == 'POST':
        logoutPrincipals.add(_principal(request));
        return http.Response('', 204);
      case '/auth/v1/user':
        if (_principal(request) != 'B') {
          return json({'message': 'Unexpected user lookup'}, 400);
        }
        return json(admin.toJson());
      case '/functions/v1/prepare-cloudinary-upload':
        attempts.add(('prepare', _principal(request)));
        preparationEntered.complete();
        await releasePreparation.future.timeout(const Duration(seconds: 60));
        return json({
          'outcome': 'duplicate',
          'asset': {
            'secure_url': 'https://assets.example.invalid/fixture.png',
            'width': 1,
            'height': 1,
            'mime_type': 'image/png',
            'duration_seconds': null,
          },
        });
      case '/functions/v1/submit-content':
        attempts.add(('submit', _principal(request)));
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        submissionId = body['client_submission_id'] as String;
        return json({'submission_id': 1, 'replayed': false});
      default:
        return await _catalogResponse(request);
    }
  }

  Future<http.Response> _catalogResponse(http.Request request) async {
    // MockClient gives its handler a finalized request.
    final forwarded = http.Request(request.method, request.url)
      ..headers.addAll(request.headers)
      ..bodyBytes = request.bodyBytes;
    return await http.Response.fromStream(await catalog.client.send(forwarded));
  }

  String _principal(http.Request request) {
    final header = request.headers['authorization'];
    if (header == null || !header.startsWith('Bearer ')) return 'none';
    try {
      return label(
        decodeJwt(header.substring('Bearer '.length)).payload.claims['sub']
            as String?,
      );
    } on FormatException {
      return 'unknown';
    }
  }
}
