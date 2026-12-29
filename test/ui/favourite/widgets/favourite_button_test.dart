import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../support/command_test_support.dart';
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
      final (button, event, eventRepository) = await _pumpLabelledAction(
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

  // Not a lasting contract: optimize-content-list-rendering replaces this look
  // with the Expressive one, and this group with tests of its state matrix.
  group('legacy look of the labelled action', () {
    for (final (:saved, :outline, :radius) in [
      (saved: false, outline: 1.0, radius: 1000.0),
      (saved: true, outline: 2.0, radius: 12.0),
    ]) {
      testOwnerUI('saved=$saved', (tester) async {
        final (button, _, _) = await _pumpLabelledAction(tester, saved: saved);
        BorderRadiusGeometry corners() =>
            (buttonShape(tester, button) as RoundedRectangleBorder)
                .borderRadius;

        expect(buttonShape(tester, button).side.width, outline);
        expect(corners(), BorderRadius.circular(radius));
        if (!saved) {
          final colors = Theme.of(tester.element(button)).colorScheme;
          final material = buttonMaterial(tester, button);
          expect(material.color, Colors.transparent);
          expect(material.textStyle!.color, colors.primary);
          expect(buttonShape(tester, button).side.color, colors.outline);
        }

        final gesture = await tester.startGesture(tester.getCenter(button));
        await tester.pump(const Duration(milliseconds: 200));
        // Saved content already rests at 12 dp, so a press changes nothing.
        expect(corners(), BorderRadius.circular(12));
        await gesture.cancel();
        await tester.pumpAndSettle();
        expect(corners(), BorderRadius.circular(radius));
      });
    }
  });
}

/// Pumps the labelled action of an event and returns its button.
Future<(Finder, Event, FakeEventRepository)> _pumpLabelledAction(
  WidgetTester tester, {
  required bool saved,
  Future<Result<void>> Function()? onWrite,
}) async {
  final event = makeEvent();
  final eventRepository = FakeEventRepository(
    getFavouriteEventIdsResult: Result.success([if (saved) event.remoteId]),
    getByIdResults: {event.remoteId: Result.success(event)},
    setFavouriteEventHandler: onWrite == null
        ? null
        : (_, {required save}) => onWrite(),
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
      child: FavouriteButton.wide(content: event),
    ),
  );
  await tester.pumpAndSettle();
  return (find.bySubtype<OutlinedButton>(), event, eventRepository);
}
