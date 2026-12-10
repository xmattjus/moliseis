import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/data/repositories/guest_identity_repository_impl.dart';
import 'package:moliseis/data/services/supabase_anonymous_session.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../support/mock_gotrue_client.dart';

void main() {
  late ControllableAdminAuth auth;
  late GuestIdentityRepositoryImpl repository;

  void build({User? initialUser}) {
    auth = ControllableAdminAuth(initialUser: initialUser);
    addTearDown(auth.dispose);
    repository = GuestIdentityRepositoryImpl(
      authClient: auth.client,
      admission: auth.admission,
      logger: auth.logger,
    );
  }

  group('unbound attempt', () {
    test('reuses an existing anonymous session without signing in', () async {
      final guest = makeAuthUser(isAnonymous: true);
      build(initialUser: guest);
      final result = await repository.obtainIdentity();
      expect((result as Success<String>).value, guest.id);
      expect(auth.anonymousCalls, 0);
    });

    test('reuses a permanent staff session', () async {
      final staff = makeAuthUser(isAdmin: true);
      build(initialUser: staff);
      await auth.settle();
      final result = await repository.obtainIdentity();
      expect((result as Success<String>).value, staff.id);
      expect(auth.anonymousCalls, 0);
    });

    test('signs in once without a session and then releases', () async {
      build();
      auth.setUser(null);
      final result = await repository.obtainIdentity();
      expect((result as Success<String>).value, auth.client.currentUser!.id);
      expect(auth.client.currentUser!.isAnonymous, isTrue);
      expect(auth.anonymousCalls, 1);
      expect(auth.admission.isAvailable, isTrue);
    });

    test('a sign-in failure is an expected failure that releases', () async {
      build();
      auth
        ..setUser(null)
        ..signInAnonymouslyError = AuthRetryableFetchException(
          message: 'offline',
        );
      final result = await repository.obtainIdentity();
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
    });
  });

  group('bound attempt never signs in', () {
    test('continues under its current identity', () async {
      final guest = makeAuthUser(isAnonymous: true);
      build(initialUser: guest);
      final result = await repository.obtainIdentity(boundIdentity: guest.id);
      expect((result as Success<String>).value, guest.id);
    });

    test('a lost identity without a session is unavailable', () async {
      build();
      auth.setUser(null);
      final result = await repository.obtainIdentity(boundIdentity: 'lost');
      expect(
        (result as Error<String>).error,
        isA<GuestIdentityUnavailableException>(),
      );
      expect(auth.anonymousCalls, 0);
      expect(auth.client.currentUser, isNull);
    });

    test('another current identity is unavailable', () async {
      build();
      final result = await repository.obtainIdentity(boundIdentity: 'lost');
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
      build();
      auth.setUser(null);
      final password = Completer<AuthResponse>();
      auth.onPassword = () => password.future;
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      await pumpEventQueue();
      final refused = await repository.obtainIdentity();
      expect((refused as Error<String>).error, isNot(isA<AuthException>()));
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
      build();
      auth.setUser(null);
      final signIn = Completer<AuthResponse>();
      auth.onAnonymous = () => signIn.future;
      final enabledLogin = auth.viewModel.canLogin;
      final pending = repository.obtainIdentity();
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
        build(initialUser: makeAuthUser(isAdmin: true));
        await auth.settle();
        final signOut = Completer<void>();
        auth.onSignOut = () async {
          auth.setUser(null);
          await signOut.future;
        };
        expect(auth.viewModel.requestLogout(), isTrue);
        await pumpEventQueue();
        expect(auth.signOutCalls, 1);
        final refused = await repository.obtainIdentity();
        expect(refused, isA<Error<String>>());
        expect(auth.anonymousCalls, 0);
        signOut.complete();
        await pumpEventQueue();
        expect(auth.client.currentUser, isNull);
        expect(auth.admission.isAvailable, isTrue);

        final signIn = Completer<AuthResponse>();
        auth.onAnonymous = () => signIn.future;
        final pending = repository.obtainIdentity();
        expect(auth.viewModel.requestLogout(), isFalse);
        final guest = makeAuthUser(isAnonymous: true);
        auth.setUser(guest);
        signIn.complete(AuthResponse(user: guest));
        expect(await pending, isA<Success<String>>());
        expect(auth.signOutCalls, 1);
      },
    );

    test('a second intent before deferred action entry is refused', () async {
      build();
      auth.setUser(null);
      expect(auth.viewModel.requestLogin(credentials), isTrue);
      // Same synchronous stack: command_it has not entered the login action.
      final refused = repository.obtainIdentity();
      expect(auth.passwordCalls, 0);
      expect(await refused, isA<Error<String>>());
      await pumpEventQueue();
      expect(auth.passwordCalls, 1);
      expect(auth.anonymousCalls, 0);
    });

    test(
      'a reservation notification cannot admit a competing intent',
      () async {
        build();
        auth.setUser(null);
        bool? reentrant;
        void listener() =>
            reentrant ??= auth.viewModel.requestLogin(credentials);
        auth.admission.addListener(listener);
        addTearDown(() => auth.admission.removeListener(listener));
        final signIn = Completer<AuthResponse>();
        auth.onAnonymous = () => signIn.future;
        final pending = repository.obtainIdentity();
        expect(reentrant, isFalse);
        signIn.complete(AuthResponse());
        await pending;
        await pumpEventQueue();
        expect(auth.passwordCalls, 0);
      },
    );

    test('rejected-login cleanup keeps the login reservation and leaves '
        'no session', () async {
      build();
      auth.setUser(null);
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
      expect(await repository.obtainIdentity(), isA<Error<String>>());
      cleanup.complete();
      await pumpEventQueue();
      expect(auth.viewModel.loginSnapshot.data, isA<Error<void>>());
      expect(auth.client.currentUser, isNull);
      expect(auth.anonymousCalls, 0);
      expect(auth.admission.isAvailable, isTrue);
    });
  });
}
