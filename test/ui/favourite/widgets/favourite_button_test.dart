import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';
import 'package:provider/provider.dart';

import '../../../support/command_test_support.dart';
import '../../../support/compact_content_harness.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/favourite_button_harness.dart';
import '../../../support/fixtures.dart';

void main() {
  testOwnerUI(
    'Provider forwards load admission, failure and retry membership to buttons',
    (tester) async {
      final event = makeEvent();
      final eventRepository = FakeEventRepository(
        getByIdResults: {event.remoteId: Result.success(event)},
      );
      var pending = Completer<Result<List<int>>>();
      final places = FakePlaceRepository(
        getFavouritePlaceIdsHandler: () => pending.future,
      );
      final vm = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: eventRepository,
          placeRepository: places,
        ),
      );
      addTearDown(vm.dispose);
      await tester.pumpWidget(
        favouriteButtonHarness(
          viewModel: vm,
          ownsViewModel: true,
          child: FavouriteButton(content: event),
        ),
      );
      await pumpCommandTurns(tester);
      expect(vm.load.results.value.isRunning, isTrue);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
      final error = TestException('read failed');
      pending.complete(Result.error(error));
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      expect(vm.load.results.value.domainError, same(error));
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
      expect(find.byTooltip('Salva nei preferiti'), findsOneWidget);
      pending = Completer<Result<List<int>>>();
      eventRepository.getFavouriteEventIdsResult = Result.success([
        event.remoteId,
      ]);
      vm.load.run();
      await tester.pump();
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNull,
      );
      pending.complete(const Result.success([]));
      await pumpCommandTurns(tester);
      await tester.pumpAndSettle();
      expect(vm.load.results.value.completed, isTrue);
      expect(
        tester.widget<IconButton>(find.byType(IconButton)).onPressed,
        isNotNull,
      );
      expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
      expect(vm.favouriteEventIds, [event.remoteId]);
    },
  );

  testOwnerUI('favourite success and Undo persist true then false', (
    tester,
  ) async {
    final event = makeEvent();
    final eventRepository = FakeEventRepository();
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: eventRepository,
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: FavouriteButton(content: event),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(viewModel.isFavourite(event), isTrue);
    expect(find.text('Aggiunto ai preferiti'), findsOneWidget);
    expect(find.text('Annulla'), findsOneWidget);
    expect(
      eventRepository.setFavouriteEventCalls,
      equals([(id: 1, save: true)]),
    );

    await tester.tap(find.text('Annulla'));
    await tester.pump();

    expect(viewModel.isFavourite(event), isFalse);
    expect(
      eventRepository.setFavouriteEventCalls,
      equals([(id: 1, save: true), (id: 1, save: false)]),
    );
  });

  testOwnerUI(
    'a failed forward action rolls back and shows only generic error',
    (tester) async {
      final event = makeEvent();
      final viewModel = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: FakeEventRepository(
            setFavouriteEventResult: Result.error(
              TestException('write failed'),
            ),
          ),
          placeRepository: FakePlaceRepository(),
        ),
      );
      addTearDown(viewModel.dispose);

      await tester.pumpWidget(
        favouriteButtonHarness(
          viewModel: viewModel,
          ownsViewModel: true,
          child: FavouriteButton(content: event),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(IconButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(viewModel.isFavourite(event), isFalse);
      expect(find.text('Aggiunto ai preferiti'), findsNothing);
      expect(find.text('Annulla'), findsNothing);
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );
    },
  );

  testOwnerUI('a failed Undo restores the successfully persisted state', (
    tester,
  ) async {
    final event = makeEvent();
    final eventRepository = FakeEventRepository(
      setFavouriteEventHandler: (_, {required save}) => Future.value(
        save
            ? const Result.success(null)
            : Result.error(TestException('undo failed')),
      ),
    );
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: eventRepository,
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: FavouriteButton(content: event),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('Annulla'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump();

    expect(viewModel.isFavourite(event), isTrue);
    expect(
      eventRepository.setFavouriteEventCalls,
      equals([(id: 1, save: true), (id: 1, save: false)]),
    );
    expect(
      find.text('Si è verificato un errore, riprova più tardi'),
      findsOneWidget,
    );
  });

  testOwnerUI('a later favourite action replaces the prior Undo action', (
    tester,
  ) async {
    final firstEvent = makeEvent();
    final secondEvent = makeEvent(remoteId: 2);
    final eventRepository = FakeEventRepository();
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: eventRepository,
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: Column(
          children: [
            KeyedSubtree(
              key: const ValueKey('first-favourite-button'),
              child: FavouriteButton(content: firstEvent),
            ),
            KeyedSubtree(
              key: const ValueKey('second-favourite-button'),
              child: FavouriteButton(content: secondEvent),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('first-favourite-button')),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('second-favourite-button')),
        matching: find.byType(IconButton),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Aggiunto ai preferiti'), findsOneWidget);
    expect(find.text('Annulla'), findsOneWidget);

    await tester.tap(find.text('Annulla'));
    await tester.pump();

    expect(viewModel.isFavourite(firstEvent), isTrue);
    expect(viewModel.isFavourite(secondEvent), isFalse);
    expect(
      eventRepository.setFavouriteEventCalls,
      equals([(id: 1, save: true), (id: 2, save: true), (id: 2, save: false)]),
    );
  });

  testOwnerUI(
    'a pending later action revokes prior Undo until its write succeeds',
    (tester) async {
      final pendingSecondWrite = Completer<Result<void>>();
      final firstEvent = makeEvent();
      final secondEvent = makeEvent(remoteId: 2);
      final eventRepository = FakeEventRepository(
        setFavouriteEventHandler: (id, {required save}) =>
            id == secondEvent.remoteId
            ? pendingSecondWrite.future
            : Future.value(const Result<void>.success(null)),
      );
      final viewModel = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: eventRepository,
          placeRepository: FakePlaceRepository(),
        ),
      );
      addTearDown(viewModel.dispose);

      await tester.pumpWidget(
        favouriteButtonHarness(
          viewModel: viewModel,
          ownsViewModel: true,
          child: Column(
            children: [
              KeyedSubtree(
                key: const ValueKey('first-favourite-button'),
                child: FavouriteButton(content: firstEvent),
              ),
              KeyedSubtree(
                key: const ValueKey('second-favourite-button'),
                child: FavouriteButton(content: secondEvent),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final firstButton = find.descendant(
        of: find.byKey(const ValueKey('first-favourite-button')),
        matching: find.byType(IconButton),
      );
      final secondButton = find.descendant(
        of: find.byKey(const ValueKey('second-favourite-button')),
        matching: find.byType(IconButton),
      );
      await tester.tap(firstButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Annulla'), findsOneWidget);

      await tester.tap(secondButton);
      await tester.pump();

      expect(viewModel.isFavourite(secondEvent), isTrue);
      expect(tester.widget<IconButton>(firstButton).onPressed, isNull);
      expect(tester.widget<IconButton>(secondButton).onPressed, isNull);
      expect(find.text('Aggiunto ai preferiti'), findsNothing);
      expect(find.text('Annulla'), findsNothing);

      pendingSecondWrite.complete(const Result.success(null));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Aggiunto ai preferiti'), findsOneWidget);
      expect(find.text('Annulla'), findsOneWidget);
      expect(
        eventRepository.setFavouriteEventCalls,
        equals([(id: 1, save: true), (id: 2, save: true)]),
      );
    },
  );

  testOwnerUI(
    'a failed later action shows an error without reviving prior Undo',
    (tester) async {
      final pendingSecondWrite = Completer<Result<void>>();
      final firstEvent = makeEvent();
      final secondEvent = makeEvent(remoteId: 2);
      final eventRepository = FakeEventRepository(
        setFavouriteEventHandler: (id, {required save}) =>
            id == secondEvent.remoteId
            ? pendingSecondWrite.future
            : Future.value(const Result<void>.success(null)),
      );
      final viewModel = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: eventRepository,
          placeRepository: FakePlaceRepository(),
        ),
      );
      addTearDown(viewModel.dispose);

      await tester.pumpWidget(
        favouriteButtonHarness(
          viewModel: viewModel,
          ownsViewModel: true,
          child: Column(
            children: [
              KeyedSubtree(
                key: const ValueKey('first-favourite-button'),
                child: FavouriteButton(content: firstEvent),
              ),
              KeyedSubtree(
                key: const ValueKey('second-favourite-button'),
                child: FavouriteButton(content: secondEvent),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('first-favourite-button')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Annulla'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('second-favourite-button')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pump();

      expect(find.text('Aggiunto ai preferiti'), findsNothing);
      expect(find.text('Annulla'), findsNothing);

      pendingSecondWrite.complete(Result.error(TestException('write failed')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(viewModel.isFavourite(secondEvent), isFalse);
      expect(find.text('Annulla'), findsNothing);
      expect(
        find.text('Si è verificato un errore, riprova più tardi'),
        findsOneWidget,
      );
    },
  );

  testOwnerUI('unmounting before delayed feedback is context-safe', (
    tester,
  ) async {
    final pendingWrite = Completer<Result<void>>();
    final event = makeEvent();
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: FakeEventRepository(
          setFavouriteEventHandler: (_, {required save}) => pendingWrite.future,
        ),
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);

    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: FavouriteButton(content: event),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byType(IconButton));
    await tester.pump();
    await tester.pumpWidget(const SizedBox.shrink());
    pendingWrite.complete(Result.error(TestException('late failure')));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testOwnerUI('a cancelled press stores nothing', (tester) async {
    final event = makeEvent();
    final eventRepository = FakeEventRepository();
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: eventRepository,
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);
    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: FavouriteButton(content: event),
      ),
    );
    await tester.pumpAndSettle();

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(IconButton)),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await gesture.cancel();
    await tester.pumpAndSettle();

    expect(eventRepository.setFavouriteEventCalls, isEmpty);
    expect(viewModel.isFavourite(event), isFalse);
    expect(find.byTooltip('Salva nei preferiti'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testOwnerUI('a rejected removal restores the saved button', (tester) async {
    final event = makeEvent();
    final pendingWrite = Completer<Result<void>>();
    final eventRepository = FakeEventRepository(
      getFavouriteEventIdsResult: Result.success([event.remoteId]),
      getByIdResults: {event.remoteId: Result.success(event)},
      setFavouriteEventHandler: (_, {required save}) => pendingWrite.future,
    );
    final viewModel = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: eventRepository,
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(viewModel.dispose);
    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: viewModel,
        ownsViewModel: true,
        child: FavouriteButton(content: event),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Salva nei preferiti'), findsOneWidget);

    pendingWrite.complete(Result.error(TestException('write failed')));
    await tester.pumpAndSettle();

    expect(eventRepository.setFavouriteEventCalls, [
      (id: event.remoteId, save: false),
    ]);
    expect(viewModel.isFavourite(event), isTrue);
    expect(find.byTooltip('Rimuovi dai preferiti'), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).onPressed,
      isNotNull,
    );
    expect(
      find.text('Si è verificato un errore, riprova più tardi'),
      findsOneWidget,
    );
  });

  for (final (:saved, :label, :nextLabel, :icon) in [
    (
      saved: false,
      label: 'Salva',
      nextLabel: 'Rimuovi',
      icon: Symbols.favorite_border,
    ),
    (saved: true, label: 'Rimuovi', nextLabel: 'Salva', icon: Symbols.favorite),
  ]) {
    testOwnerUI('the labelled action toggles once from saved=$saved', (
      tester,
    ) async {
      final pendingWrite = Completer<Result<void>>();
      final (
        button,
        event,
        eventRepository,
      ) = await pumpLabelledFavouriteAction(
        tester,
        saved: saved,
        onWrite: () => pendingWrite.future,
      );

      expect(find.text(label), findsOneWidget);
      expect(tester.widget<Icon>(find.byIcon(icon)).fill, saved ? 1 : 0);

      final gesture = await tester.startGesture(tester.getCenter(button));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text(label), findsOneWidget);
      expect(find.byIcon(icon), findsOneWidget);
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(eventRepository.setFavouriteEventCalls, isEmpty);

      await tester.tap(button);
      await tester.pump();
      expect(find.text(nextLabel), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).enabled, isFalse);
      await tester.tap(button);
      expect(eventRepository.setFavouriteEventCalls, [
        (id: event.remoteId, save: !saved),
      ]);

      pendingWrite.complete(const Result.success(null));
      await tester.pumpAndSettle();
      expect(find.text(nextLabel), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).enabled, isTrue);
    });
  }

  for (final look in FavouriteLook.values) {
    group('the ${look.name} button follows membership while', () {
      testOwnerUI('a save is stored, then undone', (tester) async {
        final writes = <Completer<Result<void>>>[];
        final (button, _, _) = await pumpFavouriteButton(
          tester,
          look.create,
          saved: false,
          onWrite: () => (writes..add(Completer())).last.future,
        );
        expectFavouriteLook(tester, button, look, saved: false);
        final element = tester.element(button);

        await tester.tap(button);
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: true, usable: false);
        expect(tester.element(button), same(element));
        await tester.tap(button, warnIfMissed: false);
        expect(writes, hasLength(1));
        writes.last.complete(const Result.success(null));
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: true);

        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: false, usable: false);
        writes.last.complete(const Result.success(null));
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: false);
        expect(writes, hasLength(2));
      });

      testOwnerUI('an Undo fails', (tester) async {
        final writes = <Completer<Result<void>>>[];
        final (button, _, _) = await pumpFavouriteButton(
          tester,
          look.create,
          saved: false,
          onWrite: () => (writes..add(Completer())).last.future,
        );
        await tester.tap(button);
        writes.last.complete(const Result.success(null));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Annulla'));
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: false, usable: false);

        writes.last.complete(Result.error(TestException('undo failed')));
        await tester.pumpAndSettle();
        expectFavouriteLook(tester, button, look, saved: true);
      });

      for (final saved in [false, true]) {
        testOwnerUI('${saved ? 'a removal' : 'a save'} is stored', (
          tester,
        ) async {
          final write = Completer<Result<void>>();
          final (button, _, _) = await pumpFavouriteButton(
            tester,
            look.create,
            saved: saved,
            onWrite: () => write.future,
          );
          await tester.tap(button);
          await tester.pumpAndSettle();
          expectFavouriteLook(
            tester,
            button,
            look,
            saved: !saved,
            usable: false,
          );
          write.complete(const Result.success(null));
          await tester.pumpAndSettle();
          expectFavouriteLook(tester, button, look, saved: !saved);
        });

        testOwnerUI('${saved ? 'a removal' : 'a save'} fails', (tester) async {
          final write = Completer<Result<void>>();
          final (button, _, _) = await pumpFavouriteButton(
            tester,
            look.create,
            saved: saved,
            onWrite: () => write.future,
          );
          await tester.tap(button);
          await tester.pumpAndSettle();
          expectFavouriteLook(
            tester,
            button,
            look,
            saved: !saved,
            usable: false,
          );
          write.complete(Result.error(TestException('write failed')));
          await tester.pumpAndSettle();
          expectFavouriteLook(tester, button, look, saved: saved);
          expect(
            find.text('Si è verificato un errore, riprova più tardi'),
            findsOneWidget,
          );
        });

        testOwnerUI('other content is stored, saved=$saved', (tester) async {
          final write = Completer<Result<void>>();
          final (button, _, repository) = await pumpFavouriteButton(
            tester,
            look.create,
            saved: saved,
            onWrite: () => write.future,
          );
          // An unavailable button loses focus, and must not keep the ring.
          await focusWithKeyboard(tester, button);
          unawaited(
            tester
                .element(button)
                .read<FavouriteViewModel>()
                .setFavourite(makeEvent(remoteId: 2), save: true),
          );
          await tester.pumpAndSettle();
          expectFavouriteLook(
            tester,
            button,
            look,
            saved: saved,
            usable: false,
          );
          await tester.tap(button, warnIfMissed: false);
          expect(repository.setFavouriteEventCalls, [(id: 2, save: true)]);
          write.complete(const Result.success(null));
          await tester.pumpAndSettle();
          expectFavouriteLook(tester, button, look, saved: saved);
        });
      }
    });
  }

  for (final look in FavouriteLook.values) {
    for (final brightness in Brightness.values) {
      for (final saved in [false, true]) {
        group('${look.name}, ${brightness.name}, saved=$saved:', () {
          for (final states in [
            <WidgetState>{},
            {WidgetState.hovered},
            {WidgetState.focused},
            {WidgetState.pressed},
            {WidgetState.focused, WidgetState.pressed},
            {WidgetState.focused, WidgetState.hovered},
            {WidgetState.focused, WidgetState.hovered, WidgetState.pressed},
          ]) {
            testOwnerUI('${states.map((state) => state.name)}', (tester) async {
              final (button, _, repository) = await pumpFavouriteButton(
                tester,
                look.create,
                saved: saved,
                brightness: brightness,
              );
              final colors = Theme.of(tester.element(button)).colorScheme;
              final content = look.contentColor(colors, saved: saved);
              // Beside the heart and label, clear of the focus ring.
              final beside =
                  tester
                      .getRect(find.byWidget(buttonMaterial(tester, button)))
                      .centerLeft +
                  const Offset(7, 0);
              final resting = Color.alphaBlend(
                look.containerColor(colors, saved: saved),
                colors.surface,
              );

              final focused = states.contains(WidgetState.focused);
              final pressed = states.contains(WidgetState.pressed);
              final area = focusRingArea(tester, button);
              Future<Future<void> Function()> enter() async {
                TestGesture? mouse;
                if (states.contains(WidgetState.hovered)) {
                  mouse = await tester.createGesture(
                    kind: PointerDeviceKind.mouse,
                  );
                  await mouse.addPointer(location: tester.getCenter(button));
                }
                final press = pressed
                    ? await tester.startGesture(tester.getCenter(button))
                    : null;
                await tester.pump(const Duration(milliseconds: 150));
                await tester.pump(const Duration(milliseconds: 300));
                // On photographs it lies against the edge of the button.
                Tooltip.dismissAllToolTips();
                await tester.pump();
                await tester.pump(const Duration(milliseconds: 300));
                return () async {
                  await press?.cancel();
                  await mouse?.removePointer();
                  await tester.pumpAndSettle();
                };
              }

              Color Function(Offset at)? unfocused;
              if (focused) {
                final leave = await enter();
                unfocused = await paintedArea(tester, area);
                await leave();
                await focusWithKeyboard(tester, button);
              }
              final leave = await enter();
              expectFavouriteLook(
                tester,
                button,
                look,
                saved: saved,
                pressed: pressed,
                focused: focused,
              );
              expect(focusRingArea(tester, button), area);
              if (focused) {
                await expectFocusRing(
                  tester,
                  button,
                  look,
                  saved: saved,
                  unfocused: unfocused,
                );
              }

              var expected = resting;
              for (final (state, opacity) in [
                (WidgetState.focused, 0.1),
                (WidgetState.hovered, 0.08),
              ]) {
                if (states.contains(state)) {
                  expected = Color.alphaBlend(
                    content.withValues(alpha: opacity),
                    expected,
                  );
                }
              }
              final painted = await paintedColor(tester, beside);
              if (pressed) {
                // The ripple is still spreading over its own 10% layer.
                expect(painted, isNot(isSameColorAs(expected, threshold: .02)));
                expect(
                  tester
                      .widget<InkWell>(
                        find.descendant(
                          of: button,
                          matching: find.byType(InkWell),
                        ),
                      )
                      .overlayColor!
                      .resolve({WidgetState.pressed}),
                  isSameColorAs(content.withValues(alpha: 0.1)),
                );
              } else {
                expect(painted, isSameColorAs(expected, threshold: 0.01));
              }
              if (states.isEmpty) {
                expect(
                  contrastRatio(content, painted),
                  greaterThanOrEqualTo(4.5),
                );
              }

              await leave();
              expectFavouriteLook(
                tester,
                button,
                look,
                saved: saved,
                focused: focused,
              );
              expect(repository.setFavouriteEventCalls, isEmpty);

              if (focused) {
                FocusManager.instance.primaryFocus!.unfocus();
                await tester.pumpAndSettle();
                expectFavouriteLook(tester, button, look, saved: saved);
              }
            });
          }

          testOwnerUI('storing the change, after focus', (tester) async {
            final (button, _, _) = await pumpFavouriteButton(
              tester,
              look.create,
              saved: !saved,
              brightness: brightness,
              onWrite: () => Completer<Result<void>>().future,
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
            expectFavouriteLook(
              tester,
              button,
              look,
              saved: saved,
              usable: false,
            );
          });
        });
      }
    }

    testOwnerUI('the ${look.name} ring follows the animated corners and leaves '
        'the content clear', (tester) async {
      for (final saved in [false, true]) {
        final (button, _, _) = await pumpFavouriteButton(
          tester,
          look.create,
          saved: saved,
        );
        await focusWithKeyboard(tester, button);
        final edge = tester.getRect(
          find.byWidget(buttonMaterial(tester, button)),
        );
        for (final type in [Icon, Text]) {
          for (final content
              in find
                  .descendant(of: button, matching: find.byType(type))
                  .evaluate()) {
            final rect = tester.getRect(find.byWidget(content.widget));
            expect(edge.deflate(5).expandToInclude(rect), edge.deflate(5));
          }
        }

        final press = await tester.startGesture(tester.getCenter(button));
        // The press is recognized after 100 ms and animates for 200 ms.
        await tester.pump(const Duration(milliseconds: 100));
        final corners = <double>{};
        for (var frame = 0; frame < 12; frame++) {
          await expectFocusRing(tester, button, look, saved: saved);
          corners.add(paintedCornerRadius(tester, button));
          await tester.pump(const Duration(milliseconds: 20));
        }
        expect(
          corners.length,
          look == FavouriteLook.overlay ? 1 : greaterThan(5),
        );
        await press.cancel();
        for (var frame = 0; frame < 12; frame++) {
          await tester.pump(const Duration(milliseconds: 20));
          await expectFocusRing(tester, button, look, saved: saved);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testOwnerUI('touch hides the ${look.name} ring and keys show it', (
      tester,
    ) async {
      final (button, _, _) = await pumpFavouriteButton(
        tester,
        look.create,
        saved: false,
      );
      final focus = Focus.of(
        tester.element(
          find.descendant(of: button, matching: find.byType(Icon)),
        ),
      );
      // It is the only stop, so its focus never changes from here on.
      await moveKeyboardFocus(tester);
      for (final touched in [
        tester.getCenter(button),
        tester.getRect(button).bottomRight + const Offset(40, 40),
      ]) {
        expect(focus.hasPrimaryFocus, isTrue);
        expectFavouriteLook(tester, button, look, saved: false, focused: true);
        await expectFocusRing(tester, button, look, saved: false);

        final touch = await tester.startGesture(touched);
        await touch.cancel();
        await tester.pumpAndSettle();
        expect(focus.hasPrimaryFocus, isTrue);
        expectFavouriteLook(tester, button, look, saved: false);

        await moveKeyboardFocus(tester);
      }
      await expectFocusRing(tester, button, look, saved: false);
    });

    testOwnerUI('the ${look.name} button follows a theme change', (
      tester,
    ) async {
      final event = makeEvent();
      final viewModel = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: FakeEventRepository(
            getFavouriteEventIdsResult: Result.success([event.remoteId]),
            getByIdResults: {event.remoteId: Result.success(event)},
          ),
          placeRepository: FakePlaceRepository(),
        ),
      );
      addTearDown(viewModel.dispose);
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          favouriteButtonHarness(
            viewModel: viewModel,
            brightness: brightness,
            child: Center(child: look.create(content: event)),
          ),
        );
        await tester.pumpAndSettle();
        final button = find.bySubtype<ButtonStyleButton>();
        expect(Theme.of(tester.element(button)).brightness, brightness);
        expectFavouriteLook(tester, button, look, saved: true);
      }
    });
  }
}
