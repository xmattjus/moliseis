import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/use-cases/geo_map_use_case.dart';
import 'package:moliseis/routing/core_routes.dart';
import 'package:moliseis/routing/explicit_back.dart';
import 'package:moliseis/routing/public_submission_restoration.dart';
import 'package:moliseis/routing/public_submission_snapshot.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_parameters.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_page_route.dart';
import 'package:moliseis/ui/admin/workspace/widgets/admin_workspace_screen.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_progress_screen.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/core/ui/logging_screen.dart';
import 'package:moliseis/ui/core/ui/route_error_screen.dart';
import 'package:moliseis/ui/core/ui/scaffold_shell.dart';
import 'package:moliseis/ui/core/ui/unsaved_changes_dialog.dart';
import 'package:moliseis/ui/event/view_models/event_view_model.dart';
import 'package:moliseis/ui/event/widgets/events_screen.dart';
import 'package:moliseis/ui/explore/view_models/explore_view_model.dart';
import 'package:moliseis/ui/explore/view_models/suggestion_view_model.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_screen.dart';
import 'package:moliseis/ui/gallery/widgets/gallery_preview_screen.dart';
import 'package:moliseis/ui/geo_map/view_models/geo_map_view_model.dart';
import 'package:moliseis/ui/geo_map/widgets/geo_map_screen.dart';
import 'package:moliseis/ui/search/view_models/search_view_model.dart';
import 'package:moliseis/ui/search/widgets/search_result_screen.dart';
import 'package:moliseis/ui/settings/widgets/settings_screen.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/ui/sync/widgets/sync_screen.dart';
import 'package:moliseis/ui/weather/view_models/weather_view_model.dart';
import 'package:moliseis/ui/weather/wmo_weather_description_mapper.dart';
import 'package:moliseis/ui/weather/wmo_weather_icon_mapper.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';
import 'package:talker_flutter/talker_flutter.dart';

final _eventsShellNavigatorKey = GlobalKey<NavigatorState>();
final _exploreShellNavigatorKey = GlobalKey<NavigatorState>();
final _favouritesShellNavigatorKey = GlobalKey<NavigatorState>();
final _mapShellNavigatorKey = GlobalKey<NavigatorState>();
final _rootNavigatorKey = GlobalKey<NavigatorState>();

