import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/routing/public_submission_snapshot.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

enum _Startup { initial, direct, sync, returningHome, pushingForm }

/// Coordinates the root router's startup return and the live form's one slot.
final class PublicSubmissionRestoration {
  PublicSubmissionRestoration(this._identity, this._sync) {
    _identityEvents = _identity.identityChanges.listen(
      (_) => _checkAccount(),
      onError: (Object _) => _clear(),
    );
  }

  final GuestIdentityRepository _identity;
  final SyncViewModel _sync;
  late final StreamSubscription<void> _identityEvents;
  RestorationBucket? _bucket;
  PublicSubmissionSnapshot? _restored;
  _Startup _startup = _Startup.initial;
  Uri? _gate;
  RouteInformation? _beforeGateReport;
  String? _ticket;
  int _revision = 0;
  bool _disposed = false;
  _LiveHandoff? _live;

  static final _preSyncRestore = Object();

  /// Lets GoRouter decode its own restored stack before applying the Sync gate.
  /// Only the first qualified parse runs in this zone.
  static bool get inspectingRestoredStack =>
      identical(Zone.current[_preSyncRestore], _preSyncRestore);

  void attach(RestorationBucket? bucket) {
    if (identical(_bucket, bucket)) return;
    _bucket = bucket;
    _startup = _Startup.initial;
    final stored = bucket?.read<Object>(PublicSubmissionSnapshot.bucketKey);
    final record = PublicSubmissionSnapshot.withoutLegacyContacts(stored);
    if (!identical(record, stored)) {
      bucket?.write(PublicSubmissionSnapshot.bucketKey, record);
    }
    _restored = PublicSubmissionSnapshot.read(record);
    if (_restored == null) {
      bucket?.remove<Object>(PublicSubmissionSnapshot.bucketKey);
    }
    _checkAccount();
  }

  RouterConfig<RouteMatchList> configFor(GoRouter router) => RouterConfig(
    routeInformationProvider: router.routeInformationProvider,
    routeInformationParser: _PublicStartupParser(router, this),
    routerDelegate: router.routerDelegate,
    backButtonDispatcher: router.backButtonDispatcher,
  );

  void _checkAccount() {
    final current = _identity.currentIdentity;
    if (_restored case final snapshot? when snapshot.account != current) {
      _clear();
    }
    if (_live case final launch? when launch.account != current) {
      _clear();
    }
  }

  void _clear() {
    final removed = _bucket?.remove<Object>(PublicSubmissionSnapshot.bucketKey);
    _restored = null;
    _live = null;
    _gate = null;
    _beforeGateReport = null;
    _ticket = null;
    if (removed != null) {
      final binding = WidgetsBinding.instance;
      if (binding.schedulerPhase == SchedulerPhase.idle) {
        binding.restorationManager.flushData();
      } else {
        binding.ensureVisualUpdate();
      }
    }
  }

  void dispose() {
    _disposed = true;
    _bucket = null;
    _live = null;
    _restored = null;
    unawaited(_identityEvents.cancel());
  }

  bool _isCurrent(PublicSubmissionSnapshot snapshot, int revision) =>
      !_disposed &&
      identical(_restored, snapshot) &&
      revision == _revision &&
      snapshot.account == _identity.currentIdentity;

