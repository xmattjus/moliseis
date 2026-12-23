import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/ui/core/ui/cards/card_base.dart';
import 'package:moliseis/ui/core/ui/content/content_name_and_city.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

class ContentBaseCardGridItem extends StatelessWidget {
  const ContentBaseCardGridItem(
    this.content, {
    this.width,
    this.color,
    this.onPressed,
    this.supportingText,
    this.trailing,
    super.key,
  });

  final ContentBase content;
  final double? width;
  final Color? color;
  final void Function(ContentBase content)? onPressed;
  final Widget? supportingText;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final appShapes = context.appShapes;

    return Stack(
      children: <Widget>[
        // One node for the open action and the text describing it.
        MergeSemantics(
          child: CardBase.filled(
            shape: RoundedRectangleBorder(
              borderRadius: appShapes.circular.cornerMedium,
              side: BorderSide(
                color: context.appColors.modalBorderColor,
                width: context.appSizes.borderSide.medium,
              ),
            ),
            width: width,
            // The text is white: without an image it needs a dark background.
            color:
                color ??
                (content.media.isEmpty
                    ? context.colorScheme.onPrimaryFixedVariant
                    : null),
            onPressed: onPressed != null ? () => onPressed!(content) : null,
            child: Stack(
              children: <Widget>[
                if (content.media.isNotEmpty)
                  SizedBox(
                    child: LayoutBuilder(
                      builder: (_, constraints) => ClipPath(
                        clipper: ShapeBorderClipper(
                          shape: RoundedRectangleBorder(
                            borderRadius: appShapes.circular.cornerMedium,
                          ),
                        ),
                        child: AppNetworkImage(
                          url: content.media.first.url,
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  bottom: 8,
                  left: 8,
                  right: 8,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    spacing: 8,
                    children: <Widget>[
                      ContentNameAndCity(
                        name: content.name,
                        cityName: content.city?.name,
                        color: Colors.white,
                        maxLines: context.textEnlargement > 1 ? 2 : 1,
                      ),
                      ?supportingText,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (trailing != null)
          Positioned(
            top: 8,
            left: 8,
            right: 8,
            child: Align(alignment: Alignment.topRight, child: trailing),
          ),
      ],
    );
  }
}
