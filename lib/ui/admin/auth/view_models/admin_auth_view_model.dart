import 'dart:async';

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart';
import 'package:moliseis/data/services/supabase_anonymous_session.dart';
import 'package:moliseis/domain/repositories/admin_dispatch_authority.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Credentials for the staff login form.
typedef AdminLoginCredentials = ({String email, String password});

/// One continuous interval of freshly authorized Admin access.
///
/// Identity matters: a later grant, even for the same account and session,
/// is a different interval. The fields correlate evidence; they never grant.
final class AdminAuthority {
  AdminAuthority._(this.accountId, this.sessionId);

  /// Account authorized when this interval began.
  final String accountId;

  /// Authentication session (`session_id` access-token claim) of the interval.
  final String sessionId;
}

/// Account and authentication session correlated by one access token.
typedef _Evidence = ({String account, String session});

/// Staff authentication state for the admin area.
///
/// Not user management: it only observes the Supabase Auth session,
/// authenticates pre-existing editor accounts, and restores the anonymous
/// session on logout. It is the sole owner of continuous Admin authority.
class AdminAuthViewModel extends ChangeNotifier
    implements AdminDispatchAuthority {
  /// Creates the auth state that protects staff-only application routes.
  AdminAuthViewModel({required GoTrueClient authClient, required Logger logger})
    : _authClient = authClient,
      _logger = logger {
    _loginCommand = createResultCommandNoParam<void>(
      () => _execute(_login),
      debugName: 'admin_login',
    );
    _logoutCommand = createResultCommandNoParam<void>(
      () => _execute(_logout),
      debugName: 'admin_logout',
    );
    _loginSnapshot = _loginCommand.results.value;
    _logoutSnapshot = _logoutCommand.results.value;
    for (final command in _commands) {
      void observe() => _scheduleSettlement();
      void forward() => _forward(command);
      _publicObservers[command] = forward;
      _observers[command] = observe;
      command.results.addListener(observe);
      command.isRunningSync.addListener(observe);
      command.results.addListener(forward);
      command.isRunningSync.addListener(forward);
    }
    _currentUser = _authClient.currentUser;
    _subscription = _authClient.onAuthStateChange.listen(
      _handleAuthStateChange,
      onError: _handleAuthStreamError,
    );
  }

  final GoTrueClient _authClient;
  final Logger _logger;
  late final StreamSubscription<AuthState> _subscription;
  User? _currentUser;
  AdminAuthority? _authority;
  Session? _freshPromotionSession;
  Object? _verification;
  _Evidence? _verificationEvidence;
  Session? _lookupSession;
  final _verificationRefreshErrors = Expando<bool>();
  int _pendingVerificationRefreshes = 0;
  _Evidence? _failedEvidence;
  _Evidence? _logoutEvidence;
  bool _disposed = false;

  late final ResultCommand<void, void> _loginCommand;
  late final ResultCommand<void, void> _logoutCommand;
  late commands.CommandResult<void, Result<void>?> _loginSnapshot;
  late commands.CommandResult<void, Result<void>?> _logoutSnapshot;
  final _publicObservers = <ResultCommand<void, void>, VoidCallback>{};
  final _observers = <ResultCommand<void, void>, VoidCallback>{};
  ResultCommand<void, void>? _active;
  AdminLoginCredentials? _credentials;
  bool _actionSettled = false;
  bool _barrierQueued = false;
  bool _released = false;

  Iterable<ResultCommand<void, void>> get _commands => [
    _loginCommand,
    _logoutCommand,
  ];

  /// Cached credential-free state, frozen when this owner is revoked.
  commands.CommandResult<void, Result<void>?> get loginSnapshot =>
      _loginSnapshot;

  /// Cached logout state, frozen when this owner is revoked.
  commands.CommandResult<void, Result<void>?> get logoutSnapshot =>
      _logoutSnapshot;

  /// Whether an admitted authentication operation is still settling.
  bool get isAuthenticating => _active != null;

  /// Whether either intent can reserve the shared authentication gate.
  bool get canLogin => !_disposed && _active == null;

  /// Uses exactly the same admission predicate as [requestLogout].
  bool get canLogout => canLogin;

  /// Whether this application owner has revoked its publication authority.
  bool get isDisposed => _disposed;

  /// Reserves login synchronously; true denotes admission, never success.
  /// Credentials never enter Command parameters, results or diagnostics.
  bool requestLogin(AdminLoginCredentials credentials) {
    if (!canLogin) return false;
    _active = _loginCommand;
    _actionSettled = false;
    _credentials = credentials;
    _loginCommand.run();
    return true;
  }

  /// Reserves logout without queuing or interrupting another auth operation.
  ///
  /// Logout ends the current interval immediately; deferred SDK sign-out only
  /// runs while the captured authentication session is still live.
  bool requestLogout() {
    if (!canLogout) return false;
    _logoutEvidence = _evidence(_authClient.currentSession);
    // A session surviving a failed sign-out is not re-verified automatically.
    _failedEvidence = _logoutEvidence;
    _cancelVerification();
    _active = _logoutCommand;
    _actionSettled = false;
    _revoke();
    _logoutCommand.run();
    return true;
  }

  Future<Result<void>> _execute(Future<Result<void>> Function() action) async {
    try {
      if (_disposed) return _unavailable();
      return await action();
    } finally {
      // A witness for assertion-abort too; never completes/reports the action.
      _actionSettled = true;
      _scheduleSettlement();
    }
  }

  void _forward(ResultCommand<void, void> command) {
    if (!_disposed) {
      if (identical(command, _loginCommand)) {
        _loginSnapshot = command.results.value;
      } else {
        _logoutSnapshot = command.results.value;
      }
      notifyListeners();
    }
    _scheduleSettlement();
  }

  void _scheduleSettlement() {
    if (_barrierQueued || _released) return;
    _barrierQueued = true;
    scheduleMicrotask(() {
      unawaited(
        Future<void>(() {
          _barrierQueued = false;
          final active = _active;
          if (active != null &&
              (!_actionSettled || active.isRunningSync.value)) {
            return;
          }
          // Outside upstream terminal dispatch/finally. Reentrant intent
          // admission can no longer have its running flag reset by the old run.
          if (active != null) {
            _active = null;
            if (!_disposed) notifyListeners();
          }
          if (_disposed && _active == null && !_released) {
            _released = true;
            for (final command in _commands) {
              final observer = _observers.remove(command)!;
              command.results.removeListener(observer);
              command.isRunningSync.removeListener(observer);
              command.dispose();
            }
          }
        }),
      );
    });
  }

  Result<void> _unavailable() =>
      Result.error(Exception('Sessione non disponibile.'));

  /// The cached Supabase user, refreshed whenever authentication changes.
  User? get currentUser => _currentUser;

  /// Whether the current session is anonymous or absent.
  bool get isAnonymous => _currentUser?.isAnonymous ?? true;

  /// Current continuous interval; replaced even when the same account returns.
  AdminAuthority? get authority => _authority;

  /// Whether a freshly authorized Admin interval is current.
  bool get isAdmin => _authority != null;

  /// Whether a non-anonymous session awaits fresh authorization.
  bool get hasUnverifiedSession =>
      _authority == null && _evidence(_authClient.currentSession) != null;

  /// Whether fresh authorization of the current session is in flight.
  bool get isVerifying => _verification != null;

  /// Whether the last attempt for the exact current session did not authorize.
  bool get verificationFailed {
    final failed = _failedEvidence;
    return _authority == null &&
        failed != null &&
        failed == _evidence(_authClient.currentSession);
  }

  /// Starts fresh online authorization of the current non-anonymous session.
  ///
  /// True denotes admission only. Cached metadata never grants authority.
  bool requestVerification() {
    if (_disposed ||
        _authority != null ||
        _verification != null ||
        _active != null) {
      return false;
    }
    final evidence = _evidence(_authClient.currentSession);
    if (evidence == null) return false;
    final attempt = Object();
    _verification = attempt;
    _verificationEvidence = evidence;
    _failedEvidence = null;
    notifyListeners();
    unawaited(_verify(attempt, evidence));
    return true;
  }

  bool _ownsVerification(Object attempt) =>
      !_disposed && identical(_verification, attempt) && _authority == null;

  bool _matchesCredential(Session used, Session? live) =>
      live?.accessToken == used.accessToken &&
      (!_isAdmin(used.user) || _isAdmin(live?.user));

  Future<void> _verify(Object attempt, _Evidence evidence) async {
    if (!_ownsVerification(attempt)) return;
    final initial = _authClient.currentSession;
    if (_evidence(initial) != evidence) {
      _finishVerification(attempt, evidence);
      return;
    }
    _pendingVerificationRefreshes++;
    try {
      // Shares refresh work with SDK recovery; only the lookup can authorize.
      await _authClient.getSession();
    } on AuthException catch (error, stackTrace) {
      _finishVerification(
        attempt,
        evidence,
        used: initial,
        error: error,
        stackTrace: stackTrace,
      );
      return;
    } catch (error, stackTrace) {
      if (!_isResponseDecodeError(error)) rethrow;
      _verificationRefreshErrors[error] = true;
      _finishVerification(attempt, evidence, used: initial);
      if (!_disposed) _logAuthStateError(error, stackTrace);
      return;
    } finally {
      _pendingVerificationRefreshes--;
    }
    if (!_ownsVerification(attempt)) return;
    final live = _authClient.currentSession;
    if (_evidence(live) != evidence) {
      _finishVerification(attempt, evidence);
      return;
    }
    // A pre-lookup refresh can supply the authenticated credential.
    final used = live!;
    _lookupSession = used;
    final UserResponse response;
    try {
      response = await _authClient.getUser(used.accessToken);
    } on AuthException catch (error, stackTrace) {
      _finishVerification(
        attempt,
        evidence,
        used: used,
        error: error,
        stackTrace: stackTrace,
      );
      return;
    } catch (error, stackTrace) {
      if (!_isResponseDecodeError(error)) rethrow;
      _finishVerification(attempt, evidence, used: used);
      if (!_disposed) _logAuthStateError(error, stackTrace);
      return;
    }
    if (!_ownsVerification(attempt)) return;
    final current = _authClient.currentSession;
    final user = response.user;
    if (_evidence(current) != evidence ||
        !_matchesCredential(used, current) ||
        user == null ||
        user.id != evidence.account ||
        !_isAdmin(user)) {
      _finishVerification(attempt, evidence, used: used);
      return;
    }
    _cancelVerification();
    // An online promotion can precede SDK profile updates for this session.
    _freshPromotionSession = _isAdmin(current!.user) ? null : current;
    _authority = AdminAuthority._(evidence.account, evidence.session);
    _currentUser = _authClient.currentUser;
    notifyListeners();
  }

  // GoTrue 2.27.2 casts dynamic response fields, maps dynamic collections,
  // and parses nested timestamps outside its transport exception handler.
  static bool _isResponseDecodeError(Object error) =>
      error is TypeError ||
      error is FormatException ||
      error is NoSuchMethodError;

  void _finishVerification(
    Object attempt,
    _Evidence evidence, {
    Session? used,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (!_ownsVerification(attempt)) return;
    _cancelVerification();
    final live = _authClient.currentSession;
    if (used != null &&
        _evidence(live) == evidence &&
        _matchesCredential(used, live)) {
      _failedEvidence = evidence;
    }
    notifyListeners();
    if (error != null) _logAuthStateError(error, stackTrace);
  }

  /// Withdraws a pending verification when its Workspace entry retires.
  ///
  /// The SDK request may still settle; its completion establishes nothing.
  void cancelVerification() => _cancelVerification();

  void _cancelVerification() {
    _verification = null;
    _verificationEvidence = null;
    _lookupSession = null;
  }

  /// Ends the current interval before any listener can act.
  void _revoke() {
    if (_authority == null) return;
    _authority = null;
    _freshPromotionSession = null;
    if (!_disposed) notifyListeners();
  }

  /// Live evidence still belongs to [authority]'s account and session.
  bool _liveQualifies(AdminAuthority authority) {
    final session = _authClient.currentSession;
    final live = _evidence(session);
    return live != null &&
        live.account == authority.accountId &&
        live.session == authority.sessionId &&
        (_isAdmin(session!.user) || identical(_freshPromotionSession, session));
  }

  @override
  Object? get currentDispatchAuthority => _authority;

  @override
  Future<void> prepareDispatchCredential() => _authClient.getSession();

  @override
  String? admitDispatch(Object authority) {
    if (_disposed || !identical(_authority, authority)) return null;
    // The SDK can replace the session before delivering its Auth event.
    if (!_liveQualifies(authority as AdminAuthority)) {
      _revoke();
      return null;
    }
    return _authClient.currentSession!.accessToken;
  }

  @override
  void reportAdminDenied(Object authority, String accessToken) {
    if (_disposed || !identical(_authority, authority)) return;
    final current = authority as AdminAuthority;
    // Only the interval's own authentication session can carry its denial;
    // a refreshed credential of that session still correlates.
    final denied = (account: current.accountId, session: current.sessionId);
    if (_tokenEvidence(accessToken) != denied) return;
    // Explicit retry applies to the denied session, even before its Auth event.
    _failedEvidence = denied;
    _revoke();
  }

  static _Evidence? _evidence(Session? session) {
    final user = session?.user;
    if (session == null || user == null || user.isAnonymous) return null;
    final evidence = _tokenEvidence(session.accessToken);
    return evidence?.account == user.id ? evidence : null;
  }

  static _Evidence? _tokenEvidence(String accessToken) {
    final JwtPayload payload;
    try {
      payload = decodeJwt(accessToken).payload;
    } on AuthInvalidJwtException {
      return null;
    }
    final account = payload.sub;
    final session = payload.claims['session_id'];
    if (account == null ||
        account.isEmpty ||
        session is! String ||
        session.isEmpty) {
      return null;
    }
    return (account: account, session: session);
  }

  /// The current user's e-mail address, when Supabase provides one.
  String? get email => _currentUser?.email;

  /// The current user's display name when the metadata has a string value.
  String? get displayName {
    final name = _currentUser?.userMetadata?['name'];
    return name is String ? name : null;
  }

  Future<Result<void>> _login() async {
    final credentials = _credentials!;
    _credentials = null;
    late final AuthResponse response;
    try {
      response = await _authClient.signInWithPassword(
        email: credentials.email,
        password: credentials.password,
      );
    } on Exception catch (error, stackTrace) {
      if (_disposed) return Result.error(error);
      _logger.log(
        const AdminAuthLoginFailed(),
        error: error,
        stackTrace: stackTrace,
      );
      _syncUser();
      return Result.error(error);
    }
    if (_disposed) return _unavailable();
    _syncUser();
    if (!_correlated(response)) {
      _syncUser();
      return _unavailable();
    }
    // The password grant's user is fresh server evidence for its session.
    final evidence = _evidence(response.session);
    if (evidence != null && _isAdmin(response.user)) {
      _cancelVerification();
      _failedEvidence = null;
      _freshPromotionSession = null;
      _authority = AdminAuthority._(evidence.account, evidence.session);
      notifyListeners();
      return const Result.success(null);
    }

    _logger.log(const AdminAuthLoginRejected());
    // Logging and session notifications may reenter. This invocation-time
    // identity guard is intentionally adjacent to signOut: SDK has no CAS.
    if (!_correlated(response)) {
      _syncUser();
      return _unavailable();
    }
    try {
      await _authClient.signOut();
    } on Exception catch (error, stackTrace) {
      if (_disposed) return Result.error(error);
      _logger.log(
        const AdminAuthLogoutFailed(),
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (_disposed) return _unavailable();
    if (_authClient.currentUser == null) {
      await ensureAnonymousSupabaseSession(
        authClient: _authClient,
        logger: _logger,
      );
    }
    if (_disposed) return _unavailable();
    _syncUser();
    return Result.error(
      Exception("Questo account non ha accesso all'area redazione."),
    );
  }

  bool _correlated(AuthResponse response) {
    final user = response.user;
    final session = response.session;
    final current = _authClient.currentUser;
    return !_disposed &&
        identical(_active, _loginCommand) &&
        user != null &&
        user.id.isNotEmpty &&
        session != null &&
        session.user.id == user.id &&
        identical(session, _authClient.currentSession) &&
        current != null &&
        current.id == user.id &&
        !current.isAnonymous;
  }

  static bool _isAdmin(User? user) =>
      user != null && !user.isAnonymous && user.appMetadata['admin'] == true;

  Future<Result<void>> _logout() async {
    final captured = _logoutEvidence;
    _logoutEvidence = null;
    // A session installed after admission is not this logout's to end.
    if (_evidence(_authClient.currentSession) != captured) {
      return _unavailable();
    }
    try {
      await _authClient.signOut();
    } on Exception catch (error, stackTrace) {
      if (_disposed) return Result.error(error);
      _logger.log(
        const AdminAuthLogoutFailed(),
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (_disposed) return _unavailable();
    if (_authClient.currentUser == null) {
      await ensureAnonymousSupabaseSession(
        authClient: _authClient,
        logger: _logger,
      );
    }
    if (_disposed) return _unavailable();
    _syncUser();
    if (_authClient.currentUser?.isAnonymous ?? false) {
      return const Result.success(null);
    }
    return Result.error(
      Exception('La sessione anonima non è stata ripristinata.'),
    );
  }

  void _syncUser({bool verificationChanged = false}) {
    if (_disposed) return;
    final user = _authClient.currentUser;
    final previous = _currentUser;
    final changed =
        user?.id != previous?.id ||
        user?.email != previous?.email ||
        user?.isAnonymous != previous?.isAnonymous ||
        user?.appMetadata['admin'] != previous?.appMetadata['admin'] ||
        user?.userMetadata?['name'] != previous?.userMetadata?['name'];
    _currentUser = user;
    if (changed || verificationChanged) notifyListeners();
  }

  void _handleAuthStateChange(AuthState observation) {
    if (_disposed) return;
    final authority = _authority;
    // A queued historical observation can end continuity, never grant it.
    if (authority != null &&
        (observation.event == AuthChangeEvent.signedOut ||
            !_liveQualifies(authority))) {
      _revoke();
    }
    final live = _authClient.currentSession;
    if (!identical(_freshPromotionSession, live)) _freshPromotionSession = null;
    final evidence = _evidence(live);
    final pending = _verificationEvidence;
    final lookup = _lookupSession;
    final obsoleteAttempt =
        pending != null &&
        (evidence != pending ||
            (lookup != null && !_matchesCredential(lookup, live)));
    final obsoleteFailure =
        _failedEvidence != null && _failedEvidence != evidence;
    if (obsoleteAttempt) _cancelVerification();
    if (obsoleteFailure) _failedEvidence = null;
    _syncUser(verificationChanged: obsoleteAttempt || obsoleteFailure);
  }

  void _handleAuthStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    if (_isResponseDecodeError(error)) {
      if (_verificationRefreshErrors[error] == true) return;
      if (_pendingVerificationRefreshes == 0) {
        _applyAuthStreamError(error, stackTrace);
        return;
      }
      // GoTrue 2.27.2 broadcasts refresh decoder errors before failing the
      // shared Future with the same object. Let that attempt correlate first.
      Timer.run(() {
        if (_verificationRefreshErrors[error] != true) {
          _applyAuthStreamError(error, stackTrace);
        }
      });
      return;
    }
    _applyAuthStreamError(error, stackTrace);
  }

  void _applyAuthStreamError(Object error, StackTrace stackTrace) {
    if (_disposed) return;
    // Retryable transport or 5xx failures alone are not invalidating evidence;
    // they never establish authority either.
    if (error is! AuthRetryableFetchException) {
      _cancelVerification();
      _revoke();
      _currentUser = null;
      notifyListeners();
    }
    _logAuthStateError(error, stackTrace);
  }

  void _logAuthStateError(Object error, StackTrace? stackTrace) {
    _logger.log(
      const AdminAuthStateError(),
      error: error,
      stackTrace: stackTrace,
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _authority = null;
    _freshPromotionSession = null;
    _cancelVerification();
    _credentials = null;
    for (final command in _commands) {
      final forward = _publicObservers.remove(command)!;
      command.results.removeListener(forward);
      command.isRunningSync.removeListener(forward);
    }
    unawaited(_subscription.cancel());
    _scheduleSettlement();
    // A listener may revoke us while ChangeNotifier is dispatching.
    scheduleMicrotask(super.dispose);
  }
}
