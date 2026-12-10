import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moliseis/data/repositories/guest_identity_repository_impl.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'mock_logger.dart';

/// Mocktail double for [GoTrueClient].
final class MockGoTrueClient extends Mock implements GoTrueClient {}

/// Mocktail double for [User].
final class MockUser extends Mock implements User {}

/// Mocktail double for [AuthResponse].
final class MockAuthResponse extends Mock implements AuthResponse {}

var _nextAuthUserId = 0;

/// Creates a concrete Supabase user for authentication tests.
///
/// Anonymous users have no e-mail by default so tests cannot accidentally
/// rely on an address that Supabase anonymous sessions do not provide.
User makeAuthUser({
  String? id,
  bool isAdmin = false,
  bool isAnonymous = false,
  String? email,
  String? name,
  String? displayName,
}) {
  final now = DateTime.utc(2026).toIso8601String();
  return User(
    id: id ?? 'test-auth-user-${_nextAuthUserId++}',
    appMetadata: {'admin': isAdmin},
    userMetadata: <String, dynamic>{
      if (name case final String name) 'name': name,
      if (displayName case final String displayName)
        'display_name': displayName,
    },
    aud: 'authenticated',
    createdAt: now,
    updatedAt: now,
    isAnonymous: isAnonymous,
    email: email ?? (isAnonymous ? null : 'editor@example.com'),
  );
}

/// A real [AdminAuthViewModel] driven by a controllable [MockGoTrueClient].
///
/// The current user is backed by one mutable variable. Harness behaviours
/// update that variable instead of layering mocktail getter stubs.
final class ControllableAdminAuth {
  /// Creates the harness, defaulting to a concrete anonymous user.
  ControllableAdminAuth({
    User? initialUser,
    MockLogger? logger,
    SupabaseAuthAdmission? admission,
  }) : logger = logger ?? MockLogger(),
       admission = admission ?? SupabaseAuthAdmission() {
    _registerFallbackValues();
    client = MockGoTrueClient();
    events = StreamController<AuthState>.broadcast();
    _currentUser = initialUser ?? makeAuthUser(isAnonymous: true);
    _currentSession = makeAuthSession(_currentUser!);

    when(() => client.currentUser).thenAnswer((_) => _currentUser);
    when(() => client.currentSession).thenAnswer((_) => _currentSession);
    when(
      () => client.signInWithPassword(
        email: any(named: 'email'),
        password: any(named: 'password'),
      ),
    ).thenAnswer((invocation) async {
      passwordCalls++;
      capturedEmail = invocation.namedArguments[#email] as String;
      capturedPassword = invocation.namedArguments[#password] as String;
      final handler = onPassword;
      if (handler != null) return await handler();
      final user = makeAuthUser(isAdmin: true);
      setUser(user);
      return AuthResponse(user: user, session: _currentSession);
    });
    when(() => client.onAuthStateChange).thenAnswer((_) => events.stream);
    when(() => client.getSession()).thenAnswer((_) async {
      getSessionCalls++;
      final handler = onGetSession;
      if (handler != null) return await handler();
      return _currentSession;
    });
    when(() => client.getUser(any())).thenAnswer((invocation) async {
      getUserCalls++;
      final token = invocation.positionalArguments.first as String?;
      final handler = onGetUser;
      if (handler != null) return await handler(token);
      return UserResponse.fromJson(_currentUser!.toJson());
    });
    when(() => client.signInAnonymously()).thenAnswer((_) async {
      anonymousCalls++;
      final handler = onAnonymous;
      if (handler != null) return await handler();
      final error = signInAnonymouslyError;
      if (error != null) _throwConfiguredError(error);

      setUser(makeAuthUser(isAnonymous: true));
      return AuthResponse(user: _currentUser, session: _currentSession);
    });
    when(() => client.signOut()).thenAnswer((_) async {
      signOutCalls++;
      beforeSignOut?.call();
      final handler = onSignOut;
      if (handler != null) return await handler();
      setUser(null);
      afterSignOut?.call();
      final error = signOutError;
      if (error != null) _throwConfiguredError(error);
    });

    viewModel = AdminAuthViewModel(
      authClient: client,
      admission: this.admission,
      logger: this.logger,
    );
    // Admin fixtures start fresh online verification like the Workspace entry.
    if (initialUser?.appMetadata['admin'] == true) {
      viewModel.requestVerification();
    }
  }

  /// Completes the in-flight fresh verification with the default stubs.
  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.value();
    }
  }

  User? _currentUser;
  Session? _currentSession;

  /// Independent SDK operation controls and invocation counters.
  Future<AuthResponse> Function()? onPassword;
  Future<AuthResponse> Function()? onAnonymous;
  Future<void> Function()? onSignOut;
  void Function()? beforeSignOut;
  void Function()? afterSignOut;
  int passwordCalls = 0;
  int anonymousCalls = 0;
  int signOutCalls = 0;
  int getSessionCalls = 0;
  int getUserCalls = 0;
  Future<Session?> Function()? onGetSession;
  Future<UserResponse> Function(String? token)? onGetUser;
  String? capturedEmail;
  String? capturedPassword;

