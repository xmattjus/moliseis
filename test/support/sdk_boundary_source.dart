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
const _nativeAcceptanceFile =
    'integration_test/sentry_consent_native_test.dart';

/// Finds Sentry initializations that bypass [_sentryConfigurationFile].
///
/// Production options are verified by executing `configureProductionSentry`
/// in `test/config/sentry_configuration_test.dart`; this check only pins that
/// production and native acceptance reach the SDK through it. Like
/// [findSdkBoundaryViolations], it guards representative regressions on masked
/// source and is not a Dart parser. Host tests under `test/` may build
/// isolated options and are not passed here.
List<String> findSentryConfigurationViolations(Map<String, String> sources) {
  final violations = <String>[];
  final init = RegExp(
    r'\b(?:\w+\s*\.\s*)?(?:SentryFlutter|Sentry)\s*\.\s*init\s*\(',
  );
  final productionInit = RegExp(
    r'\bSentryFlutter\s*\.\s*init\s*\(\s*configureProductionSentry\s*,',
  );
  // An arrow to a void call leaves no room for later option assignments.
  final acceptanceInit = RegExp(
    r'\bSentryFlutter\s*\.\s*init\s*\(\s*\(\s*(\w+)\s*\)\s*=>\s*'
    r'configureSentryOptions\s*\(\s*\1\s*,',
  );
  final initializer = RegExp(r'\binitializeSentry\b');
  final callback = RegExp(r'\binitializeTelemetry\s*:\s*initializeSentry\b');
  final debugArgument = RegExp(r'\bdebug\s*:');
  // The configuration may read the build mode only as the `debug` default.
  final buildMode = RegExp(
    r'\bk(?:Debug|Profile|Release)Mode\b|\bfromEnvironment\b',
  );
  final buildModeDefault = RegExp(r'\bbool\s+debug\s*=\s*kDebugMode\s*[,}]');
  final directive = RegExp(r'^\s*(?:import|export)\b[^;]*;', multiLine: true);
  // Both functions must keep the real build mode as their default.
  RegExp requiredDefault(String function) => RegExp(
    '\\bvoid\\s+$function\\s*\\([^)]*'
    r'\bbool\s+debug\s*=\s*kDebugMode\s*[,}]',
  );
  final requiredDefaults = [
    for (final function in [
      'configureProductionSentry',
      'configureSentryOptions',
    ])
      (function, requiredDefault(function)),
  ];
  var productionInits = 0;

  for (final entry in sources.entries) {
    final path = entry.key.replaceAll(r'\', '/');
    final code = maskDartCode(entry.value);
    final inits = init.allMatches(code).toList();
    if (path.startsWith('lib/')) {
      productionInits += inits.length;
      if (inits.isNotEmpty &&
          (path != _sentryConfigurationFile ||
              productionInit.allMatches(code).length != inits.length)) {
        violations.add(
          '$path: production Sentry init must be '
          'SentryFlutter.init(configureProductionSentry, ...) in '
          '$_sentryConfigurationFile',
        );
      }
      final references = initializer.allMatches(code).length;
      final callbacks = callback.allMatches(code).length;
      // The definition, and exactly one bootstrap callback in main.dart.
      final allowed = switch (path) {
        _sentryConfigurationFile => 1,
        'lib/main.dart' => 1,
        _ => 0,
      };
      if (references != allowed ||
          (path == 'lib/main.dart' && callbacks != 1)) {
        violations.add(
          '$path: initializeSentry must be defined once in '
          '$_sentryConfigurationFile and passed exactly once as '
          'initializeTelemetry in lib/main.dart',
        );
      }
      if (path == _sentryConfigurationFile) {
        // Mask comments only: string interpolations can read the build mode.
        final body = entry.value
            .replaceAllMapped(
              _stringOrComment,
              (match) => match[0]!.startsWith('/')
                  ? match[0]!.replaceAll(_nonLineBreak, ' ')
                  : match[0]!,
            )
            .replaceAll(directive, '');
        if (buildMode.allMatches(body).length !=
            buildModeDefault.allMatches(body).length) {
          violations.add(
            '$path: build mode may only be read as the default of '
            'bool debug = kDebugMode',
          );
        }
        for (final (function, pattern) in requiredDefaults) {
          if (pattern.allMatches(body).length != 1) {
            violations.add(
              '$path: $function must declare bool debug = kDebugMode',
            );
          }
        }
      }
    } else {
      if (acceptanceInit.allMatches(code).length != inits.length) {
        violations.add(
          '$path: Sentry init must be '
          '(options) => configureSentryOptions(options, ...)',
        );
      }
      if (inits.isNotEmpty && debugArgument.hasMatch(code)) {
        violations.add('$path: configureSentryOptions must not override debug');
      }
      if (path == _nativeAcceptanceFile && inits.length != 1) {
        violations.add(
          '$path: expected exactly one Sentry init, found ${inits.length}',
        );
      }
    }
  }
  if (!sources.keys.any(
    (path) => path.replaceAll(r'\', '/') == _nativeAcceptanceFile,
  )) {
    violations.add(
      '$_nativeAcceptanceFile: native consent acceptance is missing',
    );
  }
  if (productionInits != 1) {
    violations.add(
      'lib: expected exactly one production Sentry init, found '
      '$productionInits',
    );
  }
  return violations;
}
