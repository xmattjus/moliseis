import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/data/dtos/city_dto.dart';
import 'package:moliseis/data/services/url_launch_service.dart';
import 'package:moliseis/domain/repositories/content_submission_repository.dart';
import 'package:moliseis/domain/repositories/guest_identity_repository.dart';
import 'package:moliseis/main.dart';
import 'package:moliseis/routing/public_submission_restoration.dart';
import 'package:moliseis/routing/public_submission_snapshot.dart';
import 'package:moliseis/routing/route_paths.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/ui/content_submission/widgets/checkbox_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_cta_button.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_screen.dart';
import 'package:moliseis/ui/explore/widgets/explore_screen.dart';
import 'package:moliseis/ui/sync/view_models/sync_view_model.dart';
import 'package:moliseis/ui/sync/widgets/sync_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../support/command_test_support.dart';
import '../support/fake_external_url_service.dart';
import '../support/fake_image_picker.dart';
import '../support/fake_repositories.dart';
import '../support/mock_gotrue_client.dart';
import '../support/mock_logger.dart';
import '../support/sync_harness.dart';
import '../support/test_image_files.dart';

final Finder _form = find.byType(ContentSubmissionScreen);
final Finder _cta = find.byType(ContentSubmissionCTAButton);
ContentSubmissionViewModel _owner(WidgetTester tester) =>
    tester.widget<ContentSubmissionScreen>(_form).viewModel;

RestorationBucket _bucket(WidgetTester tester) => RestorationScope.maybeOf(
  tester.element(find.byType(PublicSubmissionRestorationScope)),
)!;

Object? _snapshot(WidgetTester tester) =>
    _bucket(tester).read<Object>(PublicSubmissionSnapshot.bucketKey);

Future<void> _openForm(WidgetTester tester) async {
  final home = find
      .descendant(
        of: find.byType(ExploreScreen),
        matching: find.byType(CustomScrollView),
      )
      .first;
  final scroll = find
      .descendant(of: home, matching: find.byType(Scrollable))
      .first;
  await tester.scrollUntilVisible(_cta, 250, scrollable: scroll);
  await tester.ensureVisible(_cta);
  await tester.pumpAndSettle();
  await tester.tap(_cta.hitTestable());
  await tester.pumpAndSettle();
  expect(_form, findsOneWidget);
}

Finder _termsCheckbox() => find.descendant(
  of: find.byType(CheckboxFormField),
  matching: find.byType(Checkbox),
);

Finder _formScroll() => find
    .descendant(
      of: find.byKey(const ValueKey('content_submission_scroll')),
      matching: find.byType(Scrollable),
    )
    .first;

Future<void> _openLegal(
  WidgetTester tester,
  String label, {
  VoidCallback? beforeFrame,
}) async {
  final link = find.byWidgetPredicate(
    (widget) =>
        widget is InkWell &&
        widget.child is Text &&
        (widget.child! as Text).data == label,
  );
  await tester.scrollUntilVisible(link, 150, scrollable: _formScroll());
  await tester.ensureVisible(link);
  await tester.pumpAndSettle();
  await tester.tap(link.hitTestable());
  beforeFrame?.call();
  await tester.pumpAndSettle();
}

