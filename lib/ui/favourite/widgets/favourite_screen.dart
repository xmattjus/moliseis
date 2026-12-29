import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_type.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/routing/route_names.dart';
import 'package:moliseis/routing/route_parameters.dart';
import 'package:moliseis/ui/core/ui/content/content_sliver_grid.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/ui/core/ui/skeletons/skeleton_content_sliver_grid.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/result_command.dart';

class FavouriteScreen extends StatelessWidget {
  const FavouriteScreen({required this.viewModel, super.key});

  final FavouriteViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: <Widget>[
            const SliverAppBar(
              title: Text('Preferiti'),
              elevation: 0,
              scrolledUnderElevation: 0,
            ),
            ListenableBuilder(
              listenable: viewModel,
              builder: (context, _) {
                final snapshot = viewModel.load.results.value;
                if (snapshot.completed) {
                  if (viewModel.favouriteEventIds.isEmpty &&
                      viewModel.favouritePlaceIds.isEmpty) {
                    final colorScheme = context.colorScheme;
                    return SliverFillRemaining(
                      hasScrollBody: false,
                      child: EmptyView(
                        icon: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: colorScheme.tertiaryContainer,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Symbols.favorite_border,
                            color: colorScheme.onTertiaryContainer,
                          ),
                        ),
                        text: const Text(
                          'Non hai ancora aggiunto nulla ai preferiti.',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    );
                  } else {
                    return ContentSliverGrid(
                      viewModel.favouriteEvents + viewModel.favouritePlaces,
                      onPressed: (content) {
                        GoRouter.of(context).goNamed(
                          RouteNames.favouritesPost,
                          pathParameters: {'id': content.remoteId.toString()},
                          queryParameters: {
                            'type': RouteParameters.contentTypeSlug(
                              content is Event
                                  ? ContentType.event
                                  : ContentType.place,
                            ),
                          },
                        );
                      },
                    );
                  }
                }

                if (snapshot.hasFailure) {
                  return SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyView(
                      text: const Text(
                        'Si è verificato un errore durante il caricamento.',
                      ),
                      action: TextButton(
                        onPressed: () => viewModel.load.run(),
                        child: const Text('Riprova'),
                      ),
                    ),
                  );
                }

                return const SkeletonContentSliverGrid();
              },
            ),
            const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
          ],
        ),
      ),
    );
  }
}
