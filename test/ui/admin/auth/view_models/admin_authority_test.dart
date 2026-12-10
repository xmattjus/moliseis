import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../support/mock_gotrue_client.dart';
import '../../../../support/mock_logger.dart';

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

    for (final failure in [false, true]) {
      test(
        'rotated lookup cannot establish or fail the successor ($failure)',
        () async {
          unverified();
          final old = Completer<UserResponse>();
          final successor = Completer<UserResponse>();
          final seen = <String?>[];
          auth.onGetUser = (token) {
            seen.add(token);
            return seen.length == 1 ? old.future : successor.future;
          };
          expect(auth.viewModel.requestVerification(), isTrue);
          await auth.settle();
          auth
            ..refreshToken(user: admin())
            ..emit(AuthChangeEvent.tokenRefreshed);
          await auth.settle();
          expect(auth.viewModel.requestVerification(), isTrue);
          await auth.settle();
          expect(seen, hasLength(2));
          expect(seen.first, isNot(seen.last));
          if (failure) {
            old.completeError(AuthRetryableFetchException(message: 'old'));
          } else {
            old.complete(UserResponse.fromJson(admin().toJson()));
          }
          await auth.settle();
          expect(auth.viewModel.authority, isNull);
          expect(auth.viewModel.isVerifying, isTrue);
          expect(auth.viewModel.verificationFailed, isFalse);
          successor.complete(UserResponse.fromJson(admin().toJson()));
          await auth.settle();
          expect(auth.viewModel.authority, isNotNull);
        },
      );
    }

    test('undelivered rotation makes a completed lookup obsolete', () async {
      unverified();
      final lookup = Completer<UserResponse>();
      auth.onGetUser = (_) => lookup.future;
      auth.viewModel.requestVerification();
      await auth.settle();
      auth.refreshToken(user: admin(account, false));
      lookup.complete(UserResponse.fromJson(admin().toJson()));
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
      expect(auth.viewModel.isVerifying, isFalse);
      expect(auth.viewModel.verificationFailed, isFalse);
    });

    Session expired(Session session) {
      final parts = session.accessToken.split('.');
      final claims = {
        'sub': session.user.id,
        'session_id': authSessionIdOf(session.accessToken),
        'exp': 1,
      };
      parts[1] = base64Url
          .encode(utf8.encode(jsonEncode(claims)))
          .replaceAll('=', '');
      return Session(
        accessToken: parts.join('.'),
        refreshToken: 'expired-test-refresh',
        tokenType: session.tokenType,
        user: session.user,
      );
    }

    test(
      'an expired current credential refuses dispatch and retains authority',
      () async {
        final interval = await established();
        final original = auth.client.currentSession!;
        auth.setSession(expired(original));
        expect(auth.viewModel.admitDispatch(interval), isNull);
        expect(auth.viewModel.authority, same(interval));
        auth.setSession(original);
        expect(auth.viewModel.admitDispatch(interval), original.accessToken);
      },
    );

    test(
      'malformed credential preparation settles once with the pinned SDK',
      () async {
        unverified();
        final user = admin();
        final pending = makeAuthSession(user);
        final client = GoTrueClient(
          autoRefreshToken: false,
          httpClient: MockClient(
            (request) async => http.Response(
              request.url.path.endsWith('/token')
                  ? '[]'
                  : jsonEncode(user.toJson()),
              200,
            ),
          ),
        );
        addTearDown(client.dispose);
        await client.setInitialSession(jsonEncode(pending.toJson()));
        final logger = MockLogger();
        final vm = AdminAuthViewModel(
          authClient: client,
          admission: SupabaseAuthAdmission(),
          logger: logger,
        );
        addTearDown(vm.dispose);
        expect(vm.requestVerification(), isTrue);
        await Future<void>(() {});
        final interval = vm.authority!;
        await client.setInitialSession(jsonEncode(expired(pending).toJson()));
        final prepared = await vm.prepareDispatchCredential();
        expect(prepared, isA<Error<void>>());
        expect(vm.authority, same(interval));
        expect(vm.admitDispatch(interval), isNull);
        final logs = logger.calls.where((entry) => entry.error is TypeError);
        expect(logs, hasLength(1));
        expect(logs.single.stackTrace, isNotNull);
      },
    );

    for (final (refresh, malformedBody, errorType) in [
      (false, <Object?>[], TypeError),
      (false, {'id': account, 'identities': 'bad'}, NoSuchMethodError),
      (
        false,
        {
          'id': account,
          'factors': [
            {'id': 'bad'},
          ],
        },
        FormatException,
      ),
      (true, <Object?>[], TypeError),
    ]) {
      test(
        'malformed SDK ${refresh ? 'refresh' : 'lookup'} $errorType can retry',
        () async {
          unverified();
          final user = admin();
          final session = makeAuthSession(user);
          var malformed = true;
          final client = GoTrueClient(
            autoRefreshToken: false,
            httpClient: MockClient((request) async {
              final tokenRequest = request.url.path.endsWith('/token');
              final body = malformed && tokenRequest == refresh
                  ? malformedBody
                  : tokenRequest
                  ? session.toJson()
                  : user.toJson();
              return http.Response(jsonEncode(body), 200);
            }),
          );
          addTearDown(client.dispose);
          await client.setInitialSession(
            jsonEncode((refresh ? expired(session) : session).toJson()),
          );
          final logger = MockLogger();
          final vm = AdminAuthViewModel(
            authClient: client,
            admission: SupabaseAuthAdmission(),
            logger: logger,
          );
          addTearDown(vm.dispose);
          final authorized = Completer<void>();
          vm.addListener(() {
            if (vm.isAdmin && !authorized.isCompleted) authorized.complete();
          });
          expect(vm.requestVerification(), isTrue);
          // Flush the SDK's async Future and Auth-stream delivery.
          await Future<void>(() {});
          expect(vm.isVerifying, isFalse);
          expect(vm.verificationFailed, isTrue);
          expect(vm.authority, isNull);
          expect(
            logger.calls.any(
              (call) => switch (call.error) {
                TypeError() => errorType == TypeError,
                FormatException() => errorType == FormatException,
                NoSuchMethodError() => errorType == NoSuchMethodError,
                _ => false,
              },
            ),
            isTrue,
          );

          malformed = false;
          expect(vm.requestVerification(), isTrue);
          await authorized.future;
          expect(vm.authority, isNotNull);
        },
      );
    }

    test(
      'obsolete SDK refresh decoder error preserves its successor interval',
      () async {
        unverified();
        final oldRequest = Completer<http.Response>();
        final entered = Completer<void>();
        final user = admin();
        final client = GoTrueClient(
          autoRefreshToken: false,
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/token')) {
              entered.complete();
              return await oldRequest.future;
            }
            return http.Response(jsonEncode(user.toJson()), 200);
          }),
        );
        addTearDown(client.dispose);
        await client.setInitialSession(
          jsonEncode(expired(makeAuthSession(user)).toJson()),
        );
        final logger = MockLogger();
        final vm = AdminAuthViewModel(
          authClient: client,
          admission: SupabaseAuthAdmission(),
          logger: logger,
        );
        addTearDown(vm.dispose);
        expect(vm.requestVerification(), isTrue);
        await entered.future;

        await client.setInitialSession(
          jsonEncode(makeAuthSession(user).toJson()),
        );
        final authorized = Completer<AdminAuthority>();
        vm.addListener(() {
          final authority = vm.authority;
          if (authority != null && !authorized.isCompleted) {
            authorized.complete(authority);
          }
        });
        await Future<void>(() {});
        expect(vm.requestVerification(), isTrue);
        final successor = await authorized.future;

        oldRequest.complete(
          http.Response('{"access_token":"x","user":[]}', 200),
        );
        await Future<void>(() {});
        await Future<void>(() {});
        expect(vm.authority, same(successor));
        expect(vm.verificationFailed, isFalse);
        expect(
          logger.calls.where((call) => call.error is FormatException),
          hasLength(1),
        );
      },
    );

    for (final contradicts in [false, true]) {
      test(
        'real refresh error follows live evidence (contradiction=$contradicts)',
        () async {
          unverified();
          final pending = Completer<http.Response>();
          final entered = Completer<void>();
          final user = admin();
          final original = makeAuthSession(
            user,
          ).copyWith(refreshToken: 'test-refresh');
          final client = GoTrueClient(
            autoRefreshToken: false,
            httpClient: MockClient((request) async {
              if (request.url.path.endsWith('/token')) {
                entered.complete();
                return await pending.future;
              }
              return http.Response(jsonEncode(user.toJson()), 200);
            }),
          );
          addTearDown(client.dispose);
          await client.setInitialSession(jsonEncode(original.toJson()));
          final logger = MockLogger();
          final vm = AdminAuthViewModel(
            authClient: client,
            admission: SupabaseAuthAdmission(),
            logger: logger,
          );
          addTearDown(vm.dispose);
          expect(vm.requestVerification(), isTrue);
          await Future<void>(() {});
          final interval = vm.authority!;
          final refresh = client.refreshSession();
          final assertion = expectLater(refresh, throwsA(isA<TypeError>()));
          await entered.future;
          if (contradicts) {
            // Pinned recoverSession saves same-user evidence without an event.
            await client.recoverSession(
              jsonEncode(
                original.copyWith(user: admin(account, false)).toJson(),
              ),
            );
            expect(vm.authority, same(interval));
          }
          pending.complete(http.Response('[]', 200));
          await assertion;
          await Future<void>(() {});
          expect(vm.authority, contradicts ? isNull : same(interval));
          expect(
            logger.calls.where((call) => call.error is TypeError),
            hasLength(1),
          );
        },
      );
    }

    test(
      'real GoTrue delayed sign-out keeps the qualifying successor',
      () async {
        unverified();
        final storage = HeldAuthStorage();
        final user = admin();
        final client = GoTrueClient(
          autoRefreshToken: false,
          asyncStorage: storage,
          httpClient: MockClient(
            (request) async => http.Response(jsonEncode(user.toJson()), 200),
          ),
        );
        addTearDown(client.dispose);
        await client.setInitialSession(
          jsonEncode(makeAuthSession(user).toJson()),
        );
        final vm = AdminAuthViewModel(
          authClient: client,
          admission: SupabaseAuthAdmission(),
          logger: MockLogger(),
        );
        addTearDown(vm.dispose);
        expect(vm.requestVerification(), isTrue);
        await Future<void>(() {});
        final original = vm.authority!;
        final signingOut = client.signOut();
        await storage.entered.future;
        expect(client.currentSession, isNull);
        vm.admitDispatch(original);
        await client.setInitialSession(
          jsonEncode(makeAuthSession(user).toJson()),
        );
        expect(vm.requestVerification(), isTrue);
        await Future<void>(() {});
        final successor = vm.authority!;
        expect(successor, isNot(same(original)));
        storage.release.complete();
        await signingOut;
        await Future<void>(() {});
        expect(vm.authority, same(successor));
      },
    );

    test(
      'online promotion requires one correlated refresh and fresh lookup',
      () async {
        unverified();
        final user = admin();
        final stale = makeAuthSession(
          admin(account, false),
        ).copyWith(refreshToken: 'test-refresh');
        final fresh = makeAuthSession(
          user,
          sessionId: authSessionIdOf(stale.accessToken),
        );
        final tokens = <String?>[];
        final refresh = Completer<http.Response>();
        final entered = Completer<void>();
        final client = GoTrueClient(
          autoRefreshToken: false,
          httpClient: MockClient((request) async {
            if (request.url.path.endsWith('/token')) {
              entered.complete();
              return await refresh.future;
            }
            tokens.add(request.headers['authorization']);
            return http.Response(jsonEncode(user.toJson()), 200);
          }),
        );
        addTearDown(client.dispose);
        await client.setInitialSession(jsonEncode(stale.toJson()));
        final vm = AdminAuthViewModel(
          authClient: client,
          admission: SupabaseAuthAdmission(),
          logger: MockLogger(),
        );
        addTearDown(vm.dispose);
        expect(vm.requestVerification(), isTrue);
        await entered.future;
        expect(vm.authority, isNull);
        expect(vm.requestVerification(), isFalse);
        refresh.complete(http.Response(jsonEncode(fresh.toJson()), 200));
        await Future<void>(() {});
        expect(tokens, [
          'Bearer ${stale.accessToken}',
          'Bearer ${fresh.accessToken}',
        ]);
        expect(vm.authority, isNotNull);
      },
    );

    test('failed promotion stays unverified until an explicit retry', () async {
      unverified();
      final user = admin();
      final stale = makeAuthSession(
        admin(account, false),
      ).copyWith(refreshToken: 'test-refresh');
      final fresh = makeAuthSession(
        user,
        sessionId: authSessionIdOf(stale.accessToken),
      );
      var refreshes = 0;
      var lookups = 0;
      final client = GoTrueClient(
        autoRefreshToken: false,
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('/token')) {
            refreshes++;
            return http.Response(
              refreshes == 1 ? '[]' : jsonEncode(fresh.toJson()),
              200,
            );
          }
          lookups++;
          return http.Response(jsonEncode(user.toJson()), 200);
        }),
      );
      addTearDown(client.dispose);
      await client.setInitialSession(jsonEncode(stale.toJson()));
      final vm = AdminAuthViewModel(
        authClient: client,
        admission: SupabaseAuthAdmission(),
        logger: MockLogger(),
      );
      addTearDown(vm.dispose);
      expect(vm.requestVerification(), isTrue);
      await Future<void>(() {});
      expect(vm.verificationFailed, isTrue);
      expect(vm.isVerifying, isFalse);
      expect(vm.authority, isNull);
      expect(refreshes, 1);
      expect(lookups, 1);
      expect(vm.requestVerification(), isTrue);
      await Future<void>(() {});
      expect(vm.authority, isNotNull);
      expect(refreshes, 2);
      expect(lookups, 3);
    });

    test('obsolete malformed lookup leaves successor pending', () async {
      unverified();
      final old = Completer<UserResponse>();
      final successor = Completer<UserResponse>();
      auth.onGetUser = (_) => old.future;
      auth.viewModel.requestVerification();
      await auth.settle();
      auth
        ..setUser(admin())
        ..emit(AuthChangeEvent.signedIn);
      await auth.settle();
      auth.onGetUser = (_) => successor.future;
      expect(auth.viewModel.requestVerification(), isTrue);
      await auth.settle();
      old.complete(
        Future<UserResponse>.sync(() => UserResponse.fromJson({'id': 12})),
      );
      await auth.settle();
      expect(auth.viewModel.isVerifying, isTrue);
      expect(auth.viewModel.verificationFailed, isFalse);
      successor.complete(UserResponse.fromJson(admin().toJson()));
      await auth.settle();
      expect(auth.viewModel.authority, isNotNull);
    });

    test(
      'replacement of a failed session notifies with unchanged profile',
      () async {
        unverified();
        final user = auth.client.currentUser!;
        auth.emit(AuthChangeEvent.signedIn);
        await auth.settle();
        auth.onGetUser = (_) async =>
            throw AuthRetryableFetchException(message: 'offline');
        auth.viewModel.requestVerification();
        await auth.settle();
        expect(auth.viewModel.verificationFailed, isTrue);
        final failures = <bool>[];
        auth.viewModel.addListener(
          () => failures.add(auth.viewModel.verificationFailed),
        );
        auth
          ..refreshToken()
          ..emit(AuthChangeEvent.tokenRefreshed);
        await auth.settle();
        expect(auth.viewModel.verificationFailed, isTrue);
        expect(failures, isEmpty);
        auth
          ..setUser(user)
          ..emit(AuthChangeEvent.signedIn);
        await auth.settle();
        expect(failures, [false]);
        expect(auth.viewModel.hasUnverifiedSession, isTrue);
        expect(auth.getUserCalls, 1);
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
  });

  group('authentication-session continuity', () {
    for (final verifyBeforeFrame in [false, true]) {
      testWidgets('observed contradiction cannot revive an interval '
          '(fresh grant before frame: $verifyBeforeFrame)', (tester) async {
        auth = ControllableAdminAuth(initialUser: admin());
        await tester.pump();
        final owner = auth.viewModel;
        final old = owner.authority!;
        final qualifying = auth.client.currentSession!;
        var notifications = 0;
        owner.addListener(() => notifications++);
        auth.refreshToken(user: admin(account, false));

        expect(owner.ownsLiveAuthority(old, deferNotification: true), isFalse);
        expect(notifications, 0);
        auth.setSession(qualifying);
        expect(owner.authority, isNull);
        expect(owner.ownsLiveAuthority(old), isFalse);
        expect(owner.currentDispatchAuthority, isNull);
        expect(owner.admitDispatch(old), isNull);

        if (verifyBeforeFrame) {
          expect(owner.requestVerification(), isTrue);
          await tester.idle();
        }
        final beforeFrame = owner.authority;
        tester.binding.scheduleFrame();
        await tester.pump();
        expect(owner.ownsLiveAuthority(old), isFalse);
        expect(owner.admitDispatch(old), isNull);
        if (verifyBeforeFrame) {
          expect(beforeFrame, isNotNull);
          expect(owner.authority, same(beforeFrame));
        } else {
          expect(notifications, 1);
          expect(owner.requestVerification(), isTrue);
          await tester.idle();
        }
        expect(owner.authority, isNot(same(old)));
        expect(owner.admitDispatch(owner.authority!), qualifying.accessToken);
      });
    }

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

    test('stream error with contradictory live evidence revokes', () async {
      await established();
      auth.setUser(admin(account, false));
      auth.events.addError(const AuthException('broken'));
      await auth.settle();
      expect(auth.viewModel.authority, isNull);
    });

    test('decoder stream error retains a qualifying interval', () async {
      final interval = await established();
      final error =
          await Future<UserResponse>.sync(
            () => UserResponse.fromJson({'id': 12}),
          ).then<Object>(
            (_) => throw StateError('Malformed user unexpectedly decoded'),
            onError: (Object error, StackTrace _) => error,
          );
      auth.events.addError(error);
      await auth.settle();
      expect(auth.viewModel.authority, same(interval));
      expect(auth.logger.calls.last.error, same(error));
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

    test(
      'delayed signedOut with qualifying live evidence keeps the interval',
      () async {
        final interval = await established();
        auth.emit(AuthChangeEvent.signedOut);
        await auth.settle();
        expect(auth.viewModel.authority, same(interval));
      },
    );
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

    test(
      'obsolete same-session denial leaves the verified successor active',
      () async {
        final old = await established();
        final vm = auth.viewModel;
        final oldToken = vm.admitDispatch(old)!;
        auth
          ..refreshToken(user: admin(account, false))
          ..emit(AuthChangeEvent.tokenRefreshed);
        await auth.settle();
        expect(vm.authority, isNull);
        expect(vm.admitDispatch(old), isNull);

        auth
          ..refreshToken(user: admin())
          ..emit(AuthChangeEvent.tokenRefreshed);
        await auth.settle();
        expect(vm.authority, isNull);
        final lookups = auth.getUserCalls;
        expect(vm.requestVerification(), isTrue);
        await auth.settle();
        expect(auth.getUserCalls, lookups + 1);
        final successor = vm.authority!;
        expect(successor, isNot(same(old)));
        expect(successor.accountId, old.accountId);
        expect(successor.sessionId, old.sessionId);
        expect(authSessionIdOf(oldToken), successor.sessionId);
        final currentToken = auth.client.currentSession!.accessToken;
        expect(currentToken, isNot(oldToken));

        vm.reportAdminDenied(old, oldToken);
        expect(
          vm.authority,
          same(successor),
          reason: 'an obsolete ADMIN_REQUIRED must not retire the successor',
        );
        expect(vm.verificationFailed, isFalse);
        expect(vm.isAdmin, isTrue);
        expect(vm.admitDispatch(successor), currentToken);
      },
    );

    for (final replacement in [account, other]) {
      test(
        'denial does not mark an unannounced replacement failed ($replacement)',
        () async {
          final interval = await established();
          final token = auth.viewModel.admitDispatch(interval)!;
          auth.setUser(admin(replacement));
          auth.viewModel.reportAdminDenied(interval, token);
          expect(auth.viewModel.authority, isNull);
          expect(auth.viewModel.verificationFailed, isFalse);
          auth.emit(AuthChangeEvent.signedIn);
          expect(auth.viewModel.requestVerification(), isTrue);
          await auth.settle();
          expect(auth.viewModel.authority?.accountId, replacement);
        },
      );
    }

    test(
      'denial carrying a foreign account with the same session is ignored',
      () async {
        final interval = await established();
        final foreign = makeAccessToken(
          subject: other,
          sessionId: interval.sessionId,
        );
        auth.viewModel.reportAdminDenied(interval, foreign);
        expect(auth.viewModel.authority, same(interval));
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