  Future<RouteMatchList> _parse(
    GoRouter router,
    RouteInformation information,
    BuildContext context, {
    required bool refreshOfReportedRoute,
  }) {
    final revision = ++_revision;
    _checkAccount();
    final state = information.state;
    final platformState = state != null && state is! RouteInformationState;
    final parse =
        router.routeInformationParser.parseRouteInformationWithDependencies;
    final snapshot = _restored;

    if (_live != null &&
        (!platformState || information.uri.path == RoutePaths.sync)) {
      _clear();
    }
    if (snapshot == null) {
      final current = router.routerDelegate.currentConfiguration;
      final route = current.matches.lastOrNull?.route;
      if (refreshOfReportedRoute &&
          route is GoRoute &&
          route.name == RouteNames.contentSubmission) {
        // Decoding an already reported imperative page creates a different
        // completer in GoRouter. Reuse its live matches for a refresh so it
        // cannot look like the departure of the restored editor.
        return parse(
          RouteInformation(
            uri: current.uri,
            state: RouteInformationState.restore(base: current),
          ),
          context,
        );
      }
      return parse(information, context);
    }
    switch (_startup) {
      case _Startup.initial:
        if (!platformState ||
            !{
              RoutePaths.home,
              RoutePaths.contentSubmission,
            }.contains(information.uri.path)) {
          _clear();
          return parse(information, context);
        }
        final beforeGateReport = router.routeInformationProvider.value;
        return runZoned(
          () => parse(information, context),
          zoneValues: {_preSyncRestore: _preSyncRestore},
        ).then((matches) {
          if (!_isCurrent(snapshot, revision)) {
            return _syncRedirect(router, matches);
          }
          final last = matches.matches.lastOrNull;
          final location = last is ImperativeRouteMatch
              ? last.matches.uri.path
              : last?.matchedLocation;
          if (location != RoutePaths.contentSubmission ||
              last?.pageKey.value != snapshot.routeKey) {
            _clear();
            return _syncRedirect(router, matches);
          }
          if (_sync.requiresSyncRoute) {
            final redirected = _syncRedirect(router, matches);
            if (matches.uri.toString() == RoutePaths.home) {
              _startup = _Startup.sync;
              _gate = redirected.uri;
              _beforeGateReport = beforeGateReport;
            } else {
              _clear();
            }
            return redirected;
          }
          _startup = _Startup.direct;
          return matches;
        });
      case _Startup.sync:
      case _Startup.returningHome:
        final gate = _gate!;
        final beforeReport = identical(information, _beforeGateReport);
        final refresh =
            platformState ||
            state is RouteInformationState &&
                state.type == NavigatingType.restore;
        final atGate = refresh && information.uri == gate;
        final settledHome =
            _startup == _Startup.returningHome &&
            refresh &&
            information.uri.toString() == RoutePaths.home;
        if (!beforeReport && !atGate && !settledHome) {
          _clear();
          return parse(information, context);
        }
        if (atGate) _beforeGateReport = null;
        // An early command notification may precede Flutter's report of the
        // new route. Only the exact previous provider value can stand in for
        // that report. A newly requested Home has different route information.
        final request = beforeReport
            ? RouteInformation(uri: gate)
            : information;
        return parse(request, context).then((matches) {
          if (!_isCurrent(snapshot, revision)) return matches;
          if (matches.uri.toString() == RoutePaths.home &&
              gate.queryParameters['from'] == RoutePaths.home) {
            _startup = _Startup.returningHome;
            _reopenFromHome(router, matches, snapshot, revision);
          } else if (matches.uri != gate) {
            _clear();
          }
          return matches;
        });
      case _Startup.pushingForm:
        if (state is RouteInformationState &&
            state.type == NavigatingType.push &&
            state.extra == _ticket &&
            information.uri.path == RoutePaths.contentSubmission) {
          return parse(information, context);
        }
        _clear();
        return parse(information, context);
      case _Startup.direct:
        _clear();
        return parse(information, context);
    }
  }

  RouteMatchList _syncRedirect(GoRouter router, RouteMatchList matches) =>
      _sync.requiresSyncRoute && !matches.isError
      ? router.configuration.findMatch(
          Uri.parse(RoutePaths.syncFor(matches.uri)),
        )
      : matches;

