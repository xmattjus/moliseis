import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:moliseis/data/repositories/admin_content_submission_repository_impl.dart';
import 'package:moliseis/data/services/supabase_auth_admission.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_input.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/ui/admin/auth/view_models/admin_auth_view_model.dart';
import 'package:moliseis/utils/result.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../support/admin_backend_acceptance.dart';
import '../support/mock_logger.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final environment = Platform.environment;
  test('Real credential refresh refuses obsolete Update '
      'across session replacement', () async {
    final url = environment['SUPABASE_URL']!;
    final backend = Uri.parse(url);
    expect(backend.scheme, 'http');
    expect(backend.host, anyOf('127.0.0.1', 'localhost'));
    expect(backend.port, 55421);
    final previousHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousHttpOverrides);
    final transport = AdminBackendTransport(http.Client());
    final fixture = AdminBackendFixture(
      url: url,
      publishableKey: environment['SUPABASE_PUBLISHABLE_KEY']!,
      serviceRoleKey: environment['SUPABASE_SERVICE_ROLE_KEY']!,
    );
    final client = SupabaseClient(
      url,
      fixture.publishableKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: transport,
    );
    final logger = MockLogger();
    final auth = AdminAuthViewModel(
      authClient: client.auth,
      admission: SupabaseAuthAdmission(),
      logger: logger,
    );
    addTearDown(() async {
      final held = transport.releaseRefreshResponse;
      if (held != null && !held.isCompleted) held.complete();
      auth.dispose();
      await client.dispose();
      transport.close();
      await fixture.close();
    });

    final original = await fixture.createAdmin('preparing');
    final successor = await fixture.createAdmin('successor');
    final successorSession = (await client.auth.signInWithPassword(
      email: successor.email,
      password: successor.password,
    )).session!;
    await client.auth.signInWithPassword(
      email: original.email,
      password: original.password,
    );
    expect(auth.requestVerification(), isTrue);
    await waitForAdminAuthority(auth);
    final originalInterval = auth.authority!;
    expect(originalInterval.accountId, original.id);
    final repository = AdminContentSubmissionRepositoryImpl(
      logger: logger,
      supabaseClient: client,
      dispatchAuthority: auth,
    );
    final seed = await repository.create(
      AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Campobasso',
        name: 'Disposable credential preparation control',
      ),
      clientSubmissionId: original.id,
    );
    final row = (seed as Success<AdminSubmissionCreateResult>).value.submission;

    final priorCredential = client.auth.currentSession!.accessToken;
    // Force real GoTrue refresh preparation while retaining the genuine JWT.
    client.auth.currentSession!.expiresAt =
        DateTime.now()
            .subtract(const Duration(minutes: 2))
            .millisecondsSinceEpoch ~/
        1000;
    transport.holdNextRefreshResponse();
    final beforePreparation = transport.privilegedInvocations;
    final preparation = repository.update(
      row.id,
      AdminSubmissionInput(
        category: ContentCategory.history,
        city: 'Campobasso',
        name: 'Obsolete credential must not mutate this row',
      ),
      expectedModifiedAt: row.modifiedAtToken,
    );
    await transport.refreshResponseEntered!.future.timeout(
      const Duration(seconds: 15),
    );
    expect(transport.responses.last.path, '/auth/v1/token');
    expect(transport.responses.last.statusCode, 200);
    final replacement = await client.auth.recoverSession(
      jsonEncode(successorSession.toJson()),
    );
    expect(replacement.session?.user.id, successor.id);
    expect(auth.ownsLiveAuthority(originalInterval), isFalse);
    transport.releaseRefreshResponse!.complete();
    final refused = await preparation;
    expect(
      (refused as Error<AdminSubmission>).error,
      isA<AdminUpdateNotDispatched>(),
    );
    expect(transport.privilegedInvocations, beforePreparation);

    // Deliberate direct probes below are separate from the refused app call.
    await client.auth.recoverSession(jsonEncode(successorSession.toJson()));
    expect(client.auth.currentUser?.id, successor.id);
    final probe = http.Client();
    addTearDown(probe.close);
    final priorHeaders = {
      'apikey': fixture.publishableKey,
      HttpHeaders.authorizationHeader: 'Bearer $priorCredential',
      HttpHeaders.contentTypeHeader: 'application/json',
    };
    Future<int> priorList() async => (await probe.post(
      backend.resolve('/functions/v1/admin-content-submissions'),
      headers: priorHeaders,
      body: jsonEncode({'operation': 'list'}),
    )).statusCode;
    expect(await priorList(), 200);
    final logout = await probe.post(
      backend.resolve('/auth/v1/logout?scope=local'),
      headers: priorHeaders,
      body: '{}',
    );
    expect(logout.statusCode, 204);
    expect(await priorList(), 401);
    expect(client.auth.currentUser?.id, successor.id);
  }, skip: environment['ADMIN_BACKEND_ACCEPTANCE'] != '1');
}
