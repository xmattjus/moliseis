import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../support/mock_gotrue_client.dart';

/// Continuous Admin authority, authentication-session correlation and
/// explicit server denial (tasks 1.1 and 1.2).
void main() {
  const account = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
  const other = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';

  User admin([String id = account, Object? flag = true]) => User.fromJson({
    ...makeAuthUser(isAdmin: true).toJson(),
    'id': id,
    'app_metadata': {'admin': flag},
  })!;

  late ControllableAdminAuth auth;

  Future<AdminAuthority> established() async {
    auth = ControllableAdminAuth(initialUser: admin());
    await auth.settle();
    return auth.viewModel.authority!;
  }

  tearDown(() => auth.dispose());

  /// An Admin session whose verification starts only when the test asks.
  void unverified() {
    auth = ControllableAdminAuth()..setUser(admin());
  }

  group('fresh authorization', () {
    test('cached Admin metadata alone confers nothing until online lookup', () {
      auth = ControllableAdminAuth(initialUser: admin());
      expect(auth.viewModel.isVerifying, isTrue);
      expect(auth.viewModel.authority, isNull);
    });

    test('strict metadata rejects non-boolean truthy values', () async {
      for (final flag in <Object?>['true', 1, 'yes', null]) {
        auth = ControllableAdminAuth(initialUser: admin(account, flag));
        auth.viewModel.requestVerification();
        await auth.settle();
        expect(auth.viewModel.authority, isNull, reason: '$flag');
        expect(auth.viewModel.verificationFailed, isTrue, reason: '$flag');
        auth.dispose();
      }
      auth = ControllableAdminAuth();
    });

    test(
      'a demoted fresh lookup fails although cached metadata is Admin',
      () async {
        auth = ControllableAdminAuth(initialUser: admin())
          ..onGetUser = (_) async =>
              UserResponse.fromJson(admin(account, false).toJson());
        await auth.settle();
        expect(auth.viewModel.authority, isNull);
        expect(auth.viewModel.verificationFailed, isTrue);
      },
    );

    test(
      'lookup uses the credential current after a same-session refresh',
      () async {
        unverified();
        final initialToken = auth.client.currentSession!.accessToken;
        final hold = Completer<Session?>();
        auth.onGetSession = () => hold.future;
        String? looked;
        auth.onGetUser = (token) async {
          looked = token;
          return UserResponse.fromJson(admin().toJson());
        };
        auth.viewModel.requestVerification();
        await auth.settle();
        auth
          ..refreshToken()
          ..emit(AuthChangeEvent.tokenRefreshed);
        await auth.settle();
        expect(auth.viewModel.isVerifying, isTrue, reason: 'same session');
        hold.complete(auth.client.currentSession);
        await auth.settle();
        expect(auth.viewModel.authority, isNotNull);
        expect(looked, auth.client.currentSession!.accessToken);
        expect(looked, isNot(initialToken));
      },
    );

    test(
      'session replaced during credential refresh supersedes validation',
      () async {
        unverified();
        final hold = Completer<Session?>();
        auth.onGetSession = () => hold.future;
        auth.viewModel.requestVerification();
        await auth.settle();
        auth
          ..setUser(admin())
          ..emit(AuthChangeEvent.signedIn);
        await auth.settle();
        hold.complete(auth.client.currentSession);
        await auth.settle();
        expect(auth.viewModel.authority, isNull);
        expect(auth.getUserCalls, 0);
      },
    );

    test('obsolete success across A -> invalid -> A cannot grant', () async {
      auth = ControllableAdminAuth(initialUser: admin());
      final lookup = Completer<UserResponse>();
      auth.onGetUser = (_) => lookup.future;
      await auth.settle();
      auth
        ..setUser(null)
        ..emit(AuthChangeEvent.signedOut)
        ..setUser(admin())
        ..emit(AuthChangeEvent.signedIn);
      await auth.settle();
      lookup.complete(UserResponse.fromJson(admin().toJson()));
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
      expect(auth.viewModel.verificationFailed, isFalse);
    });

    test('obsolete failure cannot mark the successor session failed', () async {
      auth = ControllableAdminAuth(initialUser: admin());
      final lookup = Completer<UserResponse>();
      auth.onGetUser = (_) => lookup.future;
      await auth.settle();
      auth
        ..setUser(admin())
        ..emit(AuthChangeEvent.signedIn);
      await auth.settle();
      lookup.completeError(AuthRetryableFetchException(message: 'offline'));
      await auth.settle();
      expect(auth.viewModel.verificationFailed, isFalse);
    });

    test(
      'failed offline refresh leaves safe retry; explicit retry authorizes',
      () async {
        unverified();
        auth.onGetSession = () async =>
            throw AuthRetryableFetchException(message: 'offline');
        auth.viewModel.requestVerification();
        await auth.settle();
        expect(auth.viewModel.authority, isNull);
        expect(auth.viewModel.verificationFailed, isTrue);
        auth.onGetSession = null;
        expect(auth.viewModel.requestVerification(), isTrue);
        await auth.settle();
        expect(auth.viewModel.authority, isNotNull);
      },
    );

    test(
      'pending validation exposes nothing and departure makes it inert',
      () async {
        auth = ControllableAdminAuth(initialUser: admin());
        final lookup = Completer<UserResponse>();
        auth.onGetUser = (_) => lookup.future;
        await auth.settle();
        expect(auth.viewModel.isVerifying, isTrue);
        expect(auth.viewModel.authority, isNull);
        // Workspace departure withdraws the attempt; its completion is inert.
        auth.viewModel.cancelVerification();
        expect(auth.viewModel.isVerifying, isFalse);
        lookup.complete(UserResponse.fromJson(admin().toJson()));
        await auth.settle();
        expect(auth.viewModel.authority, isNull);
        // A later entry verifies again with fresh evidence.
        auth.onGetUser = null;
        expect(auth.viewModel.requestVerification(), isTrue);
        await auth.settle();
        expect(auth.viewModel.authority, isNotNull);
      },
    );
  });

  group('authentication-session continuity', () {
    test('same-session token refresh preserves the exact interval', () async {
      final interval = await established();
      auth
        ..refreshToken()
        ..emit(AuthChangeEvent.tokenRefreshed);
      await auth.settle();
      expect(auth.viewModel.authority, same(interval));
      expect(
        auth.viewModel.admitDispatch(interval),
        auth.client.currentSession!.accessToken,
      );
    });

    test('S1 -> S2 for the same Admin account ends the interval', () async {
      final interval = await established();
      auth
        ..setUser(admin())
        ..emit(AuthChangeEvent.signedIn);
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
      expect(auth.viewModel.admitDispatch(interval), isNull);
    });

    test(
      'S2 installed before SDK delivery revokes at live dispatch check',
      () async {
        final interval = await established();
        var notified = 0;
        auth.viewModel.addListener(() => notified++);
        auth.setUser(admin()); // no event delivered yet
        expect(auth.viewModel.admitDispatch(interval), isNull);
        expect(auth.viewModel.authority, isNull);
        expect(notified, 1);
      },
    );

    test('A -> B account replacement ends the interval', () async {
      await established();
      auth
        ..setUser(admin(other))
        ..emit(AuthChangeEvent.signedIn);
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });

    test('demotion observed on refresh ends the interval', () async {
      await established();
      auth
        ..refreshToken(user: admin(account, false))
        ..emit(AuthChangeEvent.tokenRefreshed);
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });

    test('missing session_id ends an established interval', () async {
      final interval = await established();
      final user = auth.client.currentUser!;
      auth.setSession(
        Session(
          accessToken: makeAccessToken(subject: user.id),
          tokenType: 'bearer',
          user: user,
        ),
      );
      expect(auth.viewModel.admitDispatch(interval), isNull);
      expect(auth.viewModel.authority, isNull);
    });

    test('missing session_id never establishes authority', () async {
      final user = admin();
      auth = ControllableAdminAuth(initialUser: user)
        ..setSession(
          Session(
            accessToken: makeAccessToken(subject: user.id),
            tokenType: 'bearer',
            user: user,
          ),
        );
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
      expect(auth.viewModel.requestVerification(), isFalse);
    });

    test('retryable stream error preserves established authority', () async {
      final interval = await established();
      auth.events.addError(AuthRetryableFetchException(message: '503'));
      await auth.settle();
      expect(auth.viewModel.authority, same(interval));
      auth
        ..refreshToken()
        ..emit(AuthChangeEvent.tokenRefreshed);
      await auth.settle();
      expect(auth.viewModel.authority, same(interval));
    });

    test('non-retryable stream error revokes immediately', () async {
      await established();
      auth.events.addError(const AuthException('broken'));
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });

    test('retryable error grants nothing before establishment', () async {
      unverified();
      auth.onGetSession = () async =>
          throw AuthRetryableFetchException(message: 'offline');
      auth.events.addError(AuthRetryableFetchException(message: 'offline'));
      auth.viewModel.requestVerification();
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });

    test('signedOut observation ends continuity', () async {
      await established();
      auth.emit(AuthChangeEvent.signedOut);
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });
  });

  group('explicit server denial', () {
    test(
      'current denial revokes before listeners act, without SDK event',
      () async {
        final interval = await established();
        AdminAuthority? seen = interval;
        auth.viewModel.addListener(() => seen = auth.viewModel.authority);
        final token = auth.viewModel.admitDispatch(interval)!;
        auth.viewModel.reportAdminDenied(interval, token);
        expect(seen, isNull);
        expect(auth.viewModel.admitDispatch(interval), isNull);
        expect(auth.viewModel.requestVerification(), isTrue);
      },
    );

    test(
      'denial with a refreshed credential of the same session still revokes',
      () async {
        final interval = await established();
        final token = auth.viewModel.admitDispatch(interval)!;
        auth
          ..refreshToken()
          ..emit(AuthChangeEvent.tokenRefreshed);
        await auth.settle();
        auth.viewModel.reportAdminDenied(interval, token);
        expect(auth.viewModel.authority, isNull);
      },
    );

    test(
      'late denial from an obsolete interval leaves its successor',
      () async {
        final old = await established();
        final token = auth.viewModel.admitDispatch(old)!;
        auth
          ..setUser(admin())
          ..emit(AuthChangeEvent.signedIn);
        await auth.settle();
        auth.viewModel.requestVerification();
        await auth.settle();
        final successor = auth.viewModel.authority!;
        auth.viewModel.reportAdminDenied(old, token);
        expect(auth.viewModel.authority, same(successor));
      },
    );

    test('denial carrying another session credential is ignored', () async {
      final interval = await established();
      final foreign = makeAccessToken(subject: account, sessionId: 'other');
      auth.viewModel.reportAdminDenied(interval, foreign);
      expect(auth.viewModel.authority, same(interval));
    });
  });

  test('logout ends the interval before deferred sign-out', () async {
    final interval = await established();
    expect(auth.viewModel.requestLogout(), isTrue);
    expect(auth.viewModel.authority, isNull);
    expect(auth.viewModel.admitDispatch(interval), isNull);
    await pumpEventQueue();
    expect(auth.signOutCalls, 1);
  });

  test('deferred logout never signs out a session installed later', () async {
    await established();
    expect(auth.viewModel.requestLogout(), isTrue);
    auth.setUser(admin(other));
    await pumpEventQueue();
    expect(auth.signOutCalls, 0);
  });
}