  void _reopenFromHome(
    GoRouter router,
    RouteMatchList home,
    PublicSubmissionSnapshot snapshot,
    int revision,
  ) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(snapshot, revision)) return;
      if (_startup != _Startup.returningHome ||
          router.routerDelegate.currentConfiguration != home ||
          _sync.requiresSyncRoute) {
        _clear();
        return;
      }
      // Home's CTA uses pushNamed. Any new Public entry must extend startup
      // restoration coverage, including which validated Sync return owns it.
      _startup = _Startup.pushingForm;
      _ticket = 'public-restoration:${snapshot.routeKey}';
      unawaited(
        router.pushNamed<void>(RouteNames.contentSubmission, extra: _ticket),
      );
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  PublicSubmissionRecovery? take(String pageKey, Object? extra) {
    _checkAccount();
    final snapshot = _restored;
    if (snapshot == null) return null;
    final qualifies =
        _startup == _Startup.direct && snapshot.routeKey == pageKey ||
        _startup == _Startup.pushingForm && extra == _ticket;
    if (!qualifies) return null;
    _clear();
    return snapshot.recover();
  }

  /// Stages the current live form just before the picker or browser call.
  SubmissionExternalHandoff? begin({
    required String pageKey,
    required PublicSubmissionInterruption kind,
    required ContentSubmissionFormData fields,
    required List<SubmissionImageCandidate> photos,
    required bool Function() isCurrent,
    required VoidCallback warnOversize,
  }) {
    final bucket = _bucket;
    if (bucket == null || _disposed) return null;
    _clear();
    final account = _identity.currentIdentity;
    final record = PublicSubmissionSnapshot.encode(
      account: account,
      routeKey: pageKey,
      kind: kind,
      fields: fields,
      photos: photos,
    );
    final launch = _LiveHandoff(pageKey, account, kind, fields, photos.length);
    _live = launch;
    if (record == null) {
      warnOversize();
    } else {
      bucket.write(PublicSubmissionSnapshot.bucketKey, record);
    }

    Future<bool> beforeLaunch() async {
      final binding = WidgetsBinding.instance..ensureVisualUpdate();
      await binding.endOfFrame;
      if (!identical(_live, launch) ||
          !isCurrent() ||
          _identity.currentIdentity != account) {
        if (identical(_live, launch)) _clear();
        return false;
      }
      launch.started = true;
      return true;
    }

    return (
      ready: beforeLaunch(),
      settle: ({required accepted}) {
        if (!identical(_live, launch)) return;
        if (kind == PublicSubmissionInterruption.picker || !accepted) _clear();
      },
    );
  }

  void formChanged(
    String pageKey,
    ContentSubmissionFormData fields,
    int photoCount, {
    required bool submitting,
  }) {
    final launch = _live;
    if (launch?.pageKey != pageKey) return;
    if (launch!.fields != fields ||
        launch.photoCount != photoCount ||
        submitting) {
      _clear();
    }
  }

  void leaveForm(String pageKey) {
    if (_live?.pageKey == pageKey) _clear();
  }

  void lifecycle(AppLifecycleState state) {
    final launch = _live;
    if (launch == null ||
        !launch.started ||
        launch.kind != PublicSubmissionInterruption.legal) {
      return;
    }
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      launch.leftForeground = true;
    } else if (state == AppLifecycleState.resumed && launch.leftForeground) {
      _clear();
    }
  }
}

final class _LiveHandoff {
  _LiveHandoff(
    this.pageKey,
    this.account,
    this.kind,
    this.fields,
    this.photoCount,
  );

  final String pageKey;
  final String? account;
  final PublicSubmissionInterruption kind;
  final ContentSubmissionFormData fields;
  final int photoCount;
  bool started = false;
  bool leftForeground = false;
}

/// Registers the Android slot directly in the MaterialApp's app bucket.
class PublicSubmissionRestorationScope extends StatefulWidget {
  const PublicSubmissionRestorationScope({
    required this.restoration,
    required this.child,
    super.key,
  });

  final PublicSubmissionRestoration restoration;
  final Widget child;

  @override
  State<PublicSubmissionRestorationScope> createState() =>
      _PublicSubmissionRestorationScopeState();
}

class _PublicSubmissionRestorationScopeState
    extends State<PublicSubmissionRestorationScope> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: widget.restoration.lifecycle,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.restoration.attach(RestorationScope.maybeOf(context));
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

final class _PublicStartupParser
    extends RouteInformationParser<RouteMatchList> {
  _PublicStartupParser(this._router, this._restoration);

  final GoRouter _router;
  final PublicSubmissionRestoration _restoration;
  RouteInformation? _reported;

  @override
  Future<RouteMatchList> parseRouteInformationWithDependencies(
    RouteInformation routeInformation,
    BuildContext context,
  ) => _restoration._parse(
    _router,
    routeInformation,
    context,
    refreshOfReportedRoute: identical(_reported, routeInformation),
  );

  @override
  RouteInformation? restoreRouteInformation(RouteMatchList configuration) =>
      _reported = _router.routeInformationParser.restoreRouteInformation(
        configuration,
      );
}
