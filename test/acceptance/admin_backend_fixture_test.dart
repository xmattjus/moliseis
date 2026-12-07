import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../support/admin_backend_acceptance.dart';

void main() {
  test('fixture closes after attempting cleanup for all accounts', () async {
    final failure = Exception('First submission cleanup failed');
    final failureStack = StackTrace.fromString('submission cleanup origin');
    final deletes = <Uri>[];
    var created = 0;
    final client = _CloseTrackingClient((request) async {
      if (request.method == 'POST') {
        final id = ++created;
        return http.Response('{"id":"$id","email":"$id@example.invalid"}', 200);
      }
      expect(request.method, 'DELETE');
      deletes.add(request.url);
      if (request.url.queryParameters['user_id'] == 'eq.1') {
        Error.throwWithStackTrace(failure, failureStack);
      }
      return http.Response('', 204);
    });
    final fixture = http.runWithClient(
      () => AdminBackendFixture(
        url: 'http://127.0.0.1:55421',
        publishableKey: 'fixture-only',
        serviceRoleKey: 'fixture-only',
      ),
      () => client,
    );
    await fixture.createAdmin('first');
    await fixture.createAdmin('second');

    try {
      await fixture.close();
      fail('Expected cleanup failure');
    } on Exception catch (error, stackTrace) {
      expect(error, same(failure));
      expect(stackTrace.toString(), failureStack.toString());
    }
    expect(deletes, [
      Uri.parse(
        'http://127.0.0.1:55421/rest/v1/content_submissions?user_id=eq.1',
      ),
      Uri.parse(
        'http://127.0.0.1:55421/rest/v1/content_submissions?user_id=eq.2',
      ),
      Uri.parse('http://127.0.0.1:55421/auth/v1/admin/users/2'),
    ]);
    expect(client.closed, isTrue);
  });
}

/// Records the closure of the fixture's HTTP client.
final class _CloseTrackingClient extends MockClient {
  _CloseTrackingClient(super.fn);

  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}
