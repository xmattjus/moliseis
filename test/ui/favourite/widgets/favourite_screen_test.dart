import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/ui/skeletons/skeleton_content_sliver_grid.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_screen.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../support/command_test_support.dart';
import '../../../support/compact_content_harness.dart';
import '../../../support/fake_repositories.dart';
import '../../../support/favourite_button_harness.dart';

void main() {
  testOwnerUI('load failure offers retry and forwards '
      'its pending and empty success states', (tester) async {
    var pending = Completer<Result<List<int>>>();
    final places = FakePlaceRepository(
      getFavouritePlaceIdsHandler: () => pending.future,
    );
    final vm = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: FakeEventRepository(),
        placeRepository: places,
      ),
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: vm,
        ownsViewModel: true,
        child: FavouriteScreen(viewModel: vm),
      ),
    );
    await pumpCommandTurns(tester);
    expect(find.byType(SkeletonContentSliverGrid), findsOneWidget);
    final failure = TestException('load failed');
    pending.complete(Result.error(failure));
    await pumpCommandTurns(tester);
    await tester.pumpAndSettle();
    expect(vm.load.results.value.domainError, same(failure));
    expect(
      find.text('Si è verificato un errore durante il caricamento.'),
      findsOneWidget,
    );
    expect(find.text('Riprova'), findsOneWidget);
    pending = Completer<Result<List<int>>>();
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    expect(vm.load.results.value.isRunning, isTrue);
    expect(find.byType(SkeletonContentSliverGrid), findsOneWidget);
    expect(find.text('Riprova'), findsNothing);
    pending.complete(const Result.success([]));
    await pumpCommandTurns(tester);
    await tester.pumpAndSettle();
    expect(vm.load.results.value.completed, isTrue);
    expect(find.byType(SkeletonContentSliverGrid), findsNothing);
    expect(
      find.text('Non hai ancora aggiunto nulla ai preferiti.'),
      findsOneWidget,
    );
  });

  testOwnerUI('empty favourites show a decorative outlined heart', (
    tester,
  ) async {
    final vm = FavouriteViewModel(
      favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
        eventRepository: FakeEventRepository(),
        placeRepository: FakePlaceRepository(),
      ),
    );
    addTearDown(vm.dispose);
    await tester.pumpWidget(
      favouriteButtonHarness(
        viewModel: vm,
        ownsViewModel: true,
        child: FavouriteScreen(viewModel: vm),
      ),
    );
    await tester.pumpAndSettle();

    final heart = find.byIcon(Symbols.favorite_border);
    expect(heart, findsOneWidget);
    // An enabled ink response or gesture detector registers a recognizer here;
    // an inactive one does not. Drags belong to the scroll view.
    final tapHandlers = find.byWidgetPredicate(
      (widget) => switch (widget) {
        RawGestureDetector(:final gestures) => gestures.keys.any(
          const {
            TapGestureRecognizer,
            DoubleTapGestureRecognizer,
            SerialTapGestureRecognizer,
            LongPressGestureRecognizer,
          }.contains,
        ),
        Listener(:final onPointerUp) => onPointerUp != null,
        _ => false,
      },
    );
    expect(
      find.descendant(
        of: find.byType(FavouriteScreen),
        matching: find.ancestor(of: heart, matching: tapHandlers),
      ),
      findsNothing,
    );
    final semantics = tester.getSemantics(heart).getSemanticsData();
    expect(semantics.hasAction(SemanticsAction.tap), isFalse);
    expect(semantics.hasAction(SemanticsAction.longPress), isFalse);
    expect(semantics.flagsCollection.isButton, isFalse);
    expect(semantics.flagsCollection.isLink, isFalse);
    expect(semantics.flagsCollection.isEnabled, Tristate.none);
    expect(
      tester.getRect(heart).bottom,
      lessThan(
        tester
            .getRect(find.text('Non hai ancora aggiunto nulla ai preferiti.'))
            .top,
      ),
    );
  });

  for (final brightness in Brightness.values) {
    testOwnerUI('the empty heart has the saved colours: ${brightness.name}', (
      tester,
    ) async {
      final vm = FavouriteViewModel(
        favouriteGetIdsUseCase: FavouriteGetIdsUseCase(
          eventRepository: FakeEventRepository(),
          placeRepository: FakePlaceRepository(),
        ),
      );
      addTearDown(vm.dispose);
      await tester.pumpWidget(
        favouriteButtonHarness(
          viewModel: vm,
          ownsViewModel: true,
          brightness: brightness,
          child: FavouriteScreen(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();

      final heart = find.byIcon(Symbols.favorite_border);
      final colors = Theme.of(tester.element(heart)).colorScheme;
      expect(colors.brightness, brightness);
      expect(tester.widget<Icon>(heart).color, colors.onTertiaryContainer);
      expect(
        await paintedColor(
          tester,
          tester.getRect(heart).centerLeft - const Offset(4, 0),
        ),
        isSameColorAs(colors.tertiaryContainer),
      );
    });
  }
}
