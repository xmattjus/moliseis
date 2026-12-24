import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/ui/core/ui/content/content_base_card_grid_item.dart';
import 'package:moliseis/ui/core/ui/content/content_base_list_item.dart';
import 'package:moliseis/ui/core/ui/content/content_event_card_grid_item.dart';
import 'package:moliseis/ui/core/ui/empty_view.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

class ContentSliverGrid extends StatelessWidget {
  const ContentSliverGrid(this.items, {required this.onPressed, super.key});

  final List<ContentBase> items;
  final void Function(ContentBase content) onPressed;

  /// Card geometry of the non-compact grid, growing with enlarged text.
  static SliverGridDelegate cardDelegate(BuildContext context) {
    final enlargement = context.textEnlargement;
    return SliverGridDelegateWithMaxCrossAxisExtent(
      // With enlarged text a row is split only where every column gets at
      // least 280 dp: the date, favourite button and name need that width.
      maxCrossAxisExtent: enlargement > 1 ? 2 * 280 - 1 : kGridViewCardWidth,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      mainAxisExtent: kGridViewCardHeight * enlargement,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const SliverToBoxAdapter(
        child: EmptyView(
          text: Text("Non c'è nulla qui per il momento, riprova più tardi!"),
        ),
      );
    }

    if (context.windowSizeClass.isCompact) {
      // A list, not a fixed-extent grid, so items can grow with their content.
      return SliverList.separated(
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (_, index) {
          final content = items[index];
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kListViewCardHeight),
            child: ContentBaseListItem(
              content,
              key: ValueKey<String>('list-item:${content.remoteId}-$index'),
              onPressed: onPressed,
              horizontalTrailing: FavouriteButton(content: content),
              verticalTrailing: content is Event
                  ? EventFormattedDateTime(event: content)
                  : null,
            ),
          );
        },
      );
    }

    final childrenDelegate = SliverChildBuilderDelegate((_, index) {
      final content = items[index];

      if (content is Event) {
        return ContentEventCardGridItem(
          event: content,
          key: ValueKey<String>('grid-item:${content.remoteId}-$index'),
          onPressed: onPressed,
        );
      }

      return ContentBaseCardGridItem(
        content,
        key: ValueKey<String>('grid-item:${content.remoteId}-$index'),
        onPressed: onPressed,
        trailing: FavouriteButton(
          color: Colors.white,
          content: content,
          borderRadius: context.appShapes.circular.cornerSmall,
        ),
      );
    }, childCount: items.length);

    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      sliver: SliverGrid(
        delegate: childrenDelegate,
        gridDelegate: cardDelegate(context),
      ),
    );
  }
}
