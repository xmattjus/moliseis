import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/domain/use-cases/favourite_get_ids_use_case.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/result.dart';
import 'package:provider/provider.dart';

import 'fake_repositories.dart';
import 'fixtures.dart';

/// Builds the provider, app theme, global messenger, and scaffold required by
/// favourite-button widget tests.
Widget favouriteButtonHarness({
  required FavouriteViewModel viewModel,
  required Widget child,
  bool ownsViewModel = false,
}) => Builder(
  builder: (context) {
    final app = MaterialApp(
      scaffoldMessengerKey: $scaffoldMessengerKey,
      theme: AppThemeData.light(context: context),
      home: Scaffold(body: child),
    );
    return ownsViewModel
        ? ChangeNotifierProvider<FavouriteViewModel>(
            create: (_) => viewModel,
            lazy: false,
            child: app,
          )
        : ChangeNotifierProvider<FavouriteViewModel>.value(
            value: viewModel,
            child: app,
          );
  },
);

/// The [Material] that [button] paints now. Read it again after every pump.
Material buttonMaterial(WidgetTester tester, Finder button) =>
    tester.widget(find.descendant(of: button, matching: find.byType(Material)));

/// The outline and corners that [button] paints now.
OutlinedBorder buttonShape(WidgetTester tester, Finder button) =>
    buttonMaterial(tester, button).shape! as OutlinedBorder;

/// Pumps the labelled favourite action of an event, loaded as [saved] or not.
///
/// Returns a finder for its button, the event, and the repository that records
/// writes. [onWrite] settles each write; by default writes succeed at once.
Future<(Finder, Event, FakeEventRepository)> pumpLabelledFavouriteAction(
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
