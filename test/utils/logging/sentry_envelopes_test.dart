import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../../support/sentry_envelopes.dart';

// Deterministic fixtures for the native acceptance verdicts, which otherwise
// run only on a device or simulator.
void main() {
  final revocationAt = DateTime.utc(2026, 12, 21, 10);
  final closedAt = revocationAt.add(const Duration(seconds: 2));

  String envelope(List<(String, String)> items) => [
    jsonEncode({'event_id': 'e'}),
    for (final (header, payload) in items) ...[header, payload],
  ].join('\n');

  String event(
    String id, {
    Object? timestamp,
    String type = 'StateError',
    String mechanism = 'FlutterError',
  }) => jsonEncode({
    'event_id': id,
    'timestamp': ?timestamp,
    'exception': {
      'values': [
        {
          'type': type,
          'mechanism': {'type': mechanism},
        },
      ],
    },
  });

  final eventHeader = jsonEncode({'type': 'event'});
  String at(DateTime time) => time.toIso8601String();

  group('envelopeItems', () {
    test('decodes event items and keeps other item types', () {
      final items = envelopeItems([
        envelope([
          (eventHeader, event('a', timestamp: at(revocationAt))),
          (jsonEncode({'type': 'session'}), jsonEncode({'sid': 's'})),
        ]),
      ]);
      expect(items.map((i) => i.type), ['event', 'session']);
      expect(items.first.event!['event_id'], 'a');
    });

    test('marks undecodable or missing event payloads', () {
      final items = envelopeItems([
        envelope([(eventHeader, 'not json')]),
        '${jsonEncode({'event_id': 'e'})}\n$eventHeader',
      ]);
      expect(items.map((i) => (i.type, i.event)), [
        ('event', null),
        ('event', null),
      ]);
    });

    test('marks envelopes that cannot be split', () {
      expect(envelopeItems(['binary']).single.type, 'unreadable');
      final desynchronized = envelopeItems([
        envelope([
          (jsonEncode({'type': 'attachment'}), 'line one'),
          ('line two', eventHeader),
        ]),
      ]);
      expect(desynchronized.map((i) => i.type), ['attachment', 'unreadable']);
    });
  });

  test('eventTimestamp reads strings and seconds only', () {
    expect(eventTimestamp({'timestamp': at(revocationAt)}), revocationAt);
    expect(
      eventTimestamp({'timestamp': revocationAt.millisecondsSinceEpoch / 1000}),
      revocationAt,
    );
    expect(eventTimestamp({}), isNull);
    expect(eventTimestamp({'timestamp': 'yesterday'}), isNull);
  });

  group('isFlutterErrorProbe', () {
    final probeAt = revocationAt;
    Map<String, dynamic> probe(
      DateTime time, {
      String type = 'UnsupportedError',
      String mechanism = 'FlutterError',
    }) =>
        jsonDecode(
              event('p', timestamp: at(time), type: type, mechanism: mechanism),
            )
            as Map<String, dynamic>;

    test('matches type, mechanism and the emission window', () {
      expect(
        isFlutterErrorProbe(
          probe(probeAt),
          type: 'UnsupportedError',
          from: probeAt,
        ),
        isTrue,
      );
    });

    test('accepts the same type acquired before the synthetic emission', () {
      final earlier = probe(probeAt.subtract(const Duration(seconds: 1)));
      expect(
        isFlutterErrorProbe(earlier, type: 'UnsupportedError', from: probeAt),
        isFalse,
      );
    });

    test('rejects other types, mechanisms and the window end', () {
      expect(
        isFlutterErrorProbe(
          probe(probeAt, type: 'StateError'),
          type: 'UnsupportedError',
          from: probeAt,
        ),
        isFalse,
      );
      expect(
        isFlutterErrorProbe(
          probe(probeAt, mechanism: 'generic'),
          type: 'UnsupportedError',
          from: probeAt,
        ),
        isFalse,
      );
      expect(
        isFlutterErrorProbe(
          probe(probeAt),
          type: 'UnsupportedError',
          from: probeAt,
          until: probeAt,
        ),
        isFalse,
      );
    });
  });

  group('postCloseFailures', () {
    List<String> failures(List<(String, String)> items) =>
        postCloseFailures(envelopeItems([envelope(items)]), closedAt: closedAt);

    test('accepts events acquired before revocation or during close', () {
      expect(
        failures([
          (
            eventHeader,
            event(
              'before',
              timestamp: at(revocationAt.subtract(const Duration(seconds: 1))),
            ),
          ),
          (
            eventHeader,
            event(
              'during',
              timestamp: at(revocationAt.add(const Duration(seconds: 1))),
            ),
          ),
          (eventHeader, event('at-close', timestamp: at(closedAt))),
          (jsonEncode({'type': 'session'}), jsonEncode({'sid': 's'})),
        ]),
        isEmpty,
      );
    });

    test('rejects events after close settled', () {
      expect(
        failures([
          (
            eventHeader,
            event(
              'late',
              timestamp: at(closedAt.add(const Duration(milliseconds: 1))),
            ),
          ),
        ]),
        ['event late after close'],
      );
    });

    test('rejects events it cannot classify', () {
      expect(
        failures([
          (eventHeader, event('none')),
          (eventHeader, event('bad', timestamp: 'yesterday')),
          (eventHeader, 'not json'),
        ]),
        [
          'event none without a readable timestamp',
          'event bad without a readable timestamp',
          'undecodable event payload',
        ],
      );
      expect(postCloseFailures(envelopeItems(['binary']), closedAt: closedAt), [
        'unreadable envelope',
      ]);
    });
  });

  // A real loopback collector, as in native acceptance.
  group('loopback telemetry', () {
    const envelopePath = '/api/1/envelope/';
    late HttpServer server;
    late List<String> requests;
    late List<String> envelopes;

    setUp(() async {
      requests = [];
      envelopes = [];
      server = (await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
        ..listen((request) async {
          final handled = await recordSentryRequest(
            request,
            requests: requests,
            envelopes: envelopes,
          );
          if (!handled) request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        });
    });
    tearDown(() => server.close(force: true));

    Future<void> post(String path, List<int> body) async {
      final client = HttpClient();
      try {
        final request = await client.post('127.0.0.1', server.port, path);
        request.add(body);
        await (await request.close()).drain<void>();
      } finally {
        client.close();
      }
    }

    final headerOnly = utf8.encode(jsonEncode({'event_id': 'e'}));
    final malformed = utf8.encode('binary');
    const undecodable = [31, 139, 0, 1, 2];

    test('records every Sentry request before decoding it', () async {
      await post(envelopePath, headerOnly);
      await post(envelopePath, malformed);
      await post(envelopePath, undecodable);
      expect(requests, [envelopePath, envelopePath, envelopePath]);
      expect(envelopes, hasLength(3));
      expect(envelopes.last, isEmpty);
      expect(envelopeItems(envelopes).map((item) => item.type), [
        'unreadable',
        'unreadable',
      ]);
    });

    test('leaves other requests to the caller', () async {
      await post('/disabled', headerOnly);
      expect(requests, isEmpty);
      expect(envelopes, isEmpty);
    });

    group('silentPhaseFailures', () {
      Future<List<String>> silent({
        List<int>? body,
        Duration delay = Duration.zero,
        SentryId explicit = const SentryId.empty(),
      }) => silentPhaseFailures(
        requests,
        raiseAutomatic: () {
          if (body != null) {
            unawaited(
              Future<void>.delayed(delay, () => post(envelopePath, body)),
            );
          }
        },
        captureExplicit: () async => explicit,
        window: const Duration(milliseconds: 300),
      );

      test('accepts no request', () async {
        expect(await silent(), isEmpty);
      });

      final rejected = {
        'header-only envelope': headerOnly,
        'malformed envelope': malformed,
        'body that cannot be decoded': undecodable,
        'event envelope': utf8.encode(envelope([(eventHeader, event('a'))])),
      };
      for (final MapEntry(key: name, value: body) in rejected.entries) {
        test('rejects a $name', () async {
          expect(await silent(body: body), ['received request $envelopePath']);
        });
      }

      test('waits the window for late deliveries', () async {
        expect(
          await silent(
            body: headerOnly,
            delay: const Duration(milliseconds: 50),
          ),
          ['received request $envelopePath'],
        );
      });

      test('rejects an accepted capture', () async {
        expect(await silent(explicit: SentryId.newId()), [
          'explicit capture accepted',
        ]);
      });
    });
  });
}
