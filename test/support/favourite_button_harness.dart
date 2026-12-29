import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/ui/core/themes/app_theme_data.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:provider/provider.dart';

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