GoRouter buildAppRouter({
  required SyncViewModel syncViewModel,
  PublicSubmissionRestoration? publicRestoration,
}) {
  final publicForms = <ValueKey<String>, _PublicSubmissionEntry>{};
  late final GoRouter router;

  _PublicSubmissionEntry? progressOwner(GoRouterState state) {
    final matches = router.routerDelegate.currentConfiguration.matches;
    final index = matches.indexWhere((match) => match.pageKey == state.pageKey);
    for (var i = index - 1; i >= 0; i--) {
      final owner = publicForms[matches[i].pageKey];
      if (owner != null) return owner;
    }
    return null;
  }

  return router = GoRouter(
    navigatorKey: _rootNavigatorKey,
    initialLocation: RoutePaths.home,
    restorationScopeId: 'router',
    refreshListenable: Listenable.merge([
      syncViewModel.sync.results,
      syncViewModel.sync.isRunning,
    ]),
    // No route guard remains, but go_router 18.0.2 takes a different path for
    // redirected imperative pushes without onEnter: a Sync-redirected Gallery
    // push would replace the retained Post. Keep the established path.
    onEnter: (_, _, _, _) => const Allow(),
    redirect: (context, state) =>
        PublicSubmissionRestoration.inspectingRestoredStack
        ? null
        : _redirectForSync(context, syncViewModel, state),
    errorBuilder: (_, state) => RouteErrorScreen(
      uri: state.uri,
      error: state.error,
      onBack: (context) =>
          requestExplicitBack(context, unmatchedError: state.error),
    ),
    routes: <RouteBase>[
      GoRoute(
        path: RoutePaths.sync,
        pageBuilder: (_, _) => const NoTransitionPage(child: SyncScreen()),
      ),
      GoRoute(
        path: RoutePaths.settings,
        name: RouteNames.settings,
        builder: (_, _) => const SettingsScreen(),
      ),
      GoRoute(
        path: RoutePaths.contentSubmission,
        name: RouteNames.contentSubmission,
        onExit: (context, state) {
          final entry = publicForms[state.pageKey];
          if (entry == null) return true;
          final origin = router.routerDelegate.currentConfiguration;
          return entry.confirmExit(
            context,
            () =>
                identical(publicForms[state.pageKey], entry) &&
                router.routerDelegate.currentConfiguration == origin,
          );
        },
        builder: (_, state) => _PublicSubmissionForm(
          key: state.pageKey,
          pageKey: state.pageKey.value,
          extra: state.extra,
          restoration: publicRestoration,
          isRegistered: (entry) => identical(publicForms[state.pageKey], entry),
          register: (entry) => publicForms[state.pageKey] = entry,
          unregister: (entry) {
            if (identical(publicForms[state.pageKey], entry)) {
              publicForms.remove(state.pageKey);
            }
          },
          isInRouteStack: () => router
              .routerDelegate
              .currentConfiguration
              .matches
              .any((match) => match.pageKey == state.pageKey),
        ),
        routes: <RouteBase>[
          GoRoute(
            path: RoutePaths.contentSubmissionUploadProgress,
            name: RouteNames.contentSubmissionUploadProgress,
            onExit: (_, state) =>
                !(progressOwner(state)?.viewModel.isSubmitting ?? false),
            // The parent form page mounts and registers first; the idle
            // Progress restoration test guards this order.
            builder: (_, state) => ContentSubmissionProgressScreen(
              viewModel: progressOwner(state)!.viewModel,
            ),
          ),
        ],
      ),
      if (kDebugMode)
        GoRoute(
          path: RoutePaths.logging,
          name: RouteNames.logging,
          builder: (_, _) => LoggingScreen(talker: $talker!),
        ),
      GoRoute(
        path: RoutePaths.admin,
        name: RouteNames.admin,
        pageBuilder: (context, state) => AdminWorkspacePage(
          key: state.pageKey,
          name: state.name ?? state.path,
          arguments: <String, String>{
            ...state.pathParameters,
            ...state.uri.queryParameters,
          },
          restorationId: state.pageKey.value,
          child: AdminWorkspaceScreen(auth: context.read<AdminAuthViewModel>()),
        ),
      ),
      GoRoute(
        path: RoutePaths.gallery,
        name: RouteNames.gallery,
        pageBuilder: GalleryPreviewScreen.buildPage,
      ),
      StatefulShellRoute.indexedStack(
        restorationScopeId: 'appShell',
        branches: <StatefulShellBranch>[
          StatefulShellBranch(
            restorationScopeId: 'exploreBranch',
            navigatorKey: _exploreShellNavigatorKey,
            routes: <RouteBase>[
              GoRoute(
                path: RoutePaths.home,
                name: RouteNames.home,
                builder: (_, _) {
                  return MultiProvider(
                    providers: <SingleChildWidget>[
                      ChangeNotifierProvider<EventViewModel>(
                        create: (context) {
                          final viewModel = EventViewModel(
                            repository: context.read(),
                          );
                          unawaited(viewModel.refreshHomeDiscovery());
                          return viewModel;
                        },
                      ),
                      ChangeNotifierProvider<ExploreViewModel>(
                        create: (context) =>
                            ExploreViewModel(placeRepository: context.read()),
                      ),
                      ChangeNotifierProvider<SuggestionViewModel>(
                        create: (context) => SuggestionViewModel(
                          placeRepository: context.read(),
                        ),
                      ),
                      ChangeNotifierProvider<SearchViewModel>(
                        create: (context) =>
                            SearchViewModel(searchRepository: context.read()),
                      ),
                    ],
                    builder: (context, _) {
                      return ExploreScreen(
                        eventViewModel: context.read(),
                        exploreViewModel: context.read(),
                        searchViewModel: context.read(),
                        suggestedViewModel: context.read(),
                      );
                    },
                  );
                },
                routes: <RouteBase>[
                  GoRoute(
                    parentNavigatorKey: _exploreShellNavigatorKey,
                    path: RoutePaths.homeSearchResults,
                    name: RouteNames.homeSearchResult,
                    builder: (_, state) {
                      final query = state.uri.queryParameters['q'] ?? '';

                      return BranchDetailPopScope(
                        branchIndex: 0,
                        child: ChangeNotifierProvider(
                          key: ValueKey(query),
                          create: (context) {
                            final viewModel = SearchViewModel(
                              searchRepository: context.read(),
                            );

                            viewModel.loadResults.run(query);

                            return viewModel;
                          },
                          builder: (context, _) => SearchResultScreen(
                            query: query,
                            viewModel: context.read(),
                          ),
                        ),
                      );
                    },
                    routes: <RouteBase>[
                      postRoute(
                        name: RouteNames.homeSearchResultPost,
                        parentNavigatorKey: _exploreShellNavigatorKey,
                        branchIndex: 0,
                      ),
                    ],
                  ),
                  postRoute(
                    name: RouteNames.homePost,
                    parentNavigatorKey: _exploreShellNavigatorKey,
                    branchIndex: 0,
                  ),
                  categoryRoute(
                    name: RouteNames.homeCategory,
                    childName: RouteNames.homeCategoryPost,
                    parentNavigatorKey: _exploreShellNavigatorKey,
                    branchIndex: 0,
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            restorationScopeId: 'favouritesBranch',
            navigatorKey: _favouritesShellNavigatorKey,
            routes: [
              GoRoute(
                path: RoutePaths.favourites,
                name: RouteNames.favourites,
                builder: (context, _) {
                  return FavouriteScreen(
                    viewModel: context.read<FavouriteViewModel>(),
                  );
                },
                routes: <RouteBase>[
                  postRoute(
                    name: RouteNames.favouritesPost,
                    parentNavigatorKey: _favouritesShellNavigatorKey,
                    branchIndex: 1,
                  ),
                  categoryRoute(
                    name: RouteNames.favouritesCategory,
                    childName: RouteNames.favouritesCategoryPost,
                    parentNavigatorKey: _favouritesShellNavigatorKey,
                    branchIndex: 1,
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            restorationScopeId: 'eventsBranch',
            navigatorKey: _eventsShellNavigatorKey,
            routes: <RouteBase>[
              GoRoute(
                path: RoutePaths.events,
                name: RouteNames.events,
                builder: (context, _) {
                  return ChangeNotifierProvider<EventViewModel>(
                    create: (context) {
                      final viewModel = EventViewModel(
                        repository: context.read(),
                      );
                      viewModel.selectDate(viewModel.currentCalendarDate);
                      return viewModel;
                    },
                    child: Consumer<EventViewModel>(
                      builder: (_, viewModel, _) {
                        return EventsScreen(viewModel: viewModel);
                      },
                    ),
                  );
                },
                routes: <RouteBase>[
                  postRoute(
                    name: RouteNames.eventsPost,
                    parentNavigatorKey: _eventsShellNavigatorKey,
                    branchIndex: 2,
                  ),
                  categoryRoute(
                    name: RouteNames.eventsCategory,
                    childName: RouteNames.eventsCategoryPost,
                    parentNavigatorKey: _eventsShellNavigatorKey,
                    branchIndex: 2,
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            restorationScopeId: 'mapBranch',
            navigatorKey: _mapShellNavigatorKey,
            routes: <RouteBase>[
              GoRoute(
                path: RoutePaths.geoMap,
                name: RouteNames.geoMap,
                builder: (context, state) {
                  final contentId = RouteParameters.contentId(
                    state.uri.queryParameters['contentId'],
                  );
                  final contentType = RouteParameters.contentType(
                    state.uri.queryParameters['type'],
                  );

                  // Weather is content-specific. Its inexpensive ViewModel is
                  // replaced with the URI so overlapping forecasts cannot
                  // share a Command across different selected content.
                  final weatherViewModel = WeatherViewModel(
                    weatherApiClient: context.read(),
                    weatherDescriptionMapper:
                        const WmoWeatherDescriptionMapper(),
                    weatherCodeIconMapper: const WmoWeatherIconMapper(),
                  );

                  return MultiProvider(
                    providers: <SingleChildWidget>[
                      ChangeNotifierProvider<GeoMapViewModel>(
                        create: (context) => GeoMapViewModel(
                          geoMapUseCase: GeoMapUseCase(
                            eventRepository: context.read(),
                            placeRepository: context.read(),
                          ),
                        ),
                      ),
                      ChangeNotifierProvider<SearchViewModel>(
                        create: (context) =>
                            SearchViewModel(searchRepository: context.read()),
                      ),
                    ],
                    child: Builder(
                      builder: (context) => GeoMapScreen(
                        routeSelection: contentId != null && contentType != null
                            ? (id: contentId, type: contentType)
                            : null,
                        viewModel: context.read<GeoMapViewModel>(),
                        searchViewModel: context.read<SearchViewModel>(),
                        weatherViewModel: weatherViewModel,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
        pageBuilder: (_, state, navigationShell) {
          return MaterialPage<void>(
            restorationId: 'appShellPage',
            child: ScaffoldShell(navigationShell: navigationShell),
          );
        },
      ),
    ],
    observers: [if (kDebugMode) TalkerRouteObserver($talker!)],
  );
}

/// Side-effect-free sync redirect that preserves a requested internal URI.
///
/// Mirrors the Sync Redirect Contract:
/// - sync starts outside `/sync` -> `/sync?from=<encoded current URI>`
/// - sync running on `/sync` -> no redirect
/// - fatal first-sync error on `/sync` -> remain for retry
/// - any other non-running state on `/sync` (completed, non-fatal error, or
///   idle) -> validated `from` URI, otherwise `/home`
String? _redirectForSync(
  BuildContext context,
  SyncViewModel syncViewModel,
  GoRouterState state,
) {
  final onSync = state.matchedLocation == RoutePaths.sync;

  if (syncViewModel.requiresSyncRoute) {
    return onSync ? null : RoutePaths.syncFor(state.uri);
  }

  if (!onSync) {
    return null;
  }

  return _validatedFrom(context, state.uri.queryParameters['from']) ??
      RoutePaths.home;
}

/// Returns the [from] query value only when it is a safe internal URI.
///
/// Rejects external URLs, network-path references, non-leading-slash values,
/// recursive `/sync` targets, and locations not accepted by the router.
String? _validatedFrom(BuildContext context, String? from) {
  if (from == null || from.isEmpty) return null;

  final uri = Uri.tryParse(from);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;

  if (!uri.path.startsWith('/')) return null;

  if (uri.path == RoutePaths.sync) return null;

  if (GoRouter.of(context).configuration.findMatch(uri).isError) return null;

  return from;
}

/// Owns the form state for the lifetime of one root Navigator page.
class _PublicSubmissionForm extends StatefulWidget {
  const _PublicSubmissionForm({
    required this.register,
    required this.unregister,
    required this.isInRouteStack,
    required this.isRegistered,
    required this.pageKey,
    this.extra,
    this.restoration,
    super.key,
  });

  final ValueChanged<_PublicSubmissionEntry> register;
  final ValueChanged<_PublicSubmissionEntry> unregister;
  final bool Function() isInRouteStack;
  final bool Function(_PublicSubmissionEntry) isRegistered;
  final String pageKey;
  final Object? extra;
  final PublicSubmissionRestoration? restoration;

  @override
  State<_PublicSubmissionForm> createState() => _PublicSubmissionFormState();
}

class _PublicSubmissionFormState extends State<_PublicSubmissionForm> {
  late final _PublicSubmissionEntry _entry;

  @override
  void initState() {
    super.initState();
    final restoration = widget.restoration;
    final recovery = restoration?.take(widget.pageKey, widget.extra);
    _entry = _PublicSubmissionEntry(
      ContentSubmissionViewModel(
        logger: context.read<Logger>(),
        contentSubmissionRepository: context.read(),
        guestIdentityRepository: context.read(),
        imagePicker: context.read<ImagePicker?>(),
        routeIsActive: _isInStack,
        restoredFields: recovery?.fields,
        restoredAssets: recovery?.photos ?? const [],
        preparePicker: restoration == null
            ? null
            : () => _prepare(PublicSubmissionInterruption.picker),
      ),
      isInStack: _isInStack,
    );
    widget.register(_entry);
    if (restoration != null) _entry.viewModel.addListener(_formChanged);
    final warning = recovery?.warning;
    if (warning != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_isInStack()) return;
        _warn(warning);
      });
    }
  }

  bool _isInStack() =>
      mounted && widget.isRegistered(_entry) && widget.isInRouteStack();

  void _formChanged() {
    final owner = _entry.viewModel;
    widget.restoration?.formChanged(
      widget.pageKey,
      owner.state,
      owner.assets.length,
      submitting: owner.isSubmitting,
    );
  }

  void _warn(String text) => showSnackBar(
    context: context,
    textContent: text,
    type: SnackBarType.warning,
    replaceCurrent: true,
  );

  SubmissionExternalHandoff? _prepare(PublicSubmissionInterruption kind) {
    final owner = _entry.viewModel;
    final id = owner.state.clientSubmissionId;
    return widget.restoration?.begin(
      pageKey: widget.pageKey,
      kind: kind,
      fields: owner.state,
      photos: owner.assets,
      isCurrent: () =>
          _isInStack() &&
          (ModalRoute.of(context)?.isCurrent ?? false) &&
          owner.state.clientSubmissionId == id,
      warnOversize: () => _warn(
        'Se Android interrompe il modulo, perderai tutte le modifiche '
        'non salvate e le foto già selezionate.',
      ),
    );
  }

  @override
  void dispose() {
    _entry.viewModel.removeListener(_formChanged);
    widget.restoration?.leaveForm(widget.pageKey);
    widget.unregister(_entry);
    _entry.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _entry,
    builder: (_, _) => ContentSubmissionScreen(
      viewModel: _entry.viewModel,
      acquireTransition: _entry.acquire,
      releaseTransition: _entry.release,
      exitPending: _entry.exitPending,
      prepareLegalLink: widget.restoration == null
          ? null
          : () => _prepare(PublicSubmissionInterruption.legal),
    ),
  );
}

class _PublicSubmissionEntry extends ChangeNotifier {
  _PublicSubmissionEntry(this.viewModel, {required this.isInStack});

  final ContentSubmissionViewModel viewModel;
  final bool Function() isInStack;
  Object? _owner;
  bool exitPending = false;
  bool _disposed = false;

  Object? acquire() {
    if (_disposed || _owner != null) return null;
    return _owner = Object();
  }

  void release(Object token) {
    if (identical(_owner, token)) _owner = null;
  }

  Future<bool> confirmExit(
    BuildContext context,
    bool Function() stillOwnsDecision,
  ) async {
    if (!context.mounted || !isInStack() || viewModel.isSubmitting) {
      return false;
    }
    final token = acquire();
    if (token == null) return false;
    final identity = viewModel.state.clientSubmissionId;
    bool current() =>
        context.mounted &&
        !_disposed &&
        isInStack() &&
        stillOwnsDecision() &&
        identical(_owner, token) &&
        identity == viewModel.state.clientSubmissionId;
    var leaving = false;
    try {
      if (viewModel.hasUnsavedChanges) {
        exitPending = true;
        notifyListeners();
        final choice = await showDialog<UnsavedChangesDecision>(
          context: context,
          builder: (_) => const UnsavedChangesDialog(
            title: 'Uscire senza salvare?',
            supportingText: 'Perderai le modifiche e le foto selezionate.',
            allowSave: false,
          ),
        );
        if (!current() || choice != UnsavedChangesDecision.discardAndExit) {
          return false;
        }
      }
      leaving = true;
      // Keep competing exits blocked while the router applies its decision.
      WidgetsBinding.instance.addPostFrameCallback((_) => _finishExit(token));
      return true;
    } on Object catch (error, stack) {
      if (error is AssertionError) rethrow;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          context: ErrorDescription('leaving a content submission form'),
        ),
      );
      if (context.mounted && current()) {
        showSnackBarGenericError(context: context);
      }
      return false;
    } finally {
      if (!leaving) _finishExit(token);
    }
  }

  void _finishExit(Object token) {
    release(token);
    if (_disposed || !exitPending) return;
    exitPending = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _owner = null;
    viewModel.dispose();
    super.dispose();
  }
}
