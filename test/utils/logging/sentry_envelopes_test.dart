import 'dart:convert';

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

  group('silentPhaseFailures', () {
    Future<List<String>> run({
      bool emit = false,
      SentryId explicit = const SentryId.empty(),
    }) {
      final envelopes = <String>[];
      return silentPhaseFailures(
        envelopes,
        raiseAutomatic: () {
          if (emit) envelopes.add(envelope([(eventHeader, event('a'))]));
        },
        captureExplicit: () async => explicit,
        window: Duration.zero,
      );
    }

    test('accepts silent reporting', () async {
      expect(await run(), isEmpty);
    });

    test('waits the window for late deliveries', () async {
      final envelopes = <String>[];
      final failures = await silentPhaseFailures(
        envelopes,
        raiseAutomatic: () => Future<void>.delayed(
          const Duration(milliseconds: 20),
          () => envelopes.add(envelope([(eventHeader, event('a'))])),
        ),
        captureExplicit: () async => const SentryId.empty(),
        window: const Duration(milliseconds: 200),
      );
      expect(failures, ['received event']);
    });

    test('rejects an envelope or an accepted capture', () async {
      expect(await run(emit: true), ['received event']);
      expect(await run(explicit: SentryId.newId()), [
        'explicit capture accepted',
      ]);
    });
  });
}
