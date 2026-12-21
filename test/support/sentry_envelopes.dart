import 'dart:convert';
import 'dart:io';

import 'package:sentry_flutter/sentry_flutter.dart';

/// Handles [request] when it targets the Sentry API (`/api/...`).
///
/// The path is added to [requests] before the body is read, so every delivery
/// attempt is visible whatever its content. An envelope body is then added to
/// [envelopes], or an empty, unreadable envelope when it cannot be decoded.
/// Returns false for other requests, which the caller handles.
Future<bool> recordSentryRequest(
  HttpRequest request, {
  required List<String> requests,
  required List<String> envelopes,
}) async {
  final path = request.uri.path;
  if (!path.startsWith('/api/')) return false;
  requests.add(path);
  if (!path.endsWith('/envelope/')) {
    await request.drain<void>();
    return true;
  }
  try {
    var bytes = await request.fold<List<int>>([], (a, b) => a..addAll(b));
    if (bytes.length > 2 && bytes[0] == 31 && bytes[1] == 139) {
      bytes = gzip.decode(bytes);
    }
    envelopes.add(utf8.decode(bytes, allowMalformed: true));
  } on Exception {
    envelopes.add('');
  }
  return true;
}

/// Envelope items received by the native acceptance loopback transport.
///
/// `type` is `unreadable` when an envelope cannot be split into items, so
/// nothing after that point can be classified. `event` is the decoded payload
/// of an `event` item, or null when it is missing or not a JSON object.
typedef EnvelopeItem = ({String type, Map<String, dynamic>? event});

/// Splits envelopes into items: header line, then one payload line each.
///
/// Items with binary payloads that contain line breaks desynchronize the
/// split; that yields `unreadable` instead of silently skipping later items.
List<EnvelopeItem> envelopeItems(List<String> envelopes) => [
  for (final envelope in envelopes) ..._items(envelope),
];

List<EnvelopeItem> _items(String envelope) {
  const unreadable = (type: 'unreadable', event: null);
  final lines = const LineSplitter().convert(envelope);
  if (lines.isEmpty || _json(lines.first) is! Map) return [unreadable];
  final items = <EnvelopeItem>[];
  for (var i = 1; i < lines.length; i += 2) {
    final header = _json(lines[i]);
    if (header is! Map || header['type'] is! String) {
      return [...items, unreadable];
    }
    final type = header['type'] as String;
    final payload = i + 1 < lines.length ? _json(lines[i + 1]) : null;
    items.add((
      type: type,
      event: type == 'event' && payload is Map<String, dynamic>
          ? payload
          : null,
    ));
  }
  return items;
}

Object? _json(String line) {
  try {
    return jsonDecode(line);
  } on FormatException {
    return null;
  }
}

/// The event time, or null when absent or unparseable.
DateTime? eventTimestamp(Map<String, dynamic> event) =>
    switch (event['timestamp']) {
      final String value => DateTime.tryParse(value)?.toUtc(),
      final num seconds => DateTime.fromMicrosecondsSinceEpoch(
        (seconds * 1000000).round(),
        isUtc: true,
      ),
      _ => null,
    };

/// Whether [event] is a synthetic error raised through `FlutterError.onError`
/// at or after [from] (and before [until], when given), matched by its
/// sanitized type, the `FlutterError` mechanism and its timestamp.
bool isFlutterErrorProbe(
  Map<String, dynamic> event, {
  required String type,
  required DateTime from,
  DateTime? until,
}) {
  final at = eventTimestamp(event);
  if (at == null || at.isBefore(from)) return false;
  if (until != null && !at.isBefore(until)) return false;
  final values = (event['exception'] as Map?)?['values'] as List? ?? const [];
  return values.any(
    (value) =>
        value is Map &&
        value['type'] == type &&
        (value['mechanism'] as Map?)?['type'] == 'FlutterError',
  );
}

/// Events that break the revocation contract: acquired after [closedAt], when
/// the public close settled, or not classifiable against it.
///
/// Earlier events are not failures: those before the revocation request were
/// acquired while consent was ON (the positive controls require them), and
/// those between the request and [closedAt] are not judged. Non-event items
/// (sessions, client reports) are not judged either.
List<String> postCloseFailures(
  List<EnvelopeItem> items, {
  required DateTime closedAt,
}) {
  final failures = <String>[];
  for (final item in items) {
    if (item.type == 'unreadable') {
      failures.add('unreadable envelope');
    } else if (item.type == 'event') {
      final event = item.event;
      final at = event == null ? null : eventTimestamp(event);
      if (event == null) {
        failures.add('undecodable event payload');
      } else if (at == null) {
        failures.add('event ${event['event_id']} without a readable timestamp');
      } else if (at.isAfter(closedAt)) {
        failures.add('event ${event['event_id']} after close');
      }
    }
  }
  return failures;
}

/// Raises an automatic and an explicit synthetic report while consent is OFF,
/// waits [window] and returns what shows that reporting was not silent.
///
/// Any request in [requests] fails, whatever its content: with consent OFF,
/// the delivery attempt is the evidence. Observes only the loopback
/// transport: native acquisition that is cached or sent to another endpoint
/// is outside this check.
Future<List<String>> silentPhaseFailures(
  List<String> requests, {
  required void Function() raiseAutomatic,
  required Future<SentryId> Function() captureExplicit,
  required Duration window,
}) async {
  raiseAutomatic();
  final explicit = await captureExplicit();
  await Future<void>.delayed(window);
  return [
    if (explicit != const SentryId.empty()) 'explicit capture accepted',
    for (final path in requests) 'received request $path',
  ];
}
