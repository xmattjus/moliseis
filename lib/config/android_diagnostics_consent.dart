import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel(
  'it.benitomatteobercini.moliseis/diagnostics_consent',
);

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Resolves this engine's reporting eligibility from trusted stored consent.
Future<bool> resolveDiagnosticsConsent({required bool trustedOn}) async {
  if (!_isAndroid) return trustedOn;
  try {
    final decision = await _channel
        .invokeMethod<bool>('decide', trustedOn)
        .timeout(const Duration(seconds: 1));
    return trustedOn && decision == true;
  } on Object {
    // Bridge failure only establishes that this engine cannot report.
    return false;
  }
}

/// Requests Android process retirement. The caller owns bounded observation.
Future<void> retireAndroidDiagnosticsConsent() async {
  if (_isAndroid) await _channel.invokeMethod<void>('retire');
}