void main() {
  void androidTest(String name, WidgetTesterCallback test) =>
      testOwnerUI(name, (tester) async {
        await tester.binding.setSurfaceSize(const Size(850, 1050));
        try {
          await test(tester);
        } finally {
          await tester.binding.setSurfaceSize(null);
        }
      }, variant: const TargetPlatformVariant({TargetPlatform.android}));

  for (final (due, account, missing) in [
    (false, null, false),
    (true, 'account-a', true),
  ]) {
    androidTest('picker restores from Home (due=$due, missing=$missing)', (
      tester,
    ) async {
      final fixture = _Fixture(account: account);
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final first = files.createPng();
      final second = files.createPng();
      final late = files.createPng();

      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final before = _owner(tester)
        ..setName('Pietra di prova')
        ..setCity('Termoli')
        ..setAcceptedTerms(value: true);
      final id = before.state.clientSubmissionId;
      fixture.picker = () async => [first, second];
      expect(before.requestAddAsset(), isTrue);
      await tester.pumpAndSettle();
      expect(before.assets, hasLength(2));
      final native = Completer<List<XFile>>();
      var nativeCalls = 0;
      fixture.picker = () {
        nativeCalls++;
        return native.future;
      };
      expect(before.requestAddAsset(), isTrue);
      expect(nativeCalls, 0);
      for (var turn = 0; turn < 12 && nativeCalls == 0; turn++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(_snapshot(tester), isNotNull);
      expect(nativeCalls, 1);
      await tester.pump(const Duration(milliseconds: 16));
      if (missing) File(second.path).deleteSync();

      fixture.due = due;
      await tester.restartAndRestore();
      if (due) {
        await pumpSyncRedirects(tester);
        expect(find.byType(SyncScreen), findsOneWidget);
        fixture.firstSync.complete(Result.error(Exception('offline')));
        await tester.pumpAndSettle();
        expect(_form, findsNothing);
        expect(find.text('Riprova'), findsOneWidget);
        await tester.tap(find.text('Riprova'));
        await pumpSyncRedirects(tester);
        fixture.retrySync.complete(const Result.success([]));
      }
      await tester.pumpAndSettle();
      final after = _owner(tester);
      expect(after, isNot(same(before)));
      expect(after.state.clientSubmissionId, id);
      expect(after.state.name, 'Pietra di prova');
      expect(after.state.city, 'Termoli');
      expect(after.state.acceptedTerms, isTrue);
      expect(after.assets.map((item) => item.file.path), [
        first.path,
        if (!missing) second.path,
      ]);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Seleziona di nuovo'), findsOneWidget);
      expect(
        find.textContaining('foto precedenti'),
        missing ? findsOneWidget : findsNothing,
      );
      native.complete([late]);
      await tester.pumpAndSettle();
      expect(after.assets.any((item) => item.file.path == late.path), isFalse);
      GoRouter.of(tester.element(_form))
        ..refresh()
        ..refresh();
      await tester.pumpAndSettle();
      expect(_owner(tester), same(after));
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Esci senza salvare'));
      await tester.pumpAndSettle();
      expect(_form, findsNothing);
      await _openForm(tester);
      expect(_owner(tester).state.clientSubmissionId, isNot(id));
      expect(_owner(tester).assets, isEmpty);
      expect(fixture.lostDataCalls, 0);
      expect(fixture.content.submitCallCount, 0);
      expect(fixture.identity.signInCalls, 0);
    });
  }

  const terms = 'Termini e condizioni';
  const privacy = 'Informativa sulla privacy';

  for (final (label, due) in [(terms, false), (privacy, true)]) {
    androidTest('accepted $label restores without replay (Sync due=$due)', (
      tester,
    ) async {
      final fixture = _Fixture(account: 'account-a');
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final image = files.createPng();
      fixture.picker = () async => [image];
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final owner = _owner(tester)
        ..setName('Documento')
        ..setAcceptedTerms(value: true);
      expect(owner.requestAddAsset(), isTrue);
      await tester.pumpAndSettle();
      final id = owner.state.clientSubmissionId;
      await _openLegal(tester, label);
      expect(fixture.external.launchedUrls, hasLength(1));
      expect(_snapshot(tester), isNotNull);
      final url = fixture.external.launchedUrls.single;
      expect(url, contains(label == terms ? 'terms' : 'privacy'));

      fixture.due = due;
      await tester.restartAndRestore();
      if (due) {
        await pumpSyncRedirects(tester);
        expect(find.byType(SyncScreen), findsOneWidget);
        fixture.firstSync.complete(const Result.success([]));
      }
      await tester.pumpAndSettle();
      expect(_owner(tester).state.clientSubmissionId, id);
      expect(_owner(tester).state.name, 'Documento');
      expect(_owner(tester).state.acceptedTerms, isTrue);
      expect(_owner(tester).assets.single.file.path, image.path);
      expect(fixture.external.launchedUrls, [url]);
      expect(find.textContaining('Seleziona di nuovo'), findsNothing);
      final checkbox = _termsCheckbox();
      await tester.scrollUntilVisible(checkbox, 150, scrollable: _formScroll());
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
      expect(_snapshot(tester), isNull);
    });
  }

  for (final hasCache in [false, true]) {
    androidTest('legal restore after Sync already failed (cache=$hasCache)', (
      tester,
    ) async {
      final fixture = _Fixture(account: 'account-a');
      final files = TestImageFiles.create();
      addTearDown(files.dispose);
      final image = files.createPng();
      fixture.picker = () async => [image];
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final before = _owner(tester)
        ..setName('Documento')
        ..setCity('Termoli')
        ..setAcceptedTerms(value: true);
      expect(before.requestAddAsset(), isTrue);
      await tester.pumpAndSettle();
      final fields = before.state;
      await _openLegal(tester, terms);
      final snapshot = _snapshot(tester);
      expect(snapshot, isNotNull);
      final url = fixture.external.launchedUrls.single;
      expect(url, contains('terms'));

      final attempts = List.generate(
        3,
        (_) => Completer<Result<List<CityDto>>>(),
      );
      var nextAttempt = 0;
      final startup = SyncHarness(
        gated: false,
        settings: FakeSettingsRepository(
          lastSyncedAt: hasCache ? DateTime.utc(2020) : null,
        ),
        prepareCity: () => attempts[nextAttempt++].future,
      );
      // The new Sync owner settles before it enters the replacement app
      // and the real router receives the saved route information.
      attempts[0].complete(Result.error(Exception('offline at startup')));
      await tester.pumpAndSettle();
      final sync = startup.viewModel;
      expect(nextAttempt, 1);
      expect(sync.sync.isRunningSync.value, isFalse);
      expect(sync.sync.results.value.hasFailure, isTrue);
      expect(sync.fatalError, !hasCache);
      expect(startup.settings.lastSyncedAt != null, hasCache);
      fixture.syncAtRestart = startup;
      await tester.restartAndRestore();
      await tester.pumpAndSettle();

      final retry = find.text('Riprova');
      if (hasCache) {
        expect(find.byType(SyncScreen), findsNothing);
        expect(retry, findsNothing);
      } else {
        void expectBlocked() {
          final gate = find.byType(SyncScreen);
          expect(gate, findsOneWidget);
          expect(
            GoRouter.of(tester.element(gate)).state.uri.path,
            RoutePaths.sync,
          );
          expect(retry, findsOneWidget);
          expect(_form, findsNothing);
          expect(_snapshot(tester), snapshot);
          expect(fixture.external.launchedUrls, [url]);
        }

        expectBlocked();
        await tester.tap(retry);
        await pumpSyncRedirects(tester);
        attempts[1].complete(Result.error(Exception('still offline')));
        await tester.pumpAndSettle();
        expectBlocked();

        await tester.tap(retry);
        await pumpSyncRedirects(tester);
        attempts[2].complete(const Result.success([]));
        await tester.pumpAndSettle();
        expect(find.byType(SyncScreen), findsNothing);
        expect(nextAttempt, 3);
      }

      final after = _owner(tester);
      expect(after, isNot(same(before)));
      expect(after.state, fields);
      expect(after.assets.single.file.path, image.path);
      expect(fixture.external.launchedUrls, [url]);
      expect(find.textContaining('Seleziona di nuovo'), findsNothing);
      expect(_snapshot(tester), isNull);
      GoRouter.of(tester.element(_form))
        ..refresh()
        ..refresh();
      await tester.pumpAndSettle();
      expect(_form, findsOneWidget);
      expect(_owner(tester), same(after));
    });
  }

  for (final expiry in ['foreground', 'field', 'terms', 'account', 'exit']) {
    androidTest('legal snapshot expires on $expiry', (tester) async {
      final fixture = _Fixture();
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final owner = _owner(tester)..setName('Prima');
      final id = owner.state.clientSubmissionId;
      await _openLegal(tester, terms);
      final saved = _snapshot(tester);
      expect(saved, isNotNull);

      switch (expiry) {
        case 'foreground':
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          expect(_snapshot(tester), same(saved));
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          expect(_snapshot(tester), same(saved));
          tester.binding
            ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
            ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
            ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        case 'field':
          owner.setName('Dopo');
          expect(owner.state.name, 'Dopo');
          expect(_snapshot(tester), isNull);
        case 'terms':
          final checkbox = _termsCheckbox();
          await tester.ensureVisible(checkbox);
          await tester.pump();
          await tester.tap(checkbox);
          expect(owner.state.acceptedTerms, isTrue);
          expect(_snapshot(tester), isNull);
        case 'account':
          fixture.identity.currentIdentity = 'account-b';
        case 'exit':
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          await tester.tap(find.text('Esci senza salvare'));
      }
      await tester.pumpAndSettle();
      expect(_snapshot(tester), isNull);
      await tester.restartAndRestore();
      await tester.pumpAndSettle();
      if (expiry == 'exit') await _openForm(tester);
      expect(_owner(tester).state.clientSubmissionId, isNot(id));
      expect(_owner(tester).state.name, isNull);
      expect(_owner(tester).state.acceptedTerms, isNull);
      expect(fixture.external.launchedUrls, hasLength(1));
    });
  }

  for (final failed in [false, true]) {
    androidTest('legal handoff stops retaining state (throws=$failed)', (
      tester,
    ) async {
      final fixture = _Fixture();
      final response = Completer<Result<void>>();
      fixture.external.pendingLaunch = response;
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      _owner(tester).setName('Conservato in memoria');
      await _openLegal(tester, privacy);
      expect(_snapshot(tester), isNotNull);
      if (failed) {
        response.completeError(Exception('launcher failed'));
      } else {
        response.complete(Result.error(Exception('launcher refused')));
      }
      if (failed) {
        final previous = FlutterError.onError;
        FlutterErrorDetails? reported;
        FlutterError.onError = (details) => reported = details;
        try {
          await tester.pumpAndSettle();
          expect(reported?.exceptionAsString(), contains('launcher failed'));
        } finally {
          FlutterError.onError = previous;
        }
      } else {
        await tester.pumpAndSettle();
      }
      expect(_snapshot(tester), isNull);
      expect(_owner(tester).state.name, 'Conservato in memoria');
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );
    });
  }

  for (final legal in [false, true]) {
    androidTest('oversize warns before the external call (legal=$legal)', (
      tester,
    ) async {
      final fixture = _Fixture();
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      // Measure the encoded UTF-8 bytes rather than the string length.
      final owner = _owner(tester)..setName('è' * 34000);
      const warning = 'perderai tutte le modifiche';
      if (legal) {
        final response = Completer<Result<void>>();
        fixture.external.pendingLaunch = response;
        await _openLegal(
          tester,
          terms,
          beforeFrame: () {
            expect(_snapshot(tester), isNull);
            expect(fixture.external.launchedUrls, isEmpty);
          },
        );
        expect(fixture.external.launchedUrls, hasLength(1));
        expect(find.textContaining(warning), findsOneWidget);
        response.complete(const Result.success(null));
      } else {
        final response = Completer<List<XFile>>();
        final bucket = _bucket(tester);
        bool? hadSnapshotAtLaunch;
        fixture.picker = () {
          hadSnapshotAtLaunch = bucket.contains(
            PublicSubmissionSnapshot.bucketKey,
          );
          return response.future;
        };
        expect(owner.requestAddAsset(), isTrue);
        await pumpCommandTurns(tester);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.textContaining(warning), findsOneWidget);
        expect(hadSnapshotAtLaunch, isFalse);
        response.complete([]);
      }
      await tester.pumpAndSettle();
      expect(_snapshot(tester), isNull);
      expect(owner.state.name?.length, 34000);
    });
  }

  androidTest('a legal link in Settings does not create form state', (
    tester,
  ) async {
    final fixture = _Fixture();
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    GoRouter.of(
      tester.element(find.byType(ExploreScreen)),
    ).go(RoutePaths.settings);
    await tester.pumpAndSettle();
    final link = find.text(privacy);
    await tester.ensureVisible(link);
    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(fixture.external.launchedUrls, hasLength(1));
    expect(_snapshot(tester), isNull);
    expect(_form, findsNothing);
  });

  androidTest('a previous-version snapshot drops contacts when loaded', (
    tester,
  ) async {
    final fixture = _Fixture(account: 'account-a');
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    await _openForm(tester);
    final fields =
        (_owner(tester)
              ..setName('Documento')
              ..setCity('Termoli'))
            .state;
    await _openLegal(tester, terms);
    final record = _snapshot(tester)! as Map<Object?, Object?>;
    final payload =
        jsonDecode(record['payload']! as String) as Map<String, dynamic>;
    _bucket(tester).write(PublicSubmissionSnapshot.bucketKey, {
      ...record,
      'payload': jsonEncode({
        ...payload,
        'author': 'Anna',
        'email': 'anna@example.test',
      }),
    });
    tester.binding.restorationManager.flushData();
    await tester.pump();

    // A failed Sync without cache holds the restore, so the loaded entry stays
    // observable before the form takes it.
    final attempts = List.generate(
      2,
      (_) => Completer<Result<List<CityDto>>>(),
    );
    var nextAttempt = 0;
    final startup = SyncHarness(
      gated: false,
      settings: FakeSettingsRepository(),
      prepareCity: () => attempts[nextAttempt++].future,
    );
    attempts[0].complete(Result.error(Exception('offline at startup')));
    await tester.pumpAndSettle();
    fixture.syncAtRestart = startup;
    await tester.restartAndRestore();
    await tester.pumpAndSettle();

    final stored = _snapshot(tester)! as Map<Object?, Object?>;
    final storedPayload = jsonDecode(stored['payload']! as String) as Map;
    expect(storedPayload, isNot(contains('author')));
    expect(storedPayload, isNot(contains('email')));
    expect(storedPayload['name'], 'Documento');

    await tester.tap(find.text('Riprova'));
    await pumpSyncRedirects(tester);
    attempts[1].complete(const Result.success([]));
    await tester.pumpAndSettle();
    expect(_owner(tester).state, fields);
    expect(_snapshot(tester), isNull);
  });

  for (final outcome in ['unreadable', 'account']) {
    androidTest('startup only adopts a qualified snapshot ($outcome)', (
      tester,
    ) async {
      final fixture = _Fixture(account: 'account-a');
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final owner = _owner(tester)..setName('Privato');
      final id = owner.state.clientSubmissionId;
      await _openLegal(tester, terms);
      if (outcome == 'unreadable') {
        final record = _snapshot(tester)! as Map<Object?, Object?>;
        _bucket(tester).write(PublicSubmissionSnapshot.bucketKey, {
          ...record,
          'payload': '<invalid>',
        });
        tester.binding.restorationManager.flushData();
        await tester.pump();
      } else {
        // Change the identity at replacement, after capturing the old bucket.
        fixture.accountAtRestart = 'account-b';
      }
      await tester.restartAndRestore();
      await tester.pumpAndSettle();
      expect(_owner(tester).state.clientSubmissionId, isNot(id));
      expect(_owner(tester).state.name, isNull);
      expect(_snapshot(tester), isNull);
      expect(
        find.textContaining('ripristinare le modifiche precedenti'),
        outcome == 'unreadable' ? findsOneWidget : findsNothing,
      );
    });
  }

  for (final destination in [
    RoutePaths.home,
    RoutePaths.settings,
    '/sync',
    '/sync?from=https%3A%2F%2Fexample.test',
    '/sync?from=%2Fhome',
  ]) {
    androidTest('stale slot gives no return authority at $destination', (
      tester,
    ) async {
      final fixture = _Fixture();
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final id = _owner(tester).state.clientSubmissionId;
      await _openLegal(tester, terms);
      final saved = _snapshot(tester)!;
      final router = GoRouter.of(tester.element(_form));
      if (destination.startsWith('/sync')) {
        tester.element(_form).read<SyncViewModel>().sync.run(true);
        await pumpSyncRedirects(tester);
      }
      router.go(destination);
      await pumpSyncRedirects(tester);
      _bucket(tester).write(PublicSubmissionSnapshot.bucketKey, saved);
      tester.binding.scheduleFrame();
      await tester.pump(const Duration(milliseconds: 100));
      fixture.due = destination.startsWith('/sync');
      await tester.restartAndRestore();
      if (fixture.due) {
        await pumpSyncRedirects(tester);
        fixture.firstSync.complete(const Result.success([]));
      }
      await tester.pumpAndSettle();
      expect(_form, findsNothing);
      expect(_snapshot(tester), isNull);
      if (destination == RoutePaths.settings) {
        GoRouter.of(tester.element(find.text(terms))).go(RoutePaths.home);
        await tester.pumpAndSettle();
      }
      await _openForm(tester);
      expect(_owner(tester).state.clientSubmissionId, isNot(id));
    });
  }

  for (final change in ['navigation', 'account']) {
    androidTest('a qualified startup gate expires on $change', (tester) async {
      final fixture = _Fixture(account: 'account-a');
      await tester.pumpWidget(fixture.app);
      await tester.pumpAndSettle();
      await _openForm(tester);
      final owner = _owner(tester)..setName('Prima di Sync');
      final id = owner.state.clientSubmissionId;
      await _openLegal(tester, terms);
      fixture.due = true;
      await tester.restartAndRestore();
      await pumpSyncRedirects(tester);
      expect(find.byType(SyncScreen), findsOneWidget);
      expect(_snapshot(tester), isNotNull);
      if (change == 'account') {
        fixture.identity.currentIdentity = 'account-b';
      } else {
        GoRouter.of(
          tester.element(find.byType(SyncScreen)),
        ).go(RoutePaths.settings);
      }
      await pumpSyncRedirects(tester);
      fixture.firstSync.complete(const Result.success([]));
      await tester.pumpAndSettle();
      expect(_form, findsNothing);
      expect(_snapshot(tester), isNull);
      if (change == 'navigation') {
        GoRouter.of(tester.element(find.text(terms))).go(RoutePaths.home);
        await tester.pumpAndSettle();
      }
      await _openForm(tester);
      expect(_owner(tester).state.clientSubmissionId, isNot(id));
      expect(_owner(tester).state.name, isNull);
    });
  }
  androidTest('navigation supersedes the reserved Home return', (tester) async {
    final fixture = _Fixture();
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    await _openForm(tester);
    final first = _owner(tester)..setName('Prima di Sync');
    await _openLegal(tester, terms);
    fixture.due = true;
    await tester.restartAndRestore();
    await pumpSyncRedirects(tester);
    final router = GoRouter.of(tester.element(find.byType(SyncScreen)));
    var superseded = false;
    void leaveHome() {
      if (router.routerDelegate.currentConfiguration.uri.path ==
          RoutePaths.home) {
        superseded = true;
        router.routerDelegate.removeListener(leaveHome);
        router.go(RoutePaths.settings);
      }
    }

    router.routerDelegate.addListener(leaveHome);
    fixture.firstSync.complete(const Result.success([]));
    await tester.pumpAndSettle();
    expect(superseded, isTrue);
    expect(find.text(terms), findsOneWidget);
    expect(_form, findsNothing);
    expect(_snapshot(tester), isNull);
    router.go(RoutePaths.home);
    await tester.pumpAndSettle();
    await _openForm(tester);
    expect(
      _owner(tester).state.clientSubmissionId,
      isNot(first.state.clientSubmissionId),
    );
  });

  androidTest('early foreground return retires a pending legal handoff', (
    tester,
  ) async {
    final fixture = _Fixture();
    final pending = Completer<Result<void>>();
    fixture.external.pendingLaunch = pending;
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    await _openForm(tester);
    final owner = _owner(tester)..setName('Rientro anticipato');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _openLegal(tester, terms);
    expect(_snapshot(tester), isNotNull);
    tester.binding
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.hidden)
      ..handleAppLifecycleStateChanged(AppLifecycleState.inactive)
      ..handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(_snapshot(tester), isNull);
    pending.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(_snapshot(tester), isNull);
    expect(_owner(tester), same(owner));
  });

  androidTest('a late legal result leaves the newer snapshot intact', (
    tester,
  ) async {
    final fixture = _Fixture();
    final first = Completer<Result<void>>();
    fixture.external.pendingLaunch = first;
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    await _openForm(tester);
    final old = _owner(tester)..setName('A');
    await _openLegal(tester, terms);
    expect(_snapshot(tester), isNotNull);
    await tester.restartAndRestore();
    await tester.pumpAndSettle();
    expect(_owner(tester), isNot(same(old)));

    final second = Completer<Result<void>>();
    fixture.external.pendingLaunch = second;
    _owner(tester).setName('B');
    await _openLegal(tester, privacy);
    final snapshot = _snapshot(tester);
    expect(snapshot, isNotNull);
    first.complete(Result.error(Exception('late refusal')));
    await tester.pumpAndSettle();
    expect(_snapshot(tester), same(snapshot));
    expect(
      find.text('Si è verificato un errore, riprova più tardi'),
      findsNothing,
    );
    second.complete(const Result.success(null));
    await tester.pumpAndSettle();
    expect(_snapshot(tester), same(snapshot));
  });

  androidTest('an interrupted Admin picker cannot populate ordinary Public', (
    tester,
  ) async {
    final fixture = _Fixture(admin: true, account: 'account-a');
    final response = Completer<List<XFile>>();
    fixture.adminPicker = () => response.future;
    final files = TestImageFiles.create();
    addTearDown(files.dispose);
    final late = files.createPng();
    await tester.pumpWidget(fixture.app);
    await tester.pumpAndSettle();
    final router = GoRouter.of(tester.element(find.byType(ExploreScreen)))
      ..go(RoutePaths.admin);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nuovo contributo'));
    await tester.pumpAndSettle();
    final finder = find.byType(AdminSubmissionEditorScreen);
    final admin = tester.widget<AdminSubmissionEditorScreen>(finder).viewModel;
    expect(admin.photos.requestAdd(activation: admin.activation), isTrue);
    await pumpCommandTurns(tester);
    expect(admin.photos.pickerWaiting, isTrue);
    expect(_snapshot(tester), isNull);

    router.go(RoutePaths.home);
    await tester.pumpAndSettle();
    await _openForm(tester);
    response.complete([late]);
    await tester.pumpAndSettle();
    expect(_owner(tester).assets, isEmpty);
    expect(_snapshot(tester), isNull);
    expect(fixture.lostDataCalls, 0);
    expect(tester.takeException(), isNull);
  });
}

