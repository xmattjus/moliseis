part of 'package:moliseis/utils/logging/log_event.dart';

/// Fired when an entry has been added to a cache.
class CacheEntryAdded extends LogEvent {
  /// Creates an event when an entry with [key] has been added to [cache].
  /// Also registers when the entry has been added to the cache with [addedAt].
  const CacheEntryAdded({
    required this.cache,
    required this.key,
    required this.addedAt,
  });

  final String cache;
  final String key;
  final DateTime addedAt;

  @override
  Map<String, Object?> get data => {
    'cache': cache,
    'key': key,
    'addedAt': addedAt.toUtc(),
  };

  @override
  AppLogLevel get level => AppLogLevel.debug;

  @override
  String get name => 'cache_entry_added';
}

/// Fired when an entry has been retrieved from a cache.
class CacheEntryFetched extends LogEvent {
  /// Creates an event when an entry with [key] has been retrieved from [cache].
  const CacheEntryFetched({required this.cache, required this.key});

  final String cache;
  final String key;

  @override
  Map<String, Object?> get data => {'cache': cache, 'key': key};

  @override
  AppLogLevel get level => AppLogLevel.debug;

  @override
  String get name => 'cache_entry_fetched';
}

/// Fired when an entry has been evicted from a cache.
class CacheEntryEvicted extends LogEvent {
  /// Creates an event when an entry with [key] has been evicted from [cache].
  /// Also registers when the entry has been added to the cache
  /// with [fetchedAt].
  const CacheEntryEvicted({
    required this.cache,
    required this.key,
    required this.fetchedAt,
  });

  final String cache;
  final String key;
  final DateTime fetchedAt;

  @override
  Map<String, Object?> get data => {
    'cache': cache,
    'key': key,
    'fetchedAt': fetchedAt.toUtc(),
  };

  @override
  AppLogLevel get level => AppLogLevel.debug;

  @override
  String get name => 'cache_entry_evicted';
}

/// The client boundary at which confirmation became unavailable.
enum CloudinaryFailureStage { preflight, preparation, upload, response }

/// Controlled diagnostic causes, never arbitrary exception text.
enum CloudinaryFailureCategory {
  http,
  timeout,
  transport,
  invalidResponse,
  fileRead,
  validation,
  preparation,

  /// The request was refused locally because its bound identity is not
  /// current; nothing was sent.
  identity,
  unexpected,
}

/// A terminal client non-success, without asserting remote asset absence.
class CloudinaryRequestFailed extends LogEvent {
  const CloudinaryRequestFailed({
    required this.stage,
    required this.category,
    this.statusCode,
  });

  final CloudinaryFailureStage stage;
  final CloudinaryFailureCategory category;
  final int? statusCode;

  @override
  Map<String, Object?> get data => {
    'stage': stage.name,
    'category': category.name,
    if (statusCode != null && statusCode! >= 100 && statusCode! <= 599)
      'status_code': statusCode,
  };
  @override
  AppLogLevel get level => AppLogLevel.error;
  @override
  String get name => 'cloudinary_request_failed';
}

/// An intermediate recoverable attempt, owned by the existing retry loop.
class CloudinaryUploadRetry extends LogEvent {
  const CloudinaryUploadRetry({
    required this.category,
    required this.attempt,
    this.statusCode,
  });
  final CloudinaryFailureCategory category;
  final int attempt;
  final int? statusCode;
  @override
  Map<String, Object?> get data => {
    'category': category.name,
    'attempt': attempt.clamp(1, 3),
    if (statusCode != null && statusCode! >= 100 && statusCode! <= 599)
      'status_code': statusCode,
  };
  @override
  AppLogLevel get level => AppLogLevel.debug;
  @override
  String get name => 'cloudinary_upload_retry';
}

/// Routine operation admission, independent of whether a POST is needed.
class CloudinaryRequestStarted extends LogEvent {
  const CloudinaryRequestStarted();
  @override
  Map<String, Object?> get data => const {};
  @override
  AppLogLevel get level => AppLogLevel.debug;
  @override
  String get name => 'cloudinary_request_started';
}

/// A validated POST response that does not indicate asset reuse.
class CloudinaryUploadCompleted extends LogEvent {
  const CloudinaryUploadCompleted();
  @override
  Map<String, Object?> get data => const {};
  @override
  AppLogLevel get level => AppLogLevel.info;
  @override
  String get name => 'cloudinary_upload_completed';
}

/// Deliberate cancellation is a normal client outcome.
class CloudinaryUploadCancelled extends LogEvent {
  const CloudinaryUploadCancelled();
  @override
  Map<String, Object?> get data => const {};
  @override
  AppLogLevel get level => AppLogLevel.info;
  @override
  String get name => 'cloudinary_upload_cancelled';
}

/// Only preparation reuse establishes that no binary POST occurred.
enum CloudinaryReuseSource { preparation, response }

