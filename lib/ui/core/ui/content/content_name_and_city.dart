import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/core/ui/custom_rich_text.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

class ContentNameAndCity extends StatelessWidget {
  /// Creates a vertical array composed of two [CustomRichText]s, one for [name]
  /// and one for [cityName].
  const ContentNameAndCity({
    required this.name,
    this.cityName,
    this.nameStyle,
    this.cityNameStyle,
    this.color,
    this.overflow,
    this.maxLines,
    super.key,
  }) : assert(
         color == null || nameStyle == null && cityNameStyle == null,
         'Either specify `color` or `nameStyle`/`cityNameStyle`, not both: '
         'a style takes precedence and silently ignores `color`.',
       );

  final String name;
  final String? cityName;
  final TextStyle? nameStyle;
  final TextStyle? cityNameStyle;
  final Color? color;
  final TextOverflow? overflow;

  /// The most lines [name] and [cityName] can each take.
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: <Widget>[
        CustomRichText(
          Text(name),
          labelTextStyle:
              nameStyle ??
              context.textTheme.titleMedium?.copyWith(color: color),
          overflow: overflow,
          maxLines: maxLines,
        ),
        CustomRichText(
          Text(cityName ?? 'Molise'),
          labelTextStyle:
              cityNameStyle ??
              context.textTheme.bodyMedium?.copyWith(color: color),
          icon: const Icon(Symbols.place),
          overflow: overflow,
          maxLines: maxLines,
        ),
      ],
    );
  }
}