class _Fixture {
  _Fixture({String? account, this.admin = false})
    : identity = FakeGuestIdentityRepository(currentIdentity: account);

  final FakeGuestIdentityRepository identity;
  final bool admin;
  final content = ControllableSubmissionRepository();
  final external = FakeExternalUrlService(logger: MockLogger());
  final firstSync = Completer<Result<List<CityDto>>>();
  final retrySync = Completer<Result<List<CityDto>>>();
  Future<List<XFile>> Function()? picker;
  Future<List<XFile>> Function()? adminPicker;
  bool due = false;
  SyncHarness? syncAtRestart;
  String? accountAtRestart;
  int lostDataCalls = 0;
  Widget get app => _RestorableApp(fixture: this);
}

class _RestorableApp extends StatefulWidget {
  const _RestorableApp({required this.fixture});

  final _Fixture fixture;

  @override
  State<_RestorableApp> createState() => _RestorableAppState();
}

class _RestorableAppState extends State<_RestorableApp> {
  late final ControllableAdminAuth auth;
  late final SyncHarness sync;

  @override
  void initState() {
    super.initState();
    final fixture = widget.fixture;
    if (fixture.accountAtRestart case final account?) {
      fixture.identity.currentIdentity = account;
    }
    var attempts = 0;
    auth = ControllableAdminAuth(
      initialUser: fixture.admin
          ? makeAuthUser(
              id: '11111111-1111-4111-8111-111111111111',
              isAdmin: true,
            )
          : null,
    );
    sync =
        fixture.syncAtRestart ??
        SyncHarness(
          autoSync: fixture.due,
          gated: false,
          prepareCity: () =>
              (attempts++ == 0 ? fixture.firstSync : fixture.retrySync).future,
        );
  }

  @override
  void dispose() {
    auth.dispose();
    sync.viewModel.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fixture = widget.fixture;
    return MultiProvider(
      providers: [
        ...buildSyncProviders(sync, auth: auth),
        Provider<GuestIdentityRepository>.value(value: fixture.identity),
        Provider<ContentSubmissionRepository>.value(value: fixture.content),
        Provider<ImagePicker>.value(
          value: FakeImagePicker(
            onPickMultipleMedia: () async => await fixture.picker?.call() ?? [],
            onPickMultiImage: () async =>
                await fixture.adminPicker?.call() ?? [],
            onRetrieveLostData: () async {
              fixture.lostDataCalls++;
              return LostDataResponse.empty();
            },
          ),
        ),
        Provider<UrlLaunchService>.value(
          value: UrlLaunchService(
            logger: MockLogger(),
            externalUrlService: fixture.external,
          ),
        ),
      ],
      child: const MoliseIsApp(),
    );
  }
}
