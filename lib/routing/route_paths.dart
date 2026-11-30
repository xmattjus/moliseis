abstract class RoutePaths {
  /// The sole global Admin Workspace entry; private destinations are local.
  static const admin = '/admin';

  static const category = 'category/:categorySlug';
  static const events = '/events';
  static const favourites = '/favourites';
  static const gallery = '/gallery';
  static const geoMap = '/map';
  static const home = '/home';
  static const homeSearchResults = 'search_results';

  static const settings = '/settings';
  static const sync = '/sync';
  static const post = 'posts/:id';
  static const contentSubmission = '/contentSubmission';
  static const contentSubmissionUploadProgress = 'uploadProgress';
  static const logging = '/logging';

  /// Builds the sync location that preserves the requested internal [from]
  /// URI, so the sync redirect can return to it once synchronization ends.
  ///
  /// [from] is percent-encoded to keep the requested location a single query
  /// parameter value.
  static String syncFor(Uri from) =>
      '$sync?from=${Uri.encodeComponent(from.toString())}';
}