  /// The mocked Supabase authentication client.
  late final MockGoTrueClient client;

  /// Broadcast source for Supabase authentication-state events.
  late final StreamController<AuthState> events;

  /// The logging double passed to [viewModel].
  final MockLogger logger;

  /// The shared reservation the harness ViewModel uses.
  final SupabaseAuthAdmission admission;

  /// The real view model controlled by this harness.
  late final AdminAuthViewModel viewModel;

  /// The real guest repository on this harness's client, admission and logger.
  late final GuestIdentityRepositoryImpl guestIdentityRepository =
      GuestIdentityRepositoryImpl(
        authClient: client,
        admission: admission,
        logger: logger,
      );

  /// Error thrown by anonymous sign-in instead of installing an anonymous user.
  Object? signInAnonymouslyError;

  /// Error thrown after the sign-out stub removes the current user.
  Object? signOutError;

  /// Updates the backing user without emitting an auth-state event.
  ///
  /// This remains a method so tests can separately control state mutation and
  /// auth-event emission.
  void setUser(User? user, {String? sessionId}) {
    _currentUser = user;
    _currentSession = user == null
        ? null
        : makeAuthSession(user, sessionId: sessionId);
  }

  /// Rotates the access token within the current authentication session.
  void refreshToken({User? user}) {
    final current = _currentSession!;
    final next = user ?? current.user;
    _currentUser = next;
    _currentSession = makeAuthSession(
      next,
      sessionId: authSessionIdOf(current.accessToken),
    );
  }

  /// Installs an exact Session independently of an SDK response.
  void setSession(Session? session) {
    _currentSession = session;
    _currentUser = session?.user;
  }

  /// Emits an authentication event for the current backing user.
  void emit(AuthChangeEvent change) {
    events.add(AuthState(change, null));
  }

  /// Closes the event stream and disposes the real view model.
  void dispose() {
    unawaited(events.close());
    viewModel.dispose();
  }
}

/// Creates a [ControllableAdminAuth] disposed when the current test ends.
ControllableAdminAuth startControllableAdminAuth({User? initialUser}) {
  final auth = ControllableAdminAuth(initialUser: initialUser);
  addTearDown(auth.dispose);
  return auth;
}

void _registerFallbackValues() {
  registerFallbackValue('');
  registerFallbackValue(AuthResponse());
  registerFallbackValue(const AuthState(AuthChangeEvent.initialSession, null));
}

Never _throwConfiguredError(Object error) {
  if (error is Error) throw error;
  if (error is Exception) throw error;
  throw Exception(error);
}

var _nextAuthSessionId = 0;
var _nextAuthTokenId = 0;

/// Encodes an unsigned test JWT with the claims Admin authority correlates.
String makeAccessToken({
  required String subject,
  String? sessionId,
  int expiresAt = 4102444800,
}) {
  String encode(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return [
    encode({'alg': 'HS256', 'typ': 'JWT'}),
    encode({
      'sub': subject,
      'session_id': ?sessionId,
      'exp': expiresAt,
      'jti': 'token-${_nextAuthTokenId++}',
    }),
    encode('signature'),
  ].join('.');
}

/// Reads the `session_id` claim of a token produced by [makeAccessToken].
String? authSessionIdOf(String token) =>
    decodeJwt(token).payload.claims['session_id'] as String?;

/// Creates a concrete session with a fresh authentication session by default.
///
/// [expiresAt] (seconds since epoch) and [refreshToken] let tests drive the
/// SDK's refresh of a real [GoTrueClient].
Session makeAuthSession(
  User user, {
  String? sessionId,
  int expiresAt = 4102444800,
  String? refreshToken,
}) => Session(
  accessToken: makeAccessToken(
    subject: user.id,
    sessionId: sessionId ?? 'auth-session-${_nextAuthSessionId++}',
    expiresAt: expiresAt,
  ),
  refreshToken: refreshToken,
  tokenType: 'bearer',
  user: user,
);

/// Records Auth logs before a test-controlled reentrant application callback.
final class AdminAuthRecordingLogger extends MockLogger {
  /// Optional hook invoked after the ordinary recording behavior.
  void Function(LogEvent event)? onLog;

  @override
  void log(
    LogEvent event, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?>? extra,
  }) {
    super.log(event, error: error, stackTrace: stackTrace, extra: extra);
    onLog?.call(event);
  }
}

/// Holds SDK storage cleanup so sign-out delivery can follow replacement.
final class HeldAuthStorage implements GotrueAsyncStorage {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  Future<String?> getItem({required String key}) async => null;

  @override
  Future<void> setItem({required String key, required String value}) async {}

  @override
  Future<void> removeItem({required String key}) {
    entered.complete();
    return release.future;
  }
}