/// A validated existing asset, preserving how it was discovered.
class CloudinaryDuplicateDetected extends LogEvent {
  const CloudinaryDuplicateDetected({required this.source});
  final CloudinaryReuseSource source;
  @override
  Map<String, Object?> get data => {'source': source.name};
  @override
  AppLogLevel get level => AppLogLevel.info;
  @override
  String get name => 'cloudinary_duplicate_detected';
}

/// Fired when an image sharing attempt fails.
class ImageSharingFailed extends LogEvent {
  /// Creates an event for a failed image sharing attempt.
  const ImageSharingFailed();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.warning;

  @override
  String get name => 'image_sharing_failed';
}

/// Fired when a reverse geocoding fetch failed.
class ReverseGeocodingFetchFailed extends LogEvent {
  /// Creates an event for a failed reverse-geocode lookup
  /// at [latitude], [longitude].
  const ReverseGeocodingFetchFailed({
    required this.latitude,
    required this.longitude,
  });

  /// Latitude coordinate of the failed geocoding request.
  final double latitude;

  /// Longitude coordinate of the failed geocoding request.
  final double longitude;

  @override
  Map<String, Object?> get data => {
    'latitude': latitude,
    'longitude': longitude,
  };

  @override
  AppLogLevel get level => AppLogLevel.error;

  @override
  String get name => 'reverse_geocoding_fetch_failed';
}

/// Fired when a reverse geocoding fetch started.
class ReverseGeocodingFetchStarted extends LogEvent {
  /// Creates an event for a reverse-geocode lookup started
  /// at [latitude], [longitude].
  const ReverseGeocodingFetchStarted({
    required this.latitude,
    required this.longitude,
  });

  /// Latitude coordinate being reverse-geocoded.
  final double latitude;

  /// Longitude coordinate being reverse-geocoded.
  final double longitude;

  @override
  Map<String, Object?> get data => {
    'latitude': latitude,
    'longitude': longitude,
  };

  @override
  AppLogLevel get level => AppLogLevel.info;

  @override
  String get name => 'reverse_geocoding_fetch_started';
}

/// Local observation of a failed or timed-out Android process retirement.
class AndroidDiagnosticsRetirementFailed extends LogEvent {
  const AndroidDiagnosticsRetirementFailed();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.warning;

  @override
  String get name => 'android_diagnostics_retirement_failed';
}

/// Fired when Sentry logging is confirmed as disabled.
class SentryLoggingDisabled extends LogEvent {
  const SentryLoggingDisabled();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.debug;

  @override
  String get name => 'sentry_crash_reporting_disabled';
}

/// Fired when Sentry logging is confirmed as enabled.
class SentryLoggingEnabled extends LogEvent {
  const SentryLoggingEnabled({this.environment});

  final String? environment;

  @override
  Map<String, Object?> get data => {'environment': environment};

  @override
  AppLogLevel get level => AppLogLevel.debug;

  @override
  String get name => 'sentry_crash_reporting_enabled';
}

/// Fired when Supabase Auth anonymous login fails.
class SupabaseAuthAnonymousLoginFailed extends LogEvent {
  /// Creates an event when a Supabase Auth anonymous login is failed.
  const SupabaseAuthAnonymousLoginFailed();

  @override
  Map<String, Object?> get data => const {};

  @override
  AppLogLevel get level => AppLogLevel.error;

  @override
  String get name => 'supabase_auth_anonymous_login_failed';
}

/// Fired when opening a URL via the system launcher fails.
class UrlLaunchFailed extends LogEvent {
  /// Creates an event for a failed launch of [url].
  const UrlLaunchFailed(this.url);

  /// The URL that could not be opened.
  final String url;

  @override
  Map<String, Object?> get data => {'url': url};

  @override
  AppLogLevel get level => AppLogLevel.warning;

  @override
  String get name => 'url_launch_failed';
}

/// Fired when a weather forecast fetch failed.
class WeatherForecastFetchFailed extends LogEvent {
  /// Creates an event for a failed weather forecast request
  /// at [latitude], [longitude].
  const WeatherForecastFetchFailed({
    required this.latitude,
    required this.longitude,
  });

  /// Latitude coordinate of the failed forecast request.
  final double latitude;

  /// Longitude coordinate of the failed forecast request.
  final double longitude;

  @override
  Map<String, Object?> get data => {
    'latitude': latitude,
    'longitude': longitude,
  };

  @override
  AppLogLevel get level => AppLogLevel.error;

  @override
  String get name => 'weather_forecast_fetch_failed';
}

/// Fired when the user id fetch failed.
class UserIdFetchFailed extends LogEvent {
  const UserIdFetchFailed();

  @override
  Map<String, Object?> get data => {};

  @override
  AppLogLevel get level => AppLogLevel.error;

  @override
  String get name => 'user_id_fetch_failed';
}
