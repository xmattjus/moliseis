import 'dart:io';

import 'package:moliseis/utils/logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Retires the two former staging trees during startup. Missing trees are
/// already clean, so another startup can retry without a migration flag.
Future<void> cleanupLegacySubmissionStaging({
  required Logger logger,
  Future<Directory> Function() getSupportDirectory =
      getApplicationSupportDirectory,
  Future<void> Function(Directory directory)? deleteDirectory,
}) async {
  final Directory support;
  try {
    support = await getSupportDirectory();
    final type = _type(support.path);
    if (type == FileSystemEntityType.notFound) return;
    if (type != FileSystemEntityType.directory) {
      _unexpectedType(logger, 'application_support');
      return;
    }
  } on Exception catch (error) {
    _logFailure(logger, 'application_support', error);
    return;
  }

  for (final (segment, target) in [
    ('content_submission', 'public'),
    ('admin_submission', 'admin'),
  ]) {
    final parent = p.join(support.path, segment);
    final staged = p.join(parent, 'staged');
    try {
      final parentType = _type(parent);
      if (parentType == FileSystemEntityType.notFound) continue;
      if (parentType != FileSystemEntityType.directory) {
        _unexpectedType(logger, target);
        continue;
      }
      switch (_type(staged)) {
        case FileSystemEntityType.notFound:
          break;
        case FileSystemEntityType.link:
          await Link(staged).delete();
        case FileSystemEntityType.directory:
          final directory = Directory(staged);
          if (deleteDirectory == null) {
            // Dart's recursive delete removes child links themselves.
            await directory.delete(recursive: true);
          } else {
            await deleteDirectory(directory);
          }
        case FileSystemEntityType.file:
        case FileSystemEntityType.pipe:
        case FileSystemEntityType.unixDomainSock:
          _unexpectedType(logger, target);
      }
    } on PathNotFoundException {
      // Another startup owner may already have removed this tree.
    } on FileSystemException catch (error) {
      _logFailure(logger, target, error);
    }
  }
}

FileSystemEntityType _type(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false);

void _unexpectedType(Logger logger, String target) => logger.log(
  LegacySubmissionStagingCleanupFailed(
    target: target,
    reason: 'unexpected_type',
  ),
);

void _logFailure(Logger logger, String target, Exception error) => logger.log(
  // FileSystemException and platform errors can include private paths.
  LegacySubmissionStagingCleanupFailed(
    target: target,
    reason: error.runtimeType.toString(),
    osCode: error is FileSystemException ? error.osError?.errorCode : null,
  ),
);
