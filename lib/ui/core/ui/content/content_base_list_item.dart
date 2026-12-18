import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/ui/core/ui/content/content_name_and_city.dart';
import 'package:moliseis/ui/core/ui/media/app_network_image.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

// TODO(xmattjus): draw inkwell on top of the image.
class ContentBaseListItem extends StatelessWidget {
  const ContentBaseListItem(
    this.content, {
    this.onPressed,
    this.verticalTrailing,
    this.horizontalTrailing,
    super.key,
  });

  final ContentBase content;
  final void Function(ContentBase content)? onPressed;
  final Widget? verticalTrailing;
  final Widget? horizontalTrailing;

  @override
  Widget build(BuildContext context) {
    final minHeight = verticalTrailing != null ? 96.0 : 88.0;

    return InkWell(
      onTap: onPressed != null ? () => onPressed!(content) : null,
      child: Container(
        // Grows with the content (e.g. larger text); the Row keeps the image
        // vertically centered.
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (content.media.isNotEmpty)
              ClipPath(
                clipper: ShapeBorderClipper(
                  shape: RoundedRectangleBorder(
                    borderRadius: context.appShapes.circular.cornerMedium,
                  ),
                ),
                child: AppNetworkImage(
                  url: content.media.first.url,
                  width: 72,
                  height: 72,
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: <Widget>[
                    ContentNameAndCity(
                      name: content.name,
                      cityName: content.city?.name,
                    ),
                    ?verticalTrailing,
                  ],
                ),
              ),
            ),
            ?horizontalTrailing,
          ],
        ),
      ),
    );
  }
}
