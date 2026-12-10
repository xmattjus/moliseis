import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/repositories/guest_identity_repository_impl.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/data/services/supabase_bound_authorization.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/mock_gotrue_client.dart';
import '../../support/mock_logger.dart';
import '../../support/recording_supabase_functions_http_client.dart';

void main() {
  late ControllableAdminAuth auth;

  group('unbound attempt', () {
    test('reuses the anonymous session admitted with the attempt', () async {
      final guest = makeAuthUser(isAnonymous: true);
      auth = startControllableAdminAuth(initialUser: guest);
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: guest.id,
      );
      expect((result as Success<String>).value, guest.id);
      expect(auth.anonymousCalls, 0);
    });

    test(
      'reuses the permanent staff session admitted with the attempt',
      () async {
        final staff = makeAuthUser(isAdmin: true);
        auth = startControllableAdminAuth(initialUser: staff);
        await auth.settle();
        final result = await auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: staff.id,
        );
        expect((result as Success<String>).value, staff.id);
        expect(auth.anonymousCalls, 0);
      },
    );

    test(
      'never adopts a session installed after a sessionless admission',
      () async {
        auth = startControllableAdminAuth(
          initialUser: makeAuthUser(isAdmin: true),
        );
        await auth.settle();
        final result = await auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: null,
        );
        expect(
          (result as Error<String>).error,
          isA<GuestIdentityUnavailableException>(),
        );
        expect(auth.anonymousCalls, 0);
        expect(auth.admission.isAvailable, isTrue);
      },
    );

    test(
      'a session installed by a reservation listener is never adopted',
      () async {
        auth = startControllableAdminAuth()..setUser(null);
        final successor = makeAuthUser(isAdmin: true);
        void install() {
          if (!auth.admission.isAvailable) auth.setUser(successor);
        }

        auth.admission.addListener(install);
        addTearDown(() => auth.admission.removeListener(install));
        final result = await auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: null,
        );
        expect(
          (result as Error<String>).error,
          isA<GuestIdentityUnavailableException>(),
        );
        expect(auth.anonymousCalls, 0);
        expect(auth.admission.isAvailable, isTrue);
      },
    );

    test('signs in once without a session and then releases', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect((result as Success<String>).value, auth.client.currentUser!.id);
      expect(auth.client.currentUser!.isAnonymous, isTrue);
      expect(auth.anonymousCalls, 1);
      expect(auth.admission.isAvailable, isTrue);
    });

    test('a sign-in failure is an expected failure that releases', () async {
      final failure = AuthRetryableFetchException(message: 'offline');
      auth = startControllableAdminAuth()
        ..setUser(null)
        ..signInAnonymouslyError = failure;
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(
        (result as Error<String>).error,
        isA<AuthRetryableFetchException>(),
      );
      expect(auth.client.currentUser, isNull);
      expect(auth.admission.isAvailable, isTrue);
      expect(
        auth.logger.eventsOfType<SupabaseAuthAnonymousLoginFailed>(),
        hasLength(1),
      );
      final logged = auth.logger
          .firstCallOfType<SupabaseAuthAnonymousLoginFailed>()!;
      expect(logged.error, same(failure));
      expect(logged.stackTrace, isNotNull);
    });
  });

  group('bound attempt never signs in', () {
    test('continues under its current identity', () async {
      final guest = makeAuthUser(isAnonymous: true);
      auth = startControllableAdminAuth(initialUser: guest);
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: guest.id,
      );
      expect((result as Success<String>).value, guest.id);
    });

    test('a lost identity without a session is unavailable', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: 'lost',
      );
      expect(
        (result as Error<String>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(auth.anonymousCalls, 0);
      expect(auth.client.currentUser, isNull);
    });

    test('another current identity is unavailable', () async {
      auth = startControllableAdminAuth();
      final result = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: 'lost',
      );
      expect(
        (result as Error<String>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(auth.anonymousCalls, 0);
    });
  });

  group('shared Auth admission', () {
    const credentials = (email: 'editor@example.com', password: 'secret');

    test('Admin login pending refuses guest sign-in, then the bound '
        'attempt refuses the successor identity', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final password = Completer<AuthResponse>();
      auth.onPassword = () => password.future;
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      await pumpEventQueue();
      final refused = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(
        (refused as Error<String>).error,
        isA<AuthAdmissionBusyException>(),
      );
      expect(auth.anonymousCalls, 0);

      final admin = makeAuthUser(isAdmin: true);
      auth.setUser(admin);
      password.complete(
        AuthResponse(user: admin, session: auth.client.currentSession),
      );
      await pumpEventQueue();
      expect(auth.admission.isAvailable, isTrue);
      await expectLater(
        boundAuthorization(auth.client, 'earlier-guest'),
        throwsA(isA<GuestIdentityUnavailableException>()),
      );
    });

    test('guest sign-in pending refuses Admin login and logout', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final signIn = Completer<AuthResponse>();
      auth.onAnonymous = () => signIn.future;
      final enabledLogin = auth.viewModel.canLogin;
      final pending = auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(enabledLogin, isTrue);
      expect(auth.viewModel.canLogin, isFalse);
      expect(auth.viewModel.canLogout, isFalse);
      // Stale callbacks of controls enabled before the reservation.
      expect(auth.viewModel.requestLogin(credentials), isFalse);
      expect(auth.viewModel.requestLogout(), isFalse);
      // Authentication events cannot release the reservation.
      auth.emit(AuthChangeEvent.tokenRefreshed);
      await pumpEventQueue();
      expect(auth.admission.isAvailable, isFalse);
      expect(auth.passwordCalls, 0);
      expect(auth.signOutCalls, 0);

      final guest = makeAuthUser(isAnonymous: true);
      auth.setUser(guest);
      signIn.complete(
        AuthResponse(user: guest, session: auth.client.currentSession),
      );
      expect(((await pending) as Success<String>).value, guest.id);
      expect(auth.viewModel.canLogin, isTrue);
    });

    test(
      'logout and guest sign-in exclude each other in both orders',
      () async {
        auth = startControllableAdminAuth(
          initialUser: makeAuthUser(isAdmin: true),
        );
        await auth.settle();
        final signOut = Completer<void>();
        auth.onSignOut = () async {
          auth.setUser(null);
          await signOut.future;
        };
        expect(auth.viewModel.requestLogout(), isTrue);
        await pumpEventQueue();
        expect(auth.signOutCalls, 1);
        final refused = await auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: null,
        );
        expect(
          (refused as Error<String>).error,
          isA<AuthAdmissionBusyException>(),
        );
        expect(auth.anonymousCalls, 0);
        signOut.complete();
        await pumpEventQueue();
        expect(auth.client.currentUser, isNull);
        expect(auth.admission.isAvailable, isTrue);

        final signIn = Completer<AuthResponse>();
        auth.onAnonymous = () => signIn.future;
        final pending = auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: null,
        );
        expect(auth.viewModel.requestLogout(), isFalse);
        final guest = makeAuthUser(isAnonymous: true);
        auth.setUser(guest);
        signIn.complete(AuthResponse(user: guest));
        expect(await pending, isA<Success<String>>());
        expect(auth.signOutCalls, 1);
      },
    );

    test('logout never ends a session installed by a reservation '
        'listener', () async {
      auth = startControllableAdminAuth(
        initialUser: makeAuthUser(isAdmin: true),
      );
      await auth.settle();
      final successor = makeAuthUser(isAdmin: true);
      void replace() {
        if (!auth.admission.isAvailable) auth.setUser(successor);
      }

      auth.admission.addListener(replace);
      addTearDown(() => auth.admission.removeListener(replace));
      expect(auth.viewModel.requestLogout(), isTrue);
      await pumpEventQueue();

      expect(auth.signOutCalls, 0);
      expect(auth.client.currentUser?.id, successor.id);
      expect(auth.viewModel.logoutSnapshot.data, isA<Error<void>>());
      expect(auth.admission.isAvailable, isTrue);
    });

    test('a second intent before deferred action entry is refused', () async {
      auth = startControllableAdminAuth()..setUser(null);
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      // Same synchronous stack: command_it has not entered the login action.
      final refused = auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(auth.passwordCalls, 0);
      expect(
        ((await refused) as Error<String>).error,
        isA<AuthAdmissionBusyException>(),
      );
      await pumpEventQueue();
      expect(auth.passwordCalls, 1);
      expect(auth.anonymousCalls, 0);
    });

    test(
      'a reservation notification cannot admit a competing intent',
      () async {
        auth = startControllableAdminAuth()..setUser(null);
        bool? reentrant;
        void listener() =>
            reentrant ??= auth.viewModel.requestLogin(credentials);
        auth.admission.addListener(listener);
        addTearDown(() => auth.admission.removeListener(listener));
        final signIn = Completer<AuthResponse>();
        auth.onAnonymous = () => signIn.future;
        final pending = auth.guestIdentityRepository.obtainIdentity(
          expectedIdentity: null,
        );
        expect(reentrant, isFalse);
        signIn.complete(AuthResponse());
        await pending;
        await pumpEventQueue();
        expect(auth.passwordCalls, 0);
      },
    );

    test('a disposed Admin owner keeps the shared reservation until its '
        'login settles, then a guest sign-in can take it', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final password = Completer<AuthResponse>();
      auth.onPassword = () => password.future;
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      await pumpEventQueue();
      expect(auth.passwordCalls, 1);
      var notifications = 0;
      auth.viewModel
        ..addListener(() => notifications++)
        ..dispose();
      await pumpEventQueue();
      expect(auth.admission.isAvailable, isFalse);

      password.completeError(const AuthException('rejected'));
      await pumpEventQueue();
      expect(auth.admission.isAvailable, isTrue);
      expect(notifications, 0);
      final guest = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(guest, isA<Success<String>>());
      expect(auth.anonymousCalls, 1);
    });

    test('rejected-login cleanup keeps the login reservation and leaves '
        'no session', () async {
      auth = startControllableAdminAuth()..setUser(null);
      final cleanup = Completer<void>();
      auth.onPassword = () async {
        final user = makeAuthUser();
        auth.setUser(user);
        return AuthResponse(user: user, session: auth.client.currentSession);
      };
      auth.onSignOut = () async {
        auth.setUser(null);
        await cleanup.future;
      };
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      await pumpEventQueue();
      expect(auth.signOutCalls, 1);
      expect(auth.admission.isAvailable, isFalse);
      final refused = await auth.guestIdentityRepository.obtainIdentity(
        expectedIdentity: null,
      );
      expect(
        (refused as Error<String>).error,
        isA<AuthAdmissionBusyException>(),
      );
      cleanup.complete();
      await pumpEventQueue();
      expect(auth.viewModel.loginSnapshot.data, isA<Error<void>>());
      expect(auth.client.currentUser, isNull);
      expect(auth.anonymousCalls, 0);
      expect(auth.admission.isAvailable, isTrue);
    });
  });

  // Pins the installed SDK: `Supabase.initialize` installs the persisted
  // session as-is through `setInitialSession`, even when expired. A retryable
  // refresh failure keeps it; only a rejected refresh removes it.
  group('SDK session recovery', () {
    const guest = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    late RecordingSupabaseFunctionsHttpClient http;
    late SupabaseClient client;
    late GuestIdentityRepositoryImpl recovering;

    setUp(() async {
      http = RecordingSupabaseFunctionsHttpClient();
      client = SupabaseClient(
        'https://test-project.supabase.co',
        'test-key',
        httpClient: http,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      addTearDown(client.dispose);
      recovering = GuestIdentityRepositoryImpl(
        authClient: client.auth,
        admission: SupabaseAuthAdmission(),
        logger: MockLogger(),
      );
      final persisted = makeAuthSession(
        makeAuthUser(id: guest, isAnonymous: true),
        expiresAt: 1,
        refreshToken: 'refresh-guest',
      );
      await client.auth.setInitialSession(jsonEncode(persisted.toJson()));
    });

    test('an expired persisted session is still the bound identity', () async {
      final result = await recovering.obtainIdentity(expectedIdentity: guest);
      expect((result as Success<String>).value, guest);
      expect(http.requests, isEmpty);
    });

    test('a retryable refresh failure keeps the bound identity', () async {
      http.error = const SocketException('offline');
      await expectLater(
        client.auth.getSession(),
        throwsA(isA<AuthRetryableFetchException>()),
      );
      final result = await recovering.obtainIdentity(expectedIdentity: guest);
      expect((result as Success<String>).value, guest);
    });

    test('a rejected refresh makes the identity unavailable', () async {
      final changes = <void>[];
      final subscription = recovering.identityChanges.listen(
        changes.add,
        onError: (Object _) {},
      );
      addTearDown(subscription.cancel);
      http.queueJson({
        'code': 'refresh_token_not_found',
        'message': 'Invalid Refresh Token',
      }, status: 400);
      await expectLater(
        client.auth.getSession(),
        throwsA(isA<AuthException>()),
      );
      await pumpEventQueue();
      expect(changes, isNotEmpty);
      final result = await recovering.obtainIdentity(expectedIdentity: guest);
      expect(
        (result as Error<String>).error,
        isA<GuestIdentityUnavailableException>(),
      );
    });
  });
}
