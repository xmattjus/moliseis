import 'dart:async' show Completer, unawaited;
import 'dart:typed_data';

import 'package:cached_network_image_ce/cached_network_image.dart'
    show CacheManager;
import 'package:command_it/command_it.dart' as commands;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/core/event_time.dart';
import 'package:moliseis/domain/models/admin_editor_snapshot.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/models/content_category.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submission_editor_view_model.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_recovery_panel.dart';
import 'package:moliseis/ui/content_submission/widgets/checkbox_form_field.dart';
import 'package:moliseis/ui/content_submission/widgets/content_submission_asset_list_item.dart';
import 'package:moliseis/ui/core/ui/custom_circular_progress_indicator.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/ui/geo_map/widgets/geo_map.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import '../../../../support/admin_editor_interactions.dart';
import '../../../../support/admin_editor_opener.dart';
import '../../../../support/admin_moderation_error_cases.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/fake_cache_manager.dart';
import '../../../../support/fake_image_picker.dart';
import '../../../../support/fake_repositories.dart';
import '../../../../support/mock_logger.dart';
import '../../../../support/recording_tile_http_client.dart';
import '../../../../support/submission_image_fixtures.dart';

void main() {
  for (final width in [320.0, 800.0]) {
    testWidgets(
      'recovery comparison wraps complete field groups at width $width',
      (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 1500));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AdminSubmissionRecoveryPanel(
                  local: AdminEditorSnapshot(
                    name: 'Local name',
                    description: 'Full local description',
                    descriptionDelta: const [
                      {'insert': 'Full local description\n'},
                    ],
                    eventDates: EventDateDraft.unresolvedStart(
                      EventCalendarDate(2026, 10, 29),
                      endCalendarDate: EventCalendarDate(2026, 10, 30),
                    ),
                    city: 'Campobasso',
                    latitudeText: '-',
                    longitudeText: '14,5',
                  ),
                  remote: AdminEditorSnapshot(
                    name: 'Remote name',
                    description: 'Full remote description',
                    descriptionDelta: const [
                      {
                        'insert': 'Full remote description\n',
                        'attributes': {'bold': true},
                      },
                    ],
                    eventDates: EventDateDraft.exact(
                      startCalendarDate: EventCalendarDate(2026, 10, 31),
                      startInstantUtc: DateTime.utc(
                        2026,
                        10,
                        31,
                        12,
                        15,
                        20,
                        123,
                        456,
                      ),
                    ),
                    city: 'Isernia',
                    latitudeText: '41.0',
                    longitudeText: '14.0',
                  ),
                  status: AdminSubmissionStatus.pending,
                  onAccept: () {},
                  onKeep: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Full local description'), findsOneWidget);
        expect(find.text('Full remote description'), findsOneWidget);
        for (final privateValue in [
          'Full local description',
          'Full remote description',
        ]) {
          expect(find.text(privateValue), findsOneWidget);
        }
        expect(
          find.text('Descrizione · formattazione differente'),
          findsOneWidget,
        );
        expect(find.textContaining('ora da definire'), findsOneWidget);
        expect(find.textContaining('13:15:20.123456'), findsOneWidget);
        expect(find.textContaining('Latitudine: -'), findsOneWidget);
        expect(find.textContaining('Longitudine: 14,5'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  group('AdminSubmissionEditorScreen', () {
    late FakeAdminContentSubmissionRepository repository;
    late FakeContentSubmissionRepository contentSubmissionRepository;
    late AdminSubmissionEditorViewModel viewModel;
    late GoRouter router;
    late Widget app;
    late StateSetter rebuildEditor;

    // The callbacks follow the route's contract and record what it receives.
    late List<int> saveAdmissions;
    late List<AdminSubmissionStatus?> moderationCloses;
    late bool closesAfterModeration;

    setUp(() {
      saveAdmissions = [];
      moderationCloses = [];
      closesAfterModeration = true;
      repository = FakeAdminContentSubmissionRepository();
      contentSubmissionRepository = FakeContentSubmissionRepository();
      router = GoRouter(
        initialLocation: '/shell',
        routes: <RouteBase>[
          GoRoute(
            path: '/shell',
            builder: (_, _) => const Scaffold(body: Text('SHELL_MARKER')),
          ),
          GoRoute(
            path: '/editor',
            builder: (_, _) => StatefulBuilder(
              builder: (context, setState) {
                rebuildEditor = setState;
                final owner = viewModel;
                return AdminSubmissionEditorScreen(
                  viewModel: owner,
                  onBack: () => Navigator.maybePop(context),
                  onSaveAdmitted: (_, execution) =>
                      saveAdmissions.add(execution),
                  onModerationClose: (activation) {
                    moderationCloses.add(owner.status);
                    if (!closesAfterModeration ||
                        !owner.isActivationCurrent(activation)) {
                      return false;
                    }
                    Navigator.of(context).pop(true);
                    return true;
                  },
                  sourceActive: () => owner.activation != null,
                );
              },
            ),
          ),
        ],
      );
      app = MultiProvider(
        providers: <SingleChildWidget>[
          Provider<CacheManager>.value(value: FakeCacheManager()),
          Provider<http.Client>.value(value: RecordingTileHttpClient()),
        ],
        child: MaterialApp.router(
          routerConfig: router,
          scaffoldMessengerKey: $scaffoldMessengerKey,
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: const <Locale>[Locale('en'), Locale('it')],
        ),
      );
    });

    tearDown(() {
      router.dispose();
    });

    /// Holds the next detail read, where a Save without changes enters.
    Completer<Result<AdminSubmission>> holdRefresh() {
      final refresh = Completer<Result<AdminSubmission>>();
      repository.onGetById = (_) => refresh.future;
      return refresh;
    }

    for (final (code, status, text) in adminModerationErrorCases) {
      testOwnerUI('Publish $code displays actionable feedback', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 2600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(startDate: DateTime.utc(2026, 10, 2)),
        );
        repository.promoteResults
          ..clear()
          ..add(
            Result.error(
              AdminContentSubmissionApiException(
                statusCode: status,
                code: code,
                message: 'Backend',
              ),
            ),
          );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        await revealAdminEditorWidget(
          tester,
          find.text('Pubblica come evento'),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Pubblica come evento'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
        await tester.pumpAndSettle();
        expect(find.textContaining(text), findsOneWidget);
        expect(find.text('SHELL_MARKER'), findsNothing);
      }, disposeOwners: () => viewModel.dispose());
    }

    testOwnerUI('a failed Reject cannot mask the current Publish failure '
        'or its start', (tester) async {
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(startDate: DateTime.utc(2026, 10, 2)),
      );
      repository.rejectResult = const Result.error(
        AdminContentSubmissionApiException(
          statusCode: 409,
          code: 'INVALID_STATUS_TRANSITION',
          message: 'Not pending',
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
        load: true,
      );
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      expect(
        viewModel.moderation.requestReject(activation: viewModel.activation),
        isTrue,
      );
      await tester.pumpAndSettle();
      final rejected = find.textContaining('non è più in attesa');
      expect(rejected, findsOneWidget);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      final pending = Completer<Result<AdminSubmissionPromotion>>();
      repository.pendingPromote = pending;
      expect(
        viewModel.moderation.requestPromote(
          AdminPromotionTarget.event,
          activation: viewModel.activation,
        ),
        isTrue,
      );
      await tester.pump();
      expect(rejected, findsNothing);
      pending.complete(
        const Result.error(
          AdminContentSubmissionApiException(
            statusCode: 409,
            code: 'SUBMISSION_CHANGED',
            message: 'Changed submission',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('I dati sono cambiati'), findsOneWidget);
      expect(rejected, findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    for (final imported in [false, true]) {
      for (final status in AdminSubmissionStatus.values) {
        testOwnerUI('$status submission shows its origin and the decisions of '
            'its status (imported: $imported)', (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 2200));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          repository.getByIdResults[1] = Result.success(
            sampleAdminSubmission(
              startDate: DateTime.utc(2026, 10, 2),
              status: status,
              imported: imported,
            ),
          );
          viewModel = await openAdminEditor(
            tester: tester,
            repository: repository,
            contentSubmissionRepository: contentSubmissionRepository,
            submissionId: 1,
            load: true,
          );
          await tester.pumpWidget(app);
          unawaited(router.push('/editor'));
          await tester.pumpAndSettle();
          await showAdminEditorActions(tester);
          expect(
            find.text('Proposta da fonte esterna'),
            imported ? findsOneWidget : findsNothing,
          );
          final pending = status == AdminSubmissionStatus.pending;
          for (final action in [
            'Pubblica come evento',
            'Rifiuta',
            'Salva modifiche',
          ]) {
            final button = find.widgetWithText(FilledButton, action);
            expect(button, pending ? findsOneWidget : findsNothing);
            if (!pending) continue;
            expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
          }
          await revealAdminEditorWidget(tester, find.text('Contributo #1'));
          expect(find.textContaining('Creato il '), findsOneWidget);
          expect(find.textContaining('Modificato il '), findsOneWidget);
          expect(find.textContaining('@'), findsNothing);
          expect(find.textContaining('Mario Rossi'), findsNothing);
          expect(tester.takeException(), isNull);
        }, disposeOwners: () => viewModel.dispose());
      }
    }

    testOwnerUI('imported Event cannot remove Event mode', (tester) async {
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          startDate: DateTime.utc(2026, 10, 2),
          imported: true,
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      final row = find
          .ancestor(of: find.text('È un evento?'), matching: find.byType(Row))
          .first;
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(of: row, matching: find.byType(Checkbox)),
            )
            .onChanged,
        isNull,
      );
      viewModel.fields.setEventEnabled(
        enabled: false,
        activation: viewModel.activation,
      );
      expect(viewModel.fields.startDate, isNotNull);
      expect(viewModel.isDirty, isFalse);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI(
      'imported Save backend Event-readiness rejection preserves editor and '
      'shows action',
      (tester) async {
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            startDate: DateTime.utc(2026, 10, 2),
            imported: true,
          ),
        );
        repository.updateResult = const Result.error(
          AdminContentSubmissionApiException(
            statusCode: 422,
            code: 'START_DATE_REQUIRED',
            message: 'Start required',
          ),
        );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        viewModel.fields.setName('Edited', activation: viewModel.activation);
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Imposta una data di inizio'),
          findsOneWidget,
        );
        expect(find.text('SHELL_MARKER'), findsNothing);
        expect(viewModel.isDirty, isTrue);
      },
      disposeOwners: () => viewModel.dispose(),
    );

    testOwnerUI('rehydrates date-only and toggle off requests a new clock', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          allDay: true,
          startDate: DateTime.utc(2026, 3, 28, 23),
          endDate: DateTime.utc(2026, 3, 30, 21, 59, 59, 999, 999),
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      expect(viewModel.fields.allDay, isTrue);
      expect(viewModel.isDirty, isFalse);
      expect(find.text('Senza orario'), findsOneWidget);
      expect(find.textContaining('Inizia alle'), findsNothing);
      final toggle = find.descendant(
        of: find.widgetWithText(Row, 'Senza orario'),
        matching: find.byType(Checkbox),
      );
      await revealAdminEditorWidget(tester, toggle);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(viewModel.fields.allDay, isFalse);
      expect(viewModel.fields.startClockTime, isNull);
      expect(viewModel.fields.endCalendarDate, EventCalendarDate(2026, 3, 30));
      expect(find.text('Seleziona ora di inizio'), findsOneWidget);
      expect(find.textContaining('00:00'), findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI(
      'renders the shared create fields with the local asset section',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
        );
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);

        expect(find.text('Nuovo contributo'), findsOneWidget);
        expect(find.text('Categoria'), findsOneWidget);
        expect(find.text('Dettagli'), findsOneWidget);
        expect(find.widgetWithText(TextFormField, 'Città'), findsOneWidget);
        expect(
          find.widgetWithText(TextFormField, 'Luogo o evento'),
          findsOneWidget,
        );
        expect(find.text('È un evento?'), findsOneWidget);
        await revealAdminEditorWidget(
          tester,
          find.widgetWithText(FilledButton, 'Crea contributo'),
        );
        expect(
          find.widgetWithText(FilledButton, 'Crea contributo'),
          findsOneWidget,
        );
        await revealAdminEditorWidget(tester, find.text('Foto'));
        expect(find.text('Foto'), findsOneWidget);
      },
      disposeOwners: () => viewModel.dispose(),
    );

    testOwnerUI('create mode shows no contact or public-only fields', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      expect(find.textContaining('Creato come'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'E-mail'), findsNothing);
      expect(find.widgetWithText(TextFormField, 'Autore'), findsNothing);
      expect(find.byType(CheckboxFormField), findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('shows loaded edit details, assets, count, and add control', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const asset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/photo.jpg',
        width: 640,
        height: 480,
      );
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(assets: <AdminSubmissionAsset>[asset]),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      expect(find.text('Revisiona contributo'), findsOneWidget);
      await revealAdminEditorWidget(tester, find.text('Foto'));
      expect(find.byType(AppNetworkImage), findsOneWidget);
      final renderedAsset = tester.widget<AppNetworkImage>(
        find.byType(AppNetworkImage),
      );
      expect(renderedAsset.url, asset.url);
      expect(renderedAsset.fit, BoxFit.cover);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_asset_2')),
        findsOneWidget,
      );
      expect(find.text('1 / 5'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsOneWidget,
      );
      await revealAdminEditorWidget(
        tester,
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
        findsOneWidget,
      );
      await revealAdminEditorWidget(tester, find.text('Contributo #1'));
      expect(find.text('Dettagli tecnici'), findsOneWidget);
      expect(find.textContaining('@'), findsNothing);
      expect(find.byType(AppNetworkImage), findsOneWidget);
    }, disposeOwners: () => viewModel.dispose());

    for (final status in [
      AdminSubmissionStatus.accepted,
      AdminSubmissionStatus.rejected,
    ]) {
      testOwnerUI(
        'finalized $status shows technical details without contacts',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(800, 1600));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          repository.getByIdResults[1] = Result.success(
            sampleAdminSubmission(status: status),
          );
          viewModel = await openAdminEditor(
            tester: tester,
            repository: repository,
            contentSubmissionRepository: contentSubmissionRepository,
            submissionId: 1,
          );
          expect(
            viewModel.requestLoad(activation: viewModel.activation),
            isTrue,
          );
          await pumpCommandTurns(tester);
          await tester.pumpWidget(app);
          unawaited(router.push('/editor'));
          await tester.pumpAndSettle();
          await showAdminEditorActions(tester);
          await revealAdminEditorWidget(tester, find.text('Contributo #1'));
          expect(find.textContaining('@'), findsNothing);
          expect(find.text('Dettagli tecnici'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
        disposeOwners: () => viewModel.dispose(),
      );
    }

    testOwnerUI('unfocuses the editor before opening the asset picker', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pendingPicker = Completer<XFile?>();
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        imagePicker: FakeImagePicker(onPickImage: () => pendingPicker.future),
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      final cityField = find.widgetWithText(TextFormField, 'Città');
      await tester.tap(cityField);
      await tester.pump();
      final cityEditable = find.descendant(
        of: cityField,
        matching: find.byType(EditableText),
      );
      final cityFocusNode = tester.widget<EditableText>(cityEditable).focusNode;
      expect(FocusManager.instance.primaryFocus, same(cityFocusNode));
      final addAsset = find.byKey(
        const ValueKey<String>('admin_submission_add_asset'),
      );
      await revealAdminEditorWidget(tester, addAsset);
      expect(FocusManager.instance.primaryFocus, same(cityFocusNode));

      await tester.tap(addAsset);
      await tester.pump();

      expect(viewModel.operations.addAsset.snapshot.isRunning, isTrue);
      expect(FocusManager.instance.primaryFocus, isNot(same(cityFocusNode)));
      // A keyboard event arriving after the picker starts cannot mutate the
      // draft while the editor's focus barrier is active.
      await tester.enterText(cityField, 'Changed while picking');
      expect(viewModel.fields.city, 'Campobasso');

      pendingPicker.complete(null);
      await tester.pumpAndSettle();
      expect(viewModel.operations.addAsset.snapshot.completed, isTrue);

      final restoredFocusNode =
          tester.widget<EditableText>(cityEditable).focusNode..requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, same(restoredFocusNode));
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('shows an empty pending photo section with an add control', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      await revealAdminEditorWidget(tester, find.text('Foto'));
      expect(find.text('Foto'), findsOneWidget);
      expect(find.text('0 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsOneWidget,
      );
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('hides add control at the pending asset limit', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          assets: List<AdminSubmissionAsset>.generate(
            5,
            (index) => AdminSubmissionAsset(
              id: index + 1,
              url: 'https://example.com/photo-$index.jpg',
              width: 640,
              height: 480,
            ),
          ),
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      await revealAdminEditorWidget(tester, find.text('5 / 5'));
      expect(find.text('5 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsNWidgets(5));
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsNothing,
      );
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('confirms deletion before removing an asset association', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const asset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/photo.jpg',
        width: 640,
        height: 480,
      );
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(assets: const <AdminSubmissionAsset>[asset]),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      final deleteAsset = find.byWidgetPredicate(
        (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
      );
      await revealAdminEditorWidget(tester, deleteAsset);
      await tester.tap(deleteAsset);
      await tester.pumpAndSettle();
      expect(
        find.text('Rimuovere questa foto dal suggerimento?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Annulla'));
      await tester.pumpAndSettle();
      expect(repository.deleteAssetCalls, isEmpty);

      await revealAdminEditorWidget(tester, deleteAsset);
      await tester.tap(deleteAsset);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pumpAndSettle();

      expect(repository.deleteAssetCalls, <(int, int)>[(1, 2)]);
      expect(find.text('0 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('shows a generic error snackbar for add and delete failures', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const asset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/photo.jpg',
        width: 640,
        height: 480,
      );
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          status: AdminSubmissionStatus.accepted,
          assets: const <AdminSubmissionAsset>[asset],
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      expect(
        viewModel.photos.requestAdd(activation: viewModel.activation),
        isTrue,
      );
      await pumpCommandTurns(tester);
      await tester.pump();
      expect(viewModel.operations.addAsset.snapshot.hasFailure, isTrue);
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );
      $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();

      expect(
        viewModel.photos.requestDelete(2, activation: viewModel.activation),
        isTrue,
      );
      await pumpCommandTurns(tester);
      await tester.pump();
      expect(viewModel.operations.deleteAsset.snapshot.hasFailure, isTrue);
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );
      $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI(
      'disables asset, save, and moderation controls while deleting',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final pendingDelete = Completer<Result<void>>();
        const asset = AdminSubmissionAsset(
          id: 2,
          url: 'https://example.com/photo.jpg',
          width: 640,
          height: 480,
        );
        repository
          ..getByIdResults[1] = Result.success(
            sampleAdminSubmission(assets: const <AdminSubmissionAsset>[asset]),
          )
          ..pendingDeleteAsset = pendingDelete;
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);

        await revealAdminEditorWidget(
          tester,
          find.byType(ContentSubmissionAssetListItem),
        );
        expect(
          viewModel.photos.requestDelete(2, activation: viewModel.activation),
          isTrue,
        );
        await tester.pump();

        expect(
          find.byKey(const ValueKey<String>('admin_submission_add_asset')),
          findsNothing,
        );
        expect(find.byType(CustomCircularProgressIndicator), findsOneWidget);
        final removeControl = find.descendant(
          of: find.byType(ContentSubmissionAssetListItem),
          matching: find.byType(InkWell),
        );
        expect(tester.widget<InkWell>(removeControl).onTap, isNull);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Salva modifiche'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Pubblica come luogo'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Rifiuta'),
              )
              .onPressed,
          isNull,
        );

        pendingDelete.complete(const Result.success(null));
        await tester.pumpAndSettle();
      },
      disposeOwners: () => viewModel.dispose(),
    );

    testOwnerUI('keeps entered text after an asset mutation rebuild', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const asset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/photo.jpg',
        width: 640,
        height: 480,
      );
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(assets: const <AdminSubmissionAsset>[asset]),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Città'),
        'Isernia',
      );

      expect(
        viewModel.photos.requestDelete(2, activation: viewModel.activation),
        isTrue,
      );
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(TextFormField, 'Isernia'), findsOneWidget);
      expect(viewModel.fields.city, 'Isernia');
      expect(viewModel.isDirty, isTrue);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('disables publish and reject after edits and saves '
        'separately', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      repository.echoWrites = true;
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
      );
      final publishButton = find.widgetWithText(
        FilledButton,
        'Pubblica come luogo',
      );
      final rejectButton = find.widgetWithText(FilledButton, 'Rifiuta');
      expect(tester.widget<FilledButton>(publishButton).onPressed, isNotNull);
      expect(tester.widget<FilledButton>(rejectButton).onPressed, isNotNull);
      expect(find.text('Accetta'), findsNothing);

      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(TextFormField, 'Città'),
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Città'),
        'Isernia',
      );
      await tester.pump();

      await revealAdminEditorWidget(tester, publishButton);
      expect(tester.widget<FilledButton>(publishButton).onPressed, isNull);
      expect(tester.widget<FilledButton>(rejectButton).onPressed, isNull);
      expect(
        find.text(
          'Salva le modifiche prima di moderare. Il salvataggio non pubblica.',
        ),
        findsOneWidget,
      );

      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Salva modifiche'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
      await tester.pumpAndSettle();

      expect(repository.updateIds, <int>[1]);
      expect(find.text('SHELL_MARKER'), findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('requires a concrete saved category before publication', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(category: ContentCategory.unknown),
      );
      repository.echoWrites = true;
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      final publish = find.widgetWithText(FilledButton, 'Pubblica come luogo');
      await revealAdminEditorWidget(tester, publish);

      final reject = find.widgetWithText(FilledButton, 'Rifiuta');
      expect(tester.widget<FilledButton>(publish).onPressed, isNull);
      expect(tester.widget<FilledButton>(reject).onPressed, isNotNull);
      expect(
        find.text('Seleziona una categoria e salva prima di pubblicare.'),
        findsOneWidget,
      );

      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(InputChip, 'Natura'),
      );
      await tester.tap(find.widgetWithText(InputChip, 'Natura'));
      await tester.pump();

      await revealAdminEditorWidget(tester, publish);
      expect(tester.widget<FilledButton>(publish).onPressed, isNull);
      expect(tester.widget<FilledButton>(reject).onPressed, isNull);
      expect(
        find.text(
          'Salva le modifiche prima di moderare. Il salvataggio non pubblica.',
        ),
        findsOneWidget,
      );

      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Salva modifiche'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
      await tester.pumpAndSettle();

      expect(repository.updateInputs.single.category, ContentCategory.nature);
      expect(viewModel.isDirty, isFalse);
      expect(find.text('SHELL_MARKER'), findsNothing);

      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(tester, publish);
      expect(tester.widget<FilledButton>(publish).onPressed, isNotNull);
      expect(tester.widget<FilledButton>(reject).onPressed, isNotNull);
      expect(
        find.text('Seleziona una categoria e salva prima di pubblicare.'),
        findsNothing,
      );
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('disables moderation while a save request is pending', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Salva modifiche'),
      );

      for (final action in ['Pubblica come luogo', 'Rifiuta']) {
        final button = find.widgetWithText(FilledButton, action);
        expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      }
      // Without changes, only the pending Save can disable moderation.
      final refresh = holdRefresh();
      await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
      await pumpCommandTurns(tester);
      expect(repository.getByIdIds, [1, 1]);
      expect(saveAdmissions, [viewModel.operations.save.executionId]);
      expect(viewModel.isDirty, isFalse);

      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Pubblica come luogo'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Rifiuta'))
            .onPressed,
        isNull,
      );
      refresh.complete(Result.success(sampleAdminSubmission()));
      await tester.pumpAndSettle();
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('does not auto-confirm publication when save completes '
        'during confirmation', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      final publish = find.widgetWithText(FilledButton, 'Pubblica come luogo');
      await revealAdminEditorWidget(tester, publish);

      await tester.tap(publish);
      await tester.pump();
      expect(
        find.text('Confermi di voler pubblicare questo contributo come luogo?'),
        findsOneWidget,
      );

      final refresh = holdRefresh();
      expect(viewModel.save.request(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      expect(repository.getByIdIds, [1, 1]);
      expect(viewModel.operations.save.snapshot.isRunning, isTrue);
      refresh.complete(Result.success(sampleAdminSubmission()));
      await tester.pumpAndSettle();
      expect(viewModel.operations.save.snapshot.completed, isTrue);

      expect(
        find.text('Confermi di voler pubblicare questo contributo come luogo?'),
        findsOneWidget,
      );
      expect(repository.promoteCalls, isEmpty);

      await tester.tap(find.widgetWithText(TextButton, 'Annulla'));
      await tester.pumpAndSettle();

      // Save completes under the dialog without closing the editor:
      // refreshes the dashboard instead of running a stale moderation.
      expect(repository.promoteCalls, isEmpty);
      expect(find.text('SHELL_MARKER'), findsNothing);
    }, disposeOwners: () => viewModel.dispose());

    for (final dialogAction in ['Annulla', 'Conferma']) {
      testOwnerUI('does not run a stale rejection when save completes '
          'during its confirmation ($dialogAction)', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        final reject = find.widgetWithText(FilledButton, 'Rifiuta');
        await revealAdminEditorWidget(tester, reject);

        await tester.tap(reject);
        await tester.pump();
        expect(
          find.text('Confermi di voler rifiutare questo contributo?'),
          findsOneWidget,
        );

        final refresh = holdRefresh();
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        expect(repository.getByIdIds, [1, 1]);
        expect(viewModel.operations.save.snapshot.isRunning, isTrue);
        refresh.complete(Result.success(sampleAdminSubmission()));
        await tester.pumpAndSettle();
        expect(viewModel.operations.save.snapshot.completed, isTrue);

        await tester.tap(
          find.widgetWithText(
            dialogAction == 'Conferma' ? FilledButton : TextButton,
            dialogAction,
          ),
        );
        await tester.pumpAndSettle();

        expect(repository.rejectIds, isEmpty);
        expect(find.text('SHELL_MARKER'), findsNothing);
      }, disposeOwners: () => viewModel.dispose());
    }

    testOwnerUI('rechecks busy state before confirming publication', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pendingPick = Completer<XFile?>();
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        imagePicker: FakeImagePicker(onPickImage: () => pendingPick.future),
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      final publish = find.widgetWithText(FilledButton, 'Pubblica come luogo');
      await revealAdminEditorWidget(tester, publish);
      await tester.tap(publish);
      await tester.pumpAndSettle();

      expect(
        viewModel.photos.requestAdd(activation: viewModel.activation),
        isTrue,
      );
      await tester.pump();
      expect(viewModel.operations.addAsset.snapshot.isRunning, isTrue);
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pump();

      expect(repository.promoteCalls, isEmpty);
      pendingPick.complete(null);
      await tester.pumpAndSettle();
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('disables save while a rejection request is pending', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pendingReject = Completer<Result<void>>();
      repository
        ..getByIdResults[1] = Result.success(sampleAdminSubmission())
        ..pendingReject = pendingReject;
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      expect(
        viewModel.moderation.requestReject(activation: viewModel.activation),
        isTrue,
      );
      await tester.pump();

      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Salva modifiche'),
            )
            .onPressed,
        isNull,
      );
      pendingReject.complete(const Result.success(null));
      await tester.pumpAndSettle();
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI(
      'keeps edited data on save failure and shows an error snackbar',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository
          ..getByIdResults[1] = Result.success(sampleAdminSubmission())
          ..updateResult = Result.error(TestException('update failed'));
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Città'),
          'Isernia',
        );
        await tester.pump();
        await revealAdminEditorWidget(
          tester,
          find.widgetWithText(FilledButton, 'Salva modifiche'),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
        await tester.pumpAndSettle();

        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsOneWidget,
        );
        expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
        expect(viewModel.fields.city, 'Isernia');
        $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
      },
      disposeOwners: () => viewModel.dispose(),
    );

    testOwnerUI('rejects a clean submission only after confirmation', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Rifiuta'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Rifiuta'));
      await tester.pumpAndSettle();

      expect(
        find.text('Confermi di voler rifiutare questo contributo?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(TextButton, 'Annulla'));
      await tester.pumpAndSettle();

      expect(repository.rejectIds, isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Rifiuta'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pumpAndSettle();

      expect(repository.rejectIds, <int>[1]);
      expect(find.text('SHELL_MARKER'), findsOneWidget);
    }, disposeOwners: () => viewModel.dispose());

    for (final closes in [true, false]) {
      testOwnerUI('asks the route once after moderation (closes: $closes)', (
        tester,
      ) async {
        closesAfterModeration = closes;
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          submissionId: 1,
          load: true,
        );
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();

        expect(
          viewModel.moderation.requestReject(activation: viewModel.activation),
          isTrue,
        );
        await tester.pumpAndSettle();
        // Another notification of the owner cannot ask again.
        final review = viewModel.beginExitDecision(viewModel.activation);
        if (review != null) viewModel.endExitDecision(review);
        await tester.pumpAndSettle();

        expect(viewModel.operations.reject.snapshot.completed, isTrue);
        expect(moderationCloses, [AdminSubmissionStatus.rejected]);
        expect(
          find.byType(AdminSubmissionEditorScreen),
          closes ? findsNothing : findsOneWidget,
        );
      }, disposeOwners: () => viewModel.dispose());
    }

    testOwnerUI('publishes a place draft after explicit confirmation', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
      );
      // A place draft offers exactly one publication CTA.
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
        findsNothing,
      );
      await tester.tap(
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Confermi di voler pubblicare questo contributo come luogo?'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pumpAndSettle();

      expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
        (1, AdminPromotionTarget.place),
      ]);
      expect(find.text('SHELL_MARKER'), findsOneWidget);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('publishes an event draft as an event', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          startDate: DateTime.utc(2026, 9, 20, 10),
          endDate: DateTime.utc(2026, 9, 20, 12),
          assets: [submissionCopy(1), submissionCopy(2)],
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
      );
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
        findsNothing,
      );
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Confermi di voler pubblicare questo contributo come evento?',
        ),
        findsOneWidget,
      );
      expect(find.text('Saranno pubblicate 2 foto.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
      await tester.pumpAndSettle();

      expect(repository.promoteCalls, <(int, AdminPromotionTarget)>[
        (1, AdminPromotionTarget.event),
      ]);
      expect(repository.promoteAssetIds.single, [1, 2]);
      expect(find.text('SHELL_MARKER'), findsOneWidget);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('keeps event publication CTA and renders a temporal issue', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(startDate: DateTime.utc(2026, 3, 29, 0, 30)),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      viewModel.fields.setStartClockTime(
        EventClockTime(2, 30),
        activation: viewModel.activation,
      );
      await tester.pumpWidget(app);
      await tester.pumpAndSettle();
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      expect(find.textContaining('non esiste in Italia'), findsOneWidget);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
      );
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
        findsNothing,
      );
    }, disposeOwners: () => viewModel.dispose());

    group('promotion error messages', () {
      Future<void> pumpPendingEditor(
        WidgetTester tester, {
        ImagePicker? imagePicker,
        AdminEditorSession? editorSession,
        int assetCount = 0,
      }) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(
            assets: [
              for (var id = 1; id <= assetCount; id++)
                AdminSubmissionAsset(
                  id: id,
                  url: 'https://example.com/photo-$id.jpg',
                  width: 640,
                  height: 480,
                ),
            ],
          ),
        );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          imagePicker: imagePicker,
          editorSession: editorSession,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
      }

      testOwnerUI('names an uploaded photo that is no longer available', (
        tester,
      ) async {
        repository.addAssetResult = const Result.error(
          AdminContentSubmissionApiException(
            statusCode: 409,
            code: 'ASSET_UNAVAILABLE',
            message: 'API failure',
          ),
        );
        // Created here, so that it completes in fake time.
        contentSubmissionRepository.uploadImageTaskResult =
            FakeImageUploadTask.completed(
              const Result.success(
                SubmissionAsset(
                  secureUrl: 'https://example.com/upload.jpg',
                  width: 1,
                  height: 1,
                ),
              ),
            );
        await pumpPendingEditor(
          tester,
          imagePicker: FakeImagePicker(
            onPickImage: () async =>
                XFile.fromData(Uint8List.fromList([1]), name: 'photo.jpg'),
          ),
        );
        expect(
          viewModel.photos.requestAdd(activation: viewModel.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        await tester.pump();
        expect(repository.addAssetCalls, hasLength(1));
        expect(
          find.text('La foto caricata non è più disponibile. Prova di nuovo.'),
          findsOneWidget,
        );
        $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
      }, disposeOwners: () => viewModel.dispose());

      for (final (name, assetCount, readPending, message) in [
        (
          'below the photo limit, adds before deleting',
          kMaximumSubmissionAssetCount - 1,
          false,
          'Una foto può contenere dati personali. Aggiungila di nuovo, '
              'controlla che ci sia, poi elimina la precedente.',
        ),
        (
          'at the photo limit, saves and records before deleting',
          kMaximumSubmissionAssetCount,
          false,
          'Una foto può contenere dati personali e non c’è posto per altre. '
              'Prima di eliminarla salva il file originale e annota la '
              'sostituzione nella checklist privata. Poi aggiungila di nuovo e '
              'chiudi la voce solo quando la vedi nel contributo.',
        ),
        (
          'without a verified photo count, deletes nothing',
          kMaximumSubmissionAssetCount - 1,
          true,
          'Una foto può contenere dati personali. Non eliminarla ancora: '
              'ricarica il contributo per verificare il numero di foto, poi '
              'riprova a pubblicare.',
        ),
      ]) {
        testOwnerUI('an unsanitized photo $name', (tester) async {
          final session = AdminEditorSession();
          await pumpPendingEditor(
            tester,
            editorSession: session,
            assetCount: assetCount,
          );
          repository.promoteResults
            ..clear()
            ..add(
              const Result.error(
                AdminContentSubmissionApiException(
                  statusCode: 422,
                  code: 'PROMOTION_ASSET_NOT_SANITIZED',
                  message: 'API failure',
                ),
              ),
            );
          expect(
            viewModel.moderation.requestPromote(
              AdminPromotionTarget.place,
              activation: viewModel.activation,
            ),
            isTrue,
          );
          // An unsettled read makes the last known count unreliable.
          if (readPending) expect(session.admitHydration(), isNotNull);
          expect(
            viewModel.photos.hasCapacity,
            readPending ? isNull : assetCount < kMaximumSubmissionAssetCount,
          );
          expect(viewModel.photos.remote, hasLength(assetCount));
          await pumpCommandTurns(tester);
          await tester.pump();

          expect(find.text(message), findsOneWidget);
          expect(viewModel.status, AdminSubmissionStatus.pending);
          expect(viewModel.photos.remote, hasLength(assetCount));
          $scaffoldMessengerKey.currentState!.clearSnackBars();
          $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
        }, disposeOwners: () => viewModel.dispose());
      }

      testOwnerUI('maps readiness codes to actionable Italian copy', (
        tester,
      ) async {
        for (final entry in <(String?, String)>[
          (
            'PROMOTION_COORDINATES_REQUIRED',
            'Imposta coordinate valide e salva prima di pubblicare.',
          ),
          (
            'PROMOTION_INVALID_COORDINATES',
            'Imposta coordinate valide e salva prima di pubblicare.',
          ),
          (
            'PROMOTION_CITY_NOT_FOUND',
            'La città non corrisponde a una località disponibile. '
                'Correggila e salva.',
          ),
          (
            'PROMOTION_START_DATE_REQUIRED',
            "Imposta una data di inizio e salva prima di pubblicare l'evento.",
          ),
          (
            'PROMOTION_TARGET_CONFLICT',
            'Il contributo è già stato pubblicato con un tipo diverso.',
          ),
          (
            'PROMOTION_CATEGORY_REQUIRED',
            'Seleziona una categoria e salva prima di pubblicare.',
          ),
        ]) {
          await pumpPendingEditor(tester);
          repository.promoteResults
            ..clear()
            ..add(
              Result.error(
                AdminContentSubmissionApiException(
                  statusCode: entry.$1 == 'PROMOTION_TARGET_CONFLICT'
                      ? 409
                      : 422,
                  code: entry.$1,
                  message: 'API failure',
                ),
              ),
            );

          expect(
            viewModel.moderation.requestPromote(
              AdminPromotionTarget.place,
              activation: viewModel.activation,
            ),
            isTrue,
          );
          await pumpCommandTurns(tester);
          await tester.pump();

          expect(find.text(entry.$2), findsOneWidget);
          expect(viewModel.status, AdminSubmissionStatus.pending);
          $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
          router.go('/shell');
          await tester.pumpAndSettle();
        }
      }, disposeOwners: () => viewModel.dispose());
    });

    testOwnerUI('renders promoted accepted rows read-only with linkage', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          status: AdminSubmissionStatus.accepted,
          promotion: const AdminSubmissionPromotion(
            target: AdminPromotionTarget.event,
            entityId: 123,
          ),
          assets: const <AdminSubmissionAsset>[
            AdminSubmissionAsset(
              id: 2,
              url: 'https://example.com/photo.jpg',
              width: 640,
              height: 480,
            ),
          ],
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      await revealAdminEditorWidget(tester, find.text('Luogo · Accettato'));
      expect(find.text('Luogo · Accettato'), findsOneWidget);
      expect(find.text('Pubblicato come evento · ID 123'), findsOneWidget);
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
        findsNothing,
      );
      // No moderation or Save controls remain.
      expect(find.widgetWithText(FilledButton, 'Accetta'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come luogo'),
        findsNothing,
      );
      expect(
        find.widgetWithText(FilledButton, 'Pubblica come evento'),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Rifiuta'), findsNothing);
      expect(
        find.widgetWithText(FilledButton, 'Salva modifiche'),
        findsNothing,
      );

      // Attempted interaction leaves the ViewModel untouched: the tap is
      // suppressed by the pointer barrier, so no state can change.
      final cityField = find.widgetWithText(TextFormField, 'Città');
      expect(cityField, findsOneWidget);
      await tester.tap(cityField, warnIfMissed: false);
      await tester.pump();

      expect(viewModel.isDirty, isFalse);
      expect(viewModel.fields.city, 'Campobasso');
      // Requesting focus on the locked field cannot make it primary.
      final lockedNode = _requestFocusOn(tester, cityField);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNot(equals(lockedNode)));
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('excludes keyboard focus from locked fields while busy', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final pendingDelete = Completer<Result<void>>();
      const asset = AdminSubmissionAsset(
        id: 2,
        url: 'https://example.com/photo.jpg',
        width: 640,
        height: 480,
      );
      repository
        ..getByIdResults[1] = Result.success(
          sampleAdminSubmission(assets: const <AdminSubmissionAsset>[asset]),
        )
        ..pendingDeleteAsset = pendingDelete;
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      expect(
        viewModel.photos.requestDelete(2, activation: viewModel.activation),
        isTrue,
      );
      await tester.pump();
      expect(viewModel.operations.deleteAsset.snapshot.isRunning, isTrue);

      final cityField = find.widgetWithText(TextFormField, 'Città');
      // While locked, requesting focus on an inner field never makes it the
      // primary focus.
      final lockedNode = _requestFocusOn(tester, cityField);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, isNot(equals(lockedNode)));
      expect(viewModel.isDirty, isFalse);

      pendingDelete.complete(const Result.success(null));
      await tester.pumpAndSettle();

      // Unlocked again, the same request focuses the field normally.
      final unlockedNode = _requestFocusOn(tester, cityField);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus, equals(unlockedNode));
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('keeps drafts locked while a save is running and restores '
        'interaction afterwards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Salva modifiche'),
      );

      final refresh = holdRefresh();
      expect(viewModel.save.request(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      expect(repository.getByIdIds, [1, 1]);
      expect(viewModel.operations.save.snapshot.isRunning, isTrue);

      // Tapping the city field while saving cannot dirty the editor.
      await tester.tap(
        find.widgetWithText(TextFormField, 'Città'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(viewModel.isDirty, isFalse);
      expect(viewModel.fields.city, 'Campobasso');

      refresh.complete(Result.success(sampleAdminSubmission()));
      await tester.pumpAndSettle();
      // Save keeps the editor open for further edits.
      expect(find.text('SHELL_MARKER'), findsNothing);
    }, disposeOwners: () => viewModel.dispose());
    testOwnerUI('renders historical accepted rows read-only without Save', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          status: AdminSubmissionStatus.accepted,
          assets: const <AdminSubmissionAsset>[
            AdminSubmissionAsset(
              id: 2,
              url: 'https://example.com/photo.jpg',
              width: 640,
              height: 480,
            ),
          ],
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      await revealAdminEditorWidget(tester, find.text('Luogo · Accettato'));
      expect(find.text('Luogo · Accettato'), findsOneWidget);
      // Historical accepted rows carry no durable link and none is invented.
      expect(find.text('Pubblicato come evento · ID 123'), findsNothing);
      expect(find.textContaining('Pubblicato come'), findsNothing);
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Accetta'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Rifiuta'), findsNothing);
      // The Save control is hidden entirely for read-only rows.
      expect(find.text('Salva modifiche'), findsNothing);

      // Attempted interaction leaves the ViewModel untouched.
      await tester.tap(
        find.widgetWithText(TextFormField, 'Città'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(viewModel.isDirty, isFalse);
      expect(viewModel.fields.city, 'Campobasso');
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('renders rejected rows read-only without Save', (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.getByIdResults[1] = Result.success(
        sampleAdminSubmission(
          status: AdminSubmissionStatus.rejected,
          assets: const <AdminSubmissionAsset>[
            AdminSubmissionAsset(
              id: 2,
              url: 'https://example.com/photo.jpg',
              width: 640,
              height: 480,
            ),
          ],
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
        submissionId: 1,
      );
      expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
      await pumpCommandTurns(tester);
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);

      await revealAdminEditorWidget(tester, find.text('Luogo · Rifiutato'));
      expect(find.text('Luogo · Rifiutato'), findsOneWidget);
      expect(find.text('1 / 5'), findsOneWidget);
      expect(find.byType(AppNetworkImage), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('admin_submission_add_asset')),
        findsNothing,
      );
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == 'Rimuovi foto',
        ),
        findsNothing,
      );
      expect(find.widgetWithText(FilledButton, 'Accetta'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Rifiuta'), findsNothing);
      expect(find.text('Salva modifiche'), findsNothing);

      // Attempted interaction leaves the ViewModel untouched.
      await tester.tap(
        find.widgetWithText(TextFormField, 'Città'),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(viewModel.isDirty, isFalse);
      expect(viewModel.fields.city, 'Campobasso');
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('shows the profile-specific create failure message', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      repository.createResult = const Result.error(
        AdminContentSubmissionApiException(
          statusCode: 422,
          code: 'ADMIN_PROFILE_INCOMPLETE',
          message: 'Profile is incomplete.',
        ),
      );
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
      );
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Città'),
        'Isernia',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Luogo o evento'),
        'Palazzo',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Crea contributo'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          "Il profilo amministratore richiede un nome e un'email validi.",
        ),
        findsOneWidget,
      );
      $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI('blocks an incomplete event save with a date-section issue', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      viewModel = await openAdminEditor(
        tester: tester,
        repository: repository,
        contentSubmissionRepository: contentSubmissionRepository,
      );
      viewModel
        ..fields.setCity('Isernia', activation: viewModel.activation)
        ..fields.setName('Sagra del Tartufo', activation: viewModel.activation)
        ..fields.setEventEnabled(
          enabled: true,
          activation: viewModel.activation,
        );
      await tester.pumpWidget(app);
      unawaited(router.push('/editor'));
      await tester.pumpAndSettle();
      await showAdminEditorActions(tester);
      await revealAdminEditorWidget(
        tester,
        find.widgetWithText(FilledButton, 'Crea contributo'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Crea contributo'));
      await tester.pumpAndSettle();
      await revealAdminEditorWidget(
        tester,
        find.text('Seleziona una data di inizio.'),
      );

      expect(find.text('Seleziona una data di inizio.'), findsOneWidget);
      expect(viewModel.fields.eventTimeIssue, EventTimeIssue.missingStartDate);
      expect(repository.createInputs, isEmpty);
      expect(viewModel.operations.save.snapshot.data, isNull);
    }, disposeOwners: () => viewModel.dispose());

    testOwnerUI(
      'cancelling an inverted end-date picker preserves the invalid draft',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final originalStart = DateTime.utc(2027, 1, 1, 10);
        final originalEnd = DateTime.utc(2026, 12, 31, 22, 59, 59, 999, 999);
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(startDate: originalStart, endDate: originalEnd),
        );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);

        final endDateChip = find.textContaining('Finisce il');
        await revealAdminEditorWidget(tester, endDateChip);
        await tester.tap(endDateChip);
        await tester.pump();
        expect(find.byType(DatePickerDialog), findsOneWidget);

        var pickerActions = find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.byType(TextButton),
        );
        expect(pickerActions, findsNWidgets(2));
        await tester.tap(pickerActions.first);
        await tester.pumpAndSettle();

        expect(viewModel.fields.startDate, originalStart);
        expect(viewModel.fields.endDate, originalEnd);
        expect(viewModel.isDirty, isFalse);
        expect(repository.updateInputs, isEmpty);
        expect(viewModel.fields.validateEventTime(), isFalse);
        expect(viewModel.fields.eventTimeIssue, EventTimeIssue.invalidRange);
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        expect(repository.updateInputs, isEmpty);

        await revealAdminEditorWidget(tester, endDateChip);
        await tester.tap(endDateChip);
        await tester.pump();
        pickerActions = find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.byType(TextButton),
        );
        await tester.tap(pickerActions.last);
        await tester.pumpAndSettle();

        expect(viewModel.fields.endCalendarDate, EventCalendarDate(2027, 1, 1));
        expect(
          viewModel.fields.endDate!.isBefore(viewModel.fields.startDate!),
          isFalse,
        );
        expect(viewModel.fields.eventTimeIssue, isNull);
        expect(viewModel.isDirty, isTrue);
      },
      disposeOwners: () => viewModel.dispose(),
    );

    for (final retrySucceeds in [false, true]) {
      testOwnerUI('Save receipts isolate dialog effects across success/error'
          '${retrySucceeds ? '/success' : ' on a clean draft (DF1)'}', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 2600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        final routeResult = router.push<bool>('/editor');
        var pops = 0;
        bool? returned;
        unawaited(
          routeResult.then((value) {
            pops++;
            returned = value;
          }),
        );
        await tester.pumpAndSettle();
        final publish = find.widgetWithText(
          FilledButton,
          'Pubblica come luogo',
        );
        await revealAdminEditorWidget(tester, publish);
        await tester.tap(publish);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);

        final first = Completer<Result<AdminSubmission>>();
        repository.onGetById = (_) => first.future;
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        final firstId = viewModel.operations.save.executionId;
        await pumpCommandTurns(tester);
        // A Save without changes enters at its association refresh.
        expect(repository.getByIdIds, [1, 1]);
        first.complete(Result.success(sampleAdminSubmission()));
        await tester.pumpAndSettle();
        expect(pops, 0);

        final second = Completer<Result<AdminSubmission>>();
        if (retrySucceeds) {
          viewModel.fields.setCity('Termoli', activation: viewModel.activation);
          repository.pendingUpdate = second;
        } else {
          repository.onGetById = (_) => second.future;
        }
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        final secondId = viewModel.operations.save.executionId;
        expect(secondId, greaterThan(firstId!));
        await pumpCommandTurns(tester);
        expect(repository.updateIds, retrySucceeds ? [1] : isEmpty);
        expect(repository.getByIdIds, hasLength(retrySucceeds ? 2 : 3));
        second.complete(Result.error(TestException('second save failed')));
        await tester.pumpAndSettle();
        expect(viewModel.operations.save.snapshot.hasFailure, isTrue);
        expect(pops, 0);
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsOneWidget,
        );
        $scaffoldMessengerKey.currentState!.removeCurrentSnackBar();
        await tester.pumpAndSettle();
        viewModel.fields.setName(
          viewModel.fields.name,
          activation: viewModel.activation,
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsNothing,
        );

        if (retrySucceeds) {
          final third = Completer<Result<AdminSubmission>>();
          repository
            ..onGetById = null
            ..echoWrites = true
            ..pendingUpdate = third;
          // The failed Update may have committed: read back, then retry it.
          expect(
            viewModel.save.request(activation: viewModel.activation),
            isFalse,
          );
          expect(
            viewModel.save.requestReadBack(activation: viewModel.activation),
            isTrue,
          );
          await tester.pumpAndSettle();
          expect(pops, 0);
          expect(
            viewModel.save.request(
              activation: viewModel.activation,
              resumeCaptured: true,
            ),
            isTrue,
          );
          expect(viewModel.operations.save.executionId, greaterThan(secondId!));
          await pumpCommandTurns(tester);
          expect(repository.updateIds, [1, 1]);
          third.complete(Result.success(sampleAdminSubmission()));
          await tester.pumpAndSettle();
          expect(viewModel.operations.save.snapshot.completed, isTrue);
          expect(pops, 0);
        } else {
          expect(viewModel.isDirty, isFalse);
        }
        await tester.tap(find.widgetWithText(FilledButton, 'Conferma'));
        await tester.pumpAndSettle();
        expect(repository.promoteCalls, isEmpty);
        expect(repository.rejectIds, isEmpty);
        expect(pops, 0);
        expect(returned, isNull);
        expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
        await pumpCommandTurns(tester);
        expect(pops, 0);
        expect(tester.takeException(), isNull);
      }, disposeOwners: () => viewModel.dispose());
    }

    for (final outcome in ['success', 'expected error', 'raw error']) {
      testOwnerUI('binding seeds old terminal and replacement ignores '
          'late owner $outcome completion', (tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 2600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final logger = MockLogger();
        addTearDown(installCommandTestReporting(logger));
        final detailedStackTraces = commands.Command.detailedStackTraces;
        commands.Command.detailedStackTraces = false;
        addTearDown(() {
          commands.Command.detailedStackTraces = detailedStackTraces;
        });
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        await pumpCommandTurns(tester);
        expect(viewModel.operations.save.snapshot.completed, isTrue);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
        final oldOwner = viewModel;
        final oldUpdate = Completer<Result<AdminSubmission>>();
        repository.pendingUpdate = oldUpdate;
        oldOwner.fields.setCity('Termoli', activation: oldOwner.activation);
        expect(oldOwner.save.request(activation: oldOwner.activation), isTrue);
        await pumpCommandTurns(tester);
        expect(repository.updateIds, [1]);
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        oldOwner.dispose();
        rebuildEditor(() {});
        await tester.pumpAndSettle();
        await tester.pump(const Duration(milliseconds: 50));
        final runtimeError = StateError('old owner runtime');
        final runtimeStack = StackTrace.fromString('old owner stack');
        switch (outcome) {
          case 'success':
            oldUpdate.complete(Result.success(sampleAdminSubmission()));
          case 'expected error':
            oldUpdate.complete(Result.error(TestException('old owner failed')));
          case 'raw error':
            oldUpdate.completeError(runtimeError, runtimeStack);
        }
        await tester.pumpAndSettle();
        expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
        expect(viewModel.operations.save.snapshot.idle, isTrue);
        expect(logger.calls, hasLength(outcome == 'raw error' ? 1 : 0));
        if (outcome == 'raw error') {
          expect(logger.calls.single.error, same(runtimeError));
          expect(logger.calls.single.stackTrace, same(runtimeStack));
        }
        expect(
          find.text('Si è verificato un errore, riprova più tardi'),
          findsNothing,
        );
        repository.pendingUpdate = null;
        expect(
          viewModel.save.request(activation: viewModel.activation),
          isTrue,
        );
        await tester.pumpAndSettle();
        expect(find.text('SHELL_MARKER'), findsNothing);
        expect(tester.takeException(), isNull);
      }, disposeOwners: () => viewModel.dispose());
    }

    for (final action in ['Pubblica come luogo', 'Rifiuta']) {
      testOwnerUI('owner replacement invalidates an open $action dialog', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(const Size(800, 2600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await tester.pumpWidget(app);
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
        final control = find.widgetWithText(FilledButton, action);
        await revealAdminEditorWidget(tester, control);
        await tester.tap(control);
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        final obsoleteConfirmation = tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Conferma'))
            .onPressed!;
        final oldOwner = viewModel;
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        oldOwner.dispose();
        rebuildEditor(() {});
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        obsoleteConfirmation();
        await tester.pumpAndSettle();
        expect(repository.promoteCalls, isEmpty);
        expect(repository.rejectIds, isEmpty);
        expect(find.byType(AdminSubmissionEditorScreen), findsOneWidget);
        expect(viewModel.operations.save.snapshot.idle, isTrue);
        expect(tester.takeException(), isNull);
      }, disposeOwners: () => viewModel.dispose());
    }

    group('location section', () {
      Future<void> pushEditor(WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(800, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(app);
        await tester.pumpAndSettle();
        unawaited(router.push('/editor'));
        await tester.pumpAndSettle();
        await showAdminEditorActions(tester);
      }

      Future<void> scrollTo(WidgetTester tester, Finder finder) =>
          revealAdminEditorWidget(tester, finder);

      testOwnerUI('create screen exposes the Posizione section', (
        tester,
      ) async {
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
        );
        await pushEditor(tester);

        await scrollTo(tester, find.text('Posizione'));
        expect(find.text('Posizione'), findsOneWidget);
        expect(find.text('Mappa'), findsOneWidget);
        expect(find.text('Coordinate'), findsOneWidget);
        expect(find.byType(GeoMap), findsNothing);

        await scrollTo(tester, find.text('Seleziona sulla mappa'));
        await tester.tap(find.text('Seleziona sulla mappa'));
        await tester.pumpAndSettle();
        expect(find.byType(GeoMap), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(GeoMap), findsNothing);
        expect(find.text('Posizione'), findsOneWidget);
        expect(viewModel.hasDiscardableWork, isFalse);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('edit screen exposes the Posizione section after load', (
        tester,
      ) async {
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        await scrollTo(tester, find.text('Posizione'));
        expect(find.text('Posizione'), findsOneWidget);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('loaded coordinates reach the location editor fields', (
        tester,
      ) async {
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(latitude: 41.5575078, longitude: 14.6485406),
        );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        final latitudeField = find.widgetWithText(
          TextFormField,
          '41.5575078',
          skipOffstage: false,
        );
        final longitudeField = find.widgetWithText(
          TextFormField,
          '14.6485406',
          skipOffstage: false,
        );
        expect(latitudeField, findsOneWidget);
        expect(longitudeField, findsOneWidget);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('mode switching alone does not dirty the editor', (
        tester,
      ) async {
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        await scrollTo(tester, find.text('Posizione'));
        await tester.tap(find.text('Coordinate'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mappa'));
        await tester.pumpAndSettle();

        expect(viewModel.isDirty, isFalse);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('a coordinate edit makes the editor dirty and disables '
          'moderation', (tester) async {
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        await scrollTo(tester, find.text('Posizione'));
        await tester.tap(find.text('Coordinate'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Latitudine'),
          '41.55',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Longitudine'),
          '14.64',
        );
        await tester.pump();
        expect(viewModel.isDirty, isTrue);

        await scrollTo(
          tester,
          find.widgetWithText(FilledButton, 'Pubblica come luogo'),
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Pubblica come luogo'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Rifiuta'),
              )
              .onPressed,
          isNull,
        );
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('an invalid location prevents Save', (tester) async {
        repository.getByIdResults[1] = Result.success(
          sampleAdminSubmission(latitude: 12.5, longitude: -3),
        );
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        // Break the loaded pair into a half-location.
        await scrollTo(tester, find.text('Posizione'));
        await tester.tap(find.text('Coordinate'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Longitudine'),
          '',
        );
        await tester.pump();

        await scrollTo(
          tester,
          find.widgetWithText(FilledButton, 'Salva modifiche'),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
        await tester.pumpAndSettle();

        expect(repository.updateIds, isEmpty);
        expect(viewModel.isDirty, isTrue);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('valid blank drafts permit Save directly from Map mode', (
        tester,
      ) async {
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
        );
        await pushEditor(tester);
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Città'),
          'Isernia',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Luogo o evento'),
          'Museo',
        );
        await tester.pump();

        await scrollTo(
          tester,
          find.widgetWithText(FilledButton, 'Crea contributo'),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Crea contributo'));
        await tester.pumpAndSettle();

        expect(repository.createInputs, isNotEmpty);
        expect(repository.createInputs.single.latitude, isNull);
        expect(repository.createInputs.single.longitude, isNull);
        expect(find.text('SHELL_MARKER'), findsNothing);
      }, disposeOwners: () => viewModel.dispose());

      testOwnerUI('successful Save persists the updated coordinate pair', (
        tester,
      ) async {
        repository.getByIdResults[1] = Result.success(sampleAdminSubmission());
        repository.echoWrites = true;
        viewModel = await openAdminEditor(
          tester: tester,
          repository: repository,
          contentSubmissionRepository: contentSubmissionRepository,
          submissionId: 1,
        );
        expect(viewModel.requestLoad(activation: viewModel.activation), isTrue);
        await pumpCommandTurns(tester);
        await pushEditor(tester);

        await scrollTo(tester, find.text('Posizione'));
        await tester.tap(find.text('Coordinate'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Latitudine'),
          '41.55',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Longitudine'),
          '14,64',
        );
        await tester.pump();

        await scrollTo(
          tester,
          find.widgetWithText(FilledButton, 'Salva modifiche'),
        );
        await tester.tap(find.widgetWithText(FilledButton, 'Salva modifiche'));
        await tester.pumpAndSettle();

        expect(repository.updateIds, <int>[1]);
        expect(repository.updateInputs.single.latitude, 41.55);
        expect(repository.updateInputs.single.longitude, 14.64);
        expect(find.text('SHELL_MARKER'), findsNothing);
      }, disposeOwners: () => viewModel.dispose());
    });
  });
}

/// Requests keyboard focus on the editable text inside [fieldFinder].
///
/// Returns the field's own [FocusNode] so callers can assert whether the
/// request made it the manager's primary focus.
FocusNode _requestFocusOn(WidgetTester tester, Finder fieldFinder) {
  final fieldNode = Focus.of(
    tester.element(
      find.descendant(of: fieldFinder, matching: find.byType(EditableText)),
    ),
  )..requestFocus();
  return fieldNode;
}
