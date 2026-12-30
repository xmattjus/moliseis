import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/domain/models/event.dart';
import 'package:moliseis/ui/core/themes/app_colors_theme_extension.dart';
import 'package:moliseis/ui/core/ui/content/content_base_card_grid_item.dart';
import 'package:moliseis/ui/event/widgets/components/event_formatted_date_time.dart';
import 'package:moliseis/ui/favourite/widgets/favourite_button.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

class ContentEventCardGridItem extends StatelessWidget {
  const ContentEventCardGridItem({
    required this.event,
    required this.onPressed,
    super.key,
  });

  final Event event;
  final void Function(ContentBase content) onPressed;

  @override
  Widget build(BuildContext context) {
    return ContentBaseCardGridItem(
      event,
      onPressed: onPressed,
      trailing: Wrap(
        alignment: WrapAlignment.end,
        spacing: 4,
        runSpacing: 4,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              color: AppColorsThemeExtension.imageScrim,
              borderRadius: context.appShapes.circular.cornerExtraSmall,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
              child: EventFormattedDateTime(
                event: event,
                iconColor: Colors.white,
                textColor: Colors.white,
              ),
            ),
          ),
          FavouriteButton.overlay(content: event),
        ],
      ),
    );
  }
}
