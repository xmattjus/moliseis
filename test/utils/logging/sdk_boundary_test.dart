import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import '../../support/sdk_boundary_source.dart';

void main() {
  test(
    'Talker composition and all entry points use compile-time Debug guards',
    () {
      final dependencies = maskDartCode(
        File('lib/config/dependencies.dart').readAsStringSync(),
      );
      expect(
        dependencies,
        contains(
          r'final Talker? $talker = kDebugMode ? TalkerFlutter.init() : null;',
        ),
      );
      final router = maskDartCode(
        File('lib/routing/router.dart').readAsStringSync(),
      );
      expect(
        router,
        matches(
          RegExp(r'if \(kDebugMode\)\s+GoRoute\(\s+path: RoutePaths.logging,'),
        ),
      );
      expect(
        router,
        contains(r'observers: [if (kDebugMode) TalkerRouteObserver($talker!)]'),
      );
      final logger = maskDartCode(
        File('lib/utils/logging/app_logger.dart').readAsStringSync(),
      );
      expect(logger, contains('if (kDebugMode && _talker != null) {'));
      final explore = maskDartCode(
        File('lib/ui/explore/widgets/explore_screen.dart').readAsStringSync(),
      );
      expect(explore, matches(RegExp(r'if \(kDebugMode\)\s+MenuItem\(')));
      expect(explore, contains('context.pushNamed(RouteNames.logging)'));
      for (final source in [dependencies, router, logger, explore]) {
        expect(source, isNot(contains('kReleaseMode')));
      }
    },
  );

  test(
    'production and native acceptance use the shared Sentry configuration',
    () {
      final violations = findSentryConfigurationViolations({
        ...readProductionDartSources(Directory('lib')),
        ...readProductionDartSources(Directory('integration_test')),
      });
      expect(violations, isEmpty, reason: violations.join('\n'));
    },
  );

  group('Sentry configuration guard rejects', () {
    const configuration = '''
import 'package:flutter/foundation.dart' show kDebugMode;
Future<void> initializeSentry(Future<void> Function() runner) async {
  await SentryFlutter.init(configureProductionSentry, appRunner: runner);
}
void configureProductionSentry(
  SentryFlutterOptions options, {
  bool debug = kDebugMode,
}) => configureSentryOptions(options, debug: debug);
void configureSentryOptions(
  SentryFlutterOptions options, {
  bool debug = kDebugMode,
}) {
  options
    ..tracesSampleRate = debug ? 0 : 0.4
    ..replay.sessionSampleRate = 0;
}
''';
    const main = '''
Future<void> start() => bootstrapApplication(
  initializeTelemetry: initializeSentry,
  runApplication: (settings, {required reportingEnabled}) async {},
);
''';
    const acceptance = '''
Future<void> start(String dsn) => SentryFlutter.init(
  (options) => configureSentryOptions(options, dsn: dsn),
);
''';

    List<String> check(Map<String, String> overrides) =>
        findSentryConfigurationViolations({
          'lib/config/sentry_configuration.dart': configuration,
          'lib/main.dart': main,
          'integration_test/sentry_consent_native_test.dart': acceptance,
          ...overrides,
        });

    test('nothing in the approved shape', () {
      expect(check({}), isEmpty);
    });

    test('build-mode names in comments stay permitted', () {
      expect(
        check({
          'lib/config/sentry_configuration.dart':
              '// Never read kReleaseMode here; see bool debug.\n'
              '$configuration',
        }),
        isEmpty,
      );
    });

    test('missing native acceptance', () {
      final sources = {
        'lib/config/sentry_configuration.dart': configuration,
        'lib/main.dart': main,
      };
      expect(
        findSentryConfigurationViolations(sources).join('\n'),
        contains('native consent acceptance is missing'),
      );
    });

    final fixtures = <String, (Map<String, String>, String)>{
      'no production init': (
        {'lib/config/sentry_configuration.dart': 'void unused() {}'},
        'expected exactly one production Sentry init, found 0',
      ),
      'second production init elsewhere': (
        {
          'lib/ui/example.dart': '''
import 'package:sentry_flutter/sentry_flutter.dart' as telemetry;
void start() => telemetry.SentryFlutter.init(configureProductionSentry);
''',
        },
        'found 2',
      ),
      'production init with other options': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'configureProductionSentry,',
            '(options) => configureProductionSentry(SentryFlutterOptions()),',
          ),
        },
        'production Sentry init must be',
      ),
      'initializer called outside the telemetry callback': (
        {
          'lib/main.dart': main.replaceFirst(
            'Future<void> start()',
            'Future<void> early() => initializeSentry(() async {});\n'
                'Future<void> start()',
          ),
        },
        'lib/main.dart: initializeSentry must be defined once',
      ),
      'bootstrap callback replaced': (
        {
          'lib/main.dart': main.replaceFirst(
            'initializeTelemetry: initializeSentry',
            'initializeTelemetry: (runner) => runner()',
          ),
        },
        'lib/main.dart: initializeSentry must be defined once',
      ),
      'bootstrap callback passed twice': (
        {
          'lib/main.dart': main.replaceFirst(
            'Future<void> start()',
            'Future<void> other() => bootstrapApplication( '
                'initializeTelemetry: initializeSentry);\n'
                'Future<void> start()',
          ),
        },
        'lib/main.dart: initializeSentry must be defined once',
      ),
      'initializer called inside the configuration': (
        {
          'lib/config/sentry_configuration.dart':
              '$configuration\nvoid early() => initializeSentry(() async {});',
        },
        'sentry_configuration.dart: initializeSentry must be defined once',
      ),
      'build mode read inside an option': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'sessionSampleRate = 0',
            'sessionSampleRate = kDebugMode ? 0 : 1',
          ),
        },
        'build mode may only be read as the default',
      ),
      'release mode read': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'sessionSampleRate = 0',
            'sessionSampleRate = kReleaseMode ? 1 : 0',
          ),
        },
        'build mode may only be read as the default',
      ),
      'compile-time environment read': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'sessionSampleRate = 0',
            "sessionSampleRate = const bool.fromEnvironment('x') ? 1 : 0",
          ),
        },
        'build mode may only be read as the default',
      ),
      'combined build mode default': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'bool debug = kDebugMode,\n}) {',
            'bool debug = kDebugMode || kProfileMode,\n}) {',
          ),
        },
        'build mode may only be read as the default',
      ),
      'initializer used from another file': (
        {'lib/ui/example.dart': 'final start = initializeSentry;'},
        'lib/ui/example.dart: initializeSentry must be defined once',
      ),
      'acceptance init with later assignments': (
        {
          'integration_test/sentry_consent_native_test.dart': '''
Future<void> start(String dsn) => SentryFlutter.init((options) {
  configureSentryOptions(options, dsn: dsn);
  options.attachScreenshot = true;
});
''',
        },
        'Sentry init must be (options) => configureSentryOptions',
      ),
      'acceptance init configuring another object': (
        {
          'integration_test/sentry_consent_native_test.dart': acceptance
              .replaceFirst(
                'configureSentryOptions(options,',
                'configureSentryOptions(SentryFlutterOptions(),',
              ),
        },
        'Sentry init must be (options) => configureSentryOptions',
      ),
      'build mode read inside a string interpolation': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'sessionSampleRate = 0;',
            'sessionSampleRate = 0;\n'
                r'''  options.environment = '${kReleaseMode ? "a" : "b"}';''',
          ),
        },
        'build mode may only be read as the default',
      ),
      'production default debug true': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'bool debug = kDebugMode,\n}) =>',
            'bool debug = true,\n}) =>',
          ),
        },
        'configureProductionSentry must declare bool debug = kDebugMode',
      ),
      'production default debug false': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'bool debug = kDebugMode,\n}) =>',
            'bool debug = false,\n}) =>',
          ),
        },
        'configureProductionSentry must declare bool debug = kDebugMode',
      ),
      'shared default debug true': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'bool debug = kDebugMode,\n}) {',
            'bool debug = true,\n}) {',
          ),
        },
        'configureSentryOptions must declare bool debug = kDebugMode',
      ),
      'shared default debug false': (
        {
          'lib/config/sentry_configuration.dart': configuration.replaceFirst(
            'bool debug = kDebugMode,\n}) {',
            'bool debug = false,\n}) {',
          ),
        },
        'configureSentryOptions must declare bool debug = kDebugMode',
      ),
      'native acceptance without init': (
        {
          'integration_test/sentry_consent_native_test.dart':
              'Future<void> start(String dsn) async {}',
        },
        'sentry_consent_native_test.dart: expected exactly one Sentry init, '
            'found 0',
      ),
      'acceptance debug override': (
        {
          'integration_test/sentry_consent_native_test.dart': acceptance
              .replaceFirst('dsn: dsn', 'dsn: dsn, debug: false'),
        },
        'configureSentryOptions must not override debug',
      ),
    };
    for (final MapEntry(key: name, value: (overrides, expected))
        in fixtures.entries) {
      test(name, () {
        expect(check(overrides).join('\n'), contains(expected));
      });
    }

    test('inert text', () {
      expect(
        check({
          'lib/ui/example.dart': """
// initializeSentry(() async {});
const text = 'SentryFlutter.init((o) {})';
""",
        }),
        isEmpty,
      );
    });
  });

  test('manual Replay start and flush bypass the SDK boundary', () {
    final violations = findSdkBoundaryViolations({
      'lib/main.dart':
          'SentryFlutter.replay.start(); SentryFlutter.replay.flush();',
    });
    expect(violations, hasLength(1));
  });

  test('production SDK use stays within approved boundaries', () {
    final violations = findSdkBoundaryViolations(
      readProductionDartSources(Directory('lib')),
    );
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('apostrophe in a comment cannot hide executable SDK calls', () {
    final violations = findSdkBoundaryViolations({
      'lib/ui/example.dart': """
// It doesn't matter here
Sentry.captureException(error);
final value = 'example';
""",
    });

    const expected =
        'lib/ui/example.dart: direct Sentry captureException '
        'requires an approved adapter';
    expect(violations, [expected]);
  });

  test('quotes and comment markers cannot hide following SDK calls', () {
    final fixtures = {
      'block_comment': """
/* It doesn't matter: ' or " */
Sentry.captureException(error);
final value = 'example';
""",
      'comment_markers': """
final line = '// not a comment';
final block = "/* not a comment */";
Sentry.captureException(error);
""",
      'raw_single': r"""
final value = r'// raw trailing backslash\';
Sentry.captureException(error);
final other = 'example';
""",
      'raw_double': r'''
final value = r"/* raw trailing backslash\";
Sentry.captureException(error);
final other = "example";
''',
      'escaped_quotes': r"""
final value = 'it\'s // still a string';
Sentry.captureException(error);
""",
    };
    for (final entry in fixtures.entries) {
      final path = 'lib/ui/${entry.key}.dart';
      expect(findSdkBoundaryViolations({path: entry.value}), [
        '$path: direct Sentry captureException requires an approved adapter',
      ], reason: entry.key);
    }
  });

  test('SDK-looking strings and comments are ignored', () {
    final violations = findSdkBoundaryViolations({
      'lib/domain/example.dart': r"""
// It doesn't call Sentry.captureException(error);
/* 'Sentry.captureEvent(event)' and "Sentry.configureScope(callback)" */
final single = 'Sentry.captureException(error)';
final double = "Sentry.startSpan('operation', callback)";
final raw = r'/* Sentry.captureException(error) */';
final escaped = 'it\'s Sentry.captureException(error)';
final importText = "import 'package:sentry/sentry.dart';";
""",
    });
    expect(violations, isEmpty);
  });

  for (final quote in ["'", '"']) {
    for (final raw in [false, true]) {
      test('triple $quote strings mask only their contents, raw=$raw', () {
        final delimiter = '$quote$quote$quote';
        final source = [
          'final value = ${raw ? 'r' : ''}$delimiter',
          'Sentry.captureException(fake);',
          "import 'package:sentry/sentry.dart';",
          "import 'package:talker/talker.dart';",
          '// comment markers inside a string',
          '/* also string contents */',
          if (!raw) '\\$delimiter',
          if (!raw) 'Sentry.configureScope(fake);',
          if (raw) r'\',
          '$delimiter;',
          'Sentry.captureEvent(event);',
        ].join('\n');
        const expected =
            'lib/domain/example.dart: direct Sentry captureEvent '
            'requires an approved adapter';
        expect(findSdkBoundaryViolations({'lib/domain/example.dart': source}), [
          expected,
        ]);
      });
    }
  }

  test('masking retains line boundaries for imports after comments', () {
    final violations = findSdkBoundaryViolations({
      'lib/ui/example.dart':
          """
// comment marker text: /*
library example; /* comment with a line break
ending on the import line */ import
  'package:sentry/sentry.dart' as telemetry;
void report() => telemetry.Sentry.captureException(error);
"""
              .replaceAll('\n', '\r\n'),
    });
    const expected =
        'lib/ui/example.dart: direct Sentry captureException '
        'requires an approved adapter';
    expect(violations, [expected]);
  });

  test('global Talker calls reject nullable operators and spacing', () {
    const expected =
        'lib/ui/example.dart: direct global Talker use bypasses Logger.log';
    for (final call in [
      r'$talker.warning(value);',
      r'$talker!.warning(value);',
      r'$talker?.warning(value);',
      r'$talker . warning (value);',
      r'$talker ! . warning (value);',
      r'$talker ?. warning (value);',
      r'''
$talker!
 . warning(value);
''',
    ]) {
      expect(
        findSdkBoundaryViolations({
          'lib/ui/example.dart': 'void write() => $call',
        }),
        [expected],
        reason: call,
      );
    }
  });

  test('approved Talker files reject direct instance construction', () {
    final violations = findSdkBoundaryViolations({
      'lib/main.dart': '''
import 'package:talker_flutter/talker_flutter.dart';
void bypass() => Talker().error('message');
''',
      'lib/ui/core/ui/logging_screen.dart': '''
import 'package:talker_flutter/talker_flutter.dart' as diagnostics;
final extra = diagnostics.Talker();
''',
      'lib/config/dependencies.dart': '''
import 'package:talker_flutter/talker_flutter.dart';
final extra = Talker();
''',
      'lib/routing/router.dart': '''
import 'package:talker_flutter/talker_flutter.dart';
void bypass() => TalkerFlutter.init().warning('message');
''',
    });

    const constructionViolation =
        'direct Talker construction bypasses Debug composition';
    const initializationViolation =
        'Talker initialization requires Debug composition';
    expect(violations, [
      'lib/main.dart: direct Talker use requires an approved logging boundary',
      'lib/ui/core/ui/logging_screen.dart: $constructionViolation',
      'lib/config/dependencies.dart: $constructionViolation',
      'lib/routing/router.dart: $initializationViolation',
    ]);
  });

  test('approved Debug composition remains permitted', () {
    final violations = findSdkBoundaryViolations({
      'lib/config/dependencies.dart': r'''
import 'package:talker_flutter/talker_flutter.dart';
final Talker? $talker = kDebugMode ? TalkerFlutter.init() : null;
''',
      'lib/routing/router.dart': r'''
final observer = TalkerRouteObserver($talker!);
''',
    });
    expect(violations, isEmpty);
  });

  test('Talker routing references and inert text stay permitted', () {
    expect(
      findSdkBoundaryViolations({
        'lib/routing/router.dart': r'''
final observer = TalkerRouteObserver($talker!);
final viewer = LoggingScreen(talker: $talker!);
''',
        'lib/ui/example.dart': r"""
const examples = ['$talker.warning(value)', '$talker!.warning(value)',
  '$talker?.warning(value)', '$talker ! . warning (value)'];
// $talker!.warning(value);
/* $talker?.warning(value); $talker.warning(value); */
""",
      }),
      isEmpty,
    );
  });

  test('source fixtures reject aliased Sentry and direct Talker bypasses', () {
    final violations = findSdkBoundaryViolations({
      'lib/data/repositories/repository.dart': '''
        import 'package:sentry_flutter/sentry_flutter.dart' as telemetry;
        void report(Object error) => telemetry.Sentry.captureException(error);
      ''',
      'lib/data/repositories/hub_adapter.dart': '''
        import 'package:sentry/sentry.dart';
        void report(Object error) => HubAdapter().captureException(error);
      ''',
      'lib/ui/example.dart': '''
        import 'package:sentry/sentry.dart' as monitoring;
        void addContext() => monitoring.Sentry.addBreadcrumb(Breadcrumb());
        void mutateScope() => monitoring.Sentry.configureScope((scope) {});
        void trace() => monitoring.Sentry.startSpan('operation', (span) async {});
        void log() => monitoring.Sentry.logger.error('message');
        void captureEvent() => monitoring.Sentry.captureEvent(SentryEvent());
        void mutateHub() => monitoring . Sentry . currentHub;
        void bindClient() => monitoring.Sentry.bindClient(client);
        void captureWithHub() => monitoring.HubAdapter().captureException(error);
        void captureWithHubDirectly() => monitoring.Hub().captureException(error);
      ''',
      'lib/domain/example.dart': '''
        import 'package:talker_flutter/talker_flutter.dart' as diagnostics;
        final diagnostics.Talker talker = diagnostics.Talker();
        void write() => talker.error('message');
      ''',
      'lib/ui/global_talker_bypass.dart': r'''
        import 'package:moliseis/config/dependencies.dart';
        void write() => $talker.warning('message');
      ''',
      'lib/ui/string_literal.dart': '''
        const example = 'Sentry.captureException(error)';
        // Sentry.configureScope((scope) {})
      ''',
      'lib/domain/commented_import.dart': '''
        // import 'package:sentry/sentry.dart';
        const example = "import 'package:sentry/sentry.dart';";
      ''',
    });

    expect(violations, hasLength(13));
    expect(
      violations.join('\n'),
      contains('repository.dart: business code must not import the Sentry SDK'),
    );
    expect(violations.join('\n'), contains('direct Sentry addBreadcrumb'));
    expect(violations.join('\n'), contains('direct Sentry configureScope'));
    expect(violations.join('\n'), contains('direct Sentry startSpan'));
    expect(violations.join('\n'), contains('direct Sentry logger'));
    expect(violations.join('\n'), contains('direct Sentry captureEvent'));
    expect(violations.join('\n'), contains('direct Sentry currentHub'));
    expect(violations.join('\n'), contains('direct Sentry bindClient'));
    expect(
      violations.join('\n'),
      contains('lib/ui/example.dart: direct Sentry Hub construction'),
    );
    expect(
      violations.join('\n'),
      contains(
        'lib/data/repositories/hub_adapter.dart: business code must not import',
      ),
    );
    expect(violations.join('\n'), contains('direct Talker use'));
    expect(violations.join('\n'), contains('direct global Talker use'));
  });

  test('approved exceptions are scoped to specific files and operations', () {
    final violations = findSdkBoundaryViolations({
      'lib/main.dart': '''
        import 'package:sentry_flutter/sentry_flutter.dart';
        void close() => Sentry.close();
      ''',
      'lib/utils/logging/app_logger.dart': '''
        import 'package:sentry_flutter/sentry_flutter.dart';
        void emit() {
          Sentry.addBreadcrumb(Breadcrumb());
          Sentry.captureEvent(SentryEvent());
        }
      ''',
      'lib/utils/logging/run_traced_result.dart': '''
        import 'package:sentry/sentry.dart';
        void trace() => Sentry.startSpan('operation', (span) async {});
      ''',
      'lib/utils/logging/unapproved.dart': '''
        import 'package:sentry/sentry.dart';
        void report() => Sentry.captureException(StateError('unexpected'));
      ''',
      'lib/ui/example.dart': '''
        import 'package:sentry/sentry.dart';
        void mutate() => Sentry.configureScope((scope) {});
      ''',
      'lib/domain/example.dart': '''
        import 'package:talker_flutter/talker_flutter.dart';
        final talker = Talker();
      ''',
    });

    expect(violations, hasLength(3));
    expect(
      violations.join('\n'),
      contains('lib/utils/logging/unapproved.dart'),
    );
    expect(violations.join('\n'), contains('lib/ui/example.dart'));
    expect(violations.join('\n'), contains('lib/domain/example.dart'));
  });

  test('production discovery excludes generated Dart sources', () {
    final root = Directory.systemTemp.createTempSync('sdk-boundary-');
    try {
      File('${root.path}/ordinary.dart').writeAsStringSync('class Ordinary {}');
      File(
        '${root.path}/objectbox.g.dart',
      ).writeAsStringSync('class Generated {}');
      File(
        '${root.path}/event.mapper.dart',
      ).writeAsStringSync('class Generated {}');
      File(
        '${root.path}/bootstrap.init.dart',
      ).writeAsStringSync('class Generated {}');

      final sources = readProductionDartSources(root);
      expect(sources.keys, hasLength(1));
      expect(sources.keys.single, endsWith('ordinary.dart'));
    } finally {
      root.deleteSync(recursive: true);
    }
  });
}
