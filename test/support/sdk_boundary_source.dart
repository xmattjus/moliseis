import 'dart:io';

final _stringOrComment = RegExp(
  r'//[^\r\n]*|/\*[\s\S]*?\*/'
  r"|r'''[\s\S]*?'''"
  r'|r"""[\s\S]*?"""'
  r"|'''(?:\\[\s\S]|(?!''')[^\\])*'''"
  r'|"""(?:\\[\s\S]|(?!""")[^\\])*"""'
  r"|r'[^'\r\n]*'"
  r'|r"[^"\r\n]*"'
  r"|'(?:\\[^\r\n]|[^'\\\r\n])*'"
  r'|"(?:\\[^\r\n]|[^"\\\r\n])*"',
);
final _nonLineBreak = RegExp(r'[^\r\n]');

/// Masks Dart strings and comments while preserving source offsets and lines.
String maskDartCode(String source) => source.replaceAllMapped(
  _stringOrComment,
  (match) => match[0]!.replaceAll(_nonLineBreak, ' '),
);

/// Finds direct Sentry and Talker SDK use outside the approved boundaries.
///
/// This is a source-level regression gate, not a Dart parser. It deliberately
/// recognizes the SDK's static capture/configuration APIs and imports of the
/// Talker package; it cannot prove the behavior of dynamically obtained
/// objects or arbitrary wrapper APIs.
List<String> findSdkBoundaryViolations(Map<String, String> sources) {
  final violations = <String>[];
  final sentryImport = RegExp(
    r'''^\s*import\s+['"]package:sentry(?:_flutter|_supabase)?/[^'"]+['"](?:\s+as\s+(\w+))?''',
    multiLine: true,
  );
  final directSentryApi = RegExp(
    r'\b(Sentry)\s*\.\s*(capture\w*|addBreadcrumb|configureScope|withScope|currentHub|bindClient|startTransaction|startSpan\w*|logger|setUser|setTag|setExtra|setContext)\b',
  );
  final aliasedSentryApi = RegExp(
    r'\b(\w+)\s*\.\s*Sentry\s*\.\s*(capture\w*|addBreadcrumb|configureScope|withScope|currentHub|bindClient|startTransaction|startSpan\w*|logger|setUser|setTag|setExtra|setContext)\b',
  );
  final hubAdapterConstruction = RegExp(
    r'\b(?:(\w+)\s*\.\s*)?Hub(?:Adapter)?\s*\(',
  );
  final talkerImport = RegExp(
    r'''^\s*import\s+['"]package:talker(?:_flutter)?/[^'"]+['"]''',
    multiLine: true,
  );
  final directGlobalTalkerUse = RegExp(r'\$talker\s*[!?]?\s*\.\s*\w+\s*\(');
  final directTalkerConstruction = RegExp(r'\b(?:\w+\s*\.\s*)?Talker\s*\(');
  final talkerFlutterInitialization = RegExp(
    r'\bTalkerFlutter\s*\.\s*init\s*\(',
  );
  final manualReplay = RegExp(r'\bSentryFlutter\s*\.\s*replay\b');
  const allowedSentryOperations = <String, Set<String>>{
    'lib/main.dart': {'close'},
    'lib/utils/logging/app_logger.dart': {'captureEvent', 'addBreadcrumb'},
    'lib/utils/logging/run_traced_result.dart': {'startSpan'},
  };
  const allowedTalkerFiles = <String>{
    'lib/config/dependencies.dart',
    'lib/routing/router.dart',
    'lib/ui/core/ui/logging_screen.dart',
    'lib/utils/logging/app_logger.dart',
    'lib/utils/logging/app_log_level_mapper.dart',
  };

  for (final entry in sources.entries) {
    final path = entry.key.replaceAll(r'\', '/');
    final source = entry.value;
    // Keep lines and offsets for import matching.
    // shortcut: interpolation code is masked, use an analyzer if needed.
    final code = maskDartCode(source);
    if (manualReplay.hasMatch(code)) {
      violations.add(
        '$path: application code must not access the Replay controller',
      );
    }
    final importSource = source.replaceAllMapped(_stringOrComment, (match) {
      final token = match[0]!;
      return token.startsWith('//') || token.startsWith('/*')
          ? token.replaceAll(_nonLineBreak, ' ')
          : token;
    });
    bool isCodeImport(RegExpMatch match) =>
        code.substring(match.start, match.end).trimLeft().startsWith('import');
    final sentryImports = sentryImport
        .allMatches(importSource)
        .where(isCodeImport)
        .toList();
    final importedAliases = sentryImports
        .map((match) => match.group(1))
        .whereType<String>()
        .toSet();
    final hasUnaliasedSentryImport = sentryImports.any(
      (match) => match.group(1) == null,
    );
    final isBusinessLayer =
        path.startsWith('lib/domain/') ||
        path.startsWith('lib/data/repositories/');
    final importsSentryFromBusinessLayer =
        isBusinessLayer && sentryImports.isNotEmpty;
    final apiOperations = <String>{
      ...directSentryApi.allMatches(code).map((match) => match.group(2)!),
      ...aliasedSentryApi
          .allMatches(code)
          .where((match) => importedAliases.contains(match.group(1)))
          .map((match) => match.group(2)!),
    };
    if (importsSentryFromBusinessLayer) {
      violations.add('$path: business code must not import the Sentry SDK');
    }
    final constructsSentryHubAdapter = hubAdapterConstruction
        .allMatches(code)
        .any((match) {
          final prefix = match.group(1);
          return prefix == null
              ? hasUnaliasedSentryImport
              : importedAliases.contains(prefix);
        });
    if (constructsSentryHubAdapter) {
      violations.add(
        '$path: direct Sentry Hub construction bypasses the logging boundary',
      );
    }
    for (final operation in apiOperations) {
      final allowed = allowedSentryOperations[path];
      if (!importsSentryFromBusinessLayer &&
          (allowed == null || !allowed.contains(operation))) {
        violations.add(
          '$path: direct Sentry $operation requires an approved adapter',
        );
      }
    }

    if (!allowedTalkerFiles.contains(path) &&
        talkerImport.allMatches(importSource).any(isCodeImport)) {
      violations.add(
        '$path: direct Talker use requires an approved logging boundary',
      );
    }
    if (directGlobalTalkerUse.hasMatch(code)) {
      violations.add('$path: direct global Talker use bypasses Logger.log');
    }
    if (allowedTalkerFiles.contains(path) &&
        directTalkerConstruction.hasMatch(code)) {
      violations.add(
        '$path: direct Talker construction bypasses Debug composition',
      );
    }
    if (path != 'lib/config/dependencies.dart' &&
        talkerFlutterInitialization.hasMatch(code)) {
      violations.add('$path: Talker initialization requires Debug composition');
    }
  }
  return violations;
}

/// Reads Dart sources under [root] and applies [findSdkBoundaryViolations].
Map<String, String> readProductionDartSources(Directory root) => {
  for (final file in root.listSync(recursive: true).whereType<File>())
    if (file.path.endsWith('.dart') && !_isGeneratedDart(file.path))
      file.path.replaceAll(r'\', '/'): file.readAsStringSync(),
};

bool _isGeneratedDart(String path) {
  const generatedSuffixes = ['.g.dart', '.mapper.dart', '.init.dart'];
  return generatedSuffixes.any(path.endsWith);
}

const _sentryConfigurationFile = 'lib/config/sentry_configuration.dart';

/// Finds Sentry initializations or protected option assignments that bypass
/// [_sentryConfigurationFile].
///
/// Scans `lib/` and `integration_test/` sources. Like
/// [findSdkBoundaryViolations], this guards representative regressions on
/// masked source; it is not a Dart parser. Host tests under `test/` may build
/// isolated options and are not passed here.
List<String> findSentryConfigurationViolations(Map<String, String> sources) {
  final violations = <String>[];
  final init = RegExp(
    r'\b(?:\w+\s*\.\s*)?(?:SentryFlutter|Sentry)\s*\.\s*init\s*\(',
  );
  final protectedAssignment = RegExp(
    r'\.\s*(replay\s*\.\s*(?:sessionSampleRate|onErrorSampleRate)|'
    'sendDefaultPii|enablePrintBreadcrumbs|attachScreenshot|'
    'attachViewHierarchy|beforeSend|beforeSendTransaction|traceLifecycle|'
    r'tracesSampleRate|tracesSampler)\s*=(?!=)',
  );
  final sharedCall = RegExp(r'\bconfigureSentryOptions\s*\(');
  final debugArgument = RegExp(r'\bdebug\s*:');
  final callback = RegExp(r'\binitializeTelemetry\s*:');
  var productionInits = 0;

  for (final entry in sources.entries) {
    final path = entry.key.replaceAll(r'\', '/');
    final code = maskDartCode(entry.value);
    final production = path.startsWith('lib/');
    if (path != _sentryConfigurationFile) {
      for (final match in protectedAssignment.allMatches(code)) {
        final option = match.group(1)!.replaceAll(RegExp(r'\s'), '');
        violations.add(
          '$path: protected Sentry option $option '
          'must be set only in $_sentryConfigurationFile',
        );
      }
    }
    for (final match in sharedCall.allMatches(code)) {
      final call = code.substring(match.start, _argumentEnd(code, match.end));
      if (debugArgument.hasMatch(call)) {
        violations.add('$path: configureSentryOptions must not override debug');
      }
    }
    for (final match in init.allMatches(code)) {
      final call = code.substring(match.start, _argumentEnd(code, match.end));
      if (!sharedCall.hasMatch(call)) {
        violations.add('$path: Sentry init must use configureSentryOptions');
      }
      if (!production) continue;
      productionInits++;
      final insideCallback = callback.allMatches(code).any((arg) {
        final end = _argumentEnd(code, arg.end, stopAtComma: true);
        return arg.end <= match.start && match.start < end;
      });
      if (path != 'lib/main.dart' || !insideCallback) {
        violations.add(
          '$path: Sentry init must stay inside the initializeTelemetry '
          'callback in lib/main.dart',
        );
      }
    }
  }
  if (productionInits > 1) {
    violations.add(
      'lib: expected one production Sentry init, found $productionInits',
    );
  }
  return violations;
}

/// Returns the offset that closes the bracket opened before [start], or, with
/// [stopAtComma], the end of the argument expression starting at [start].
int _argumentEnd(String code, int start, {bool stopAtComma = false}) {
  var depth = 0;
  for (var i = start; i < code.length; i++) {
    final char = code[i];
    if ('([{'.contains(char)) {
      depth++;
    } else if (')]}'.contains(char)) {
      if (depth == 0) return i;
      depth--;
    } else if (stopAtComma && char == ',' && depth == 0) {
      return i;
    }
  }
  return code.length;
}
