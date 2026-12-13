part of 'package:moliseis/utils/logging/log_event.dart';

/// Fired when ObjectBox fails to initialize at startup.
class LocalPersistenceInitFailed extends LogEvent {
  const LocalPersistenceInitFailed();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.critical;

  @override
  String get name => 'local_persistence_init_failed';
}

/// Fired when the settings store fails to initialise from ObjectBox.
class LocalPersistenceSettingsInitFailed extends LogEvent {
  const LocalPersistenceSettingsInitFailed();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.error;

  @override
  String get name => 'local_persistence_settings_init_failed';
}

/// Records a cleanup failure without the name of any private file or directory.
class LegacySubmissionStagingCleanupFailed extends LogEvent {
  const LegacySubmissionStagingCleanupFailed({
    required this.target,
    required this.reason,
    this.osCode,
  });

  final String target;
  final String reason;
  final int? osCode;

  @override
  Map<String, Object?> get data => {
    'target': target,
    'reason': reason,
    if (osCode != null) 'os_code': osCode,
  };

  @override
  AppLogLevel get level => AppLogLevel.warning;

  @override
  String get name => 'legacy_submission_staging_cleanup_failed';
}
