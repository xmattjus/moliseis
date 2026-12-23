import 'package:material_ui/material_ui.dart';

class CustomRichText extends StatelessWidget {
  const CustomRichText(
    this.label, {
    this.labelTextStyle,
    this.icon,
    this.iconColor,
    this.overflow,
    this.maxLines,
    super.key,
  });

  ///
  ///
  /// Typically a [Text] widget.
  final Widget label;

  /// Style for the text in the [label] of this [CustomRichText].
  ///
  /// If null, defaults to [TextTheme.bodyMedium] of [ThemeData.textTheme].
  final TextStyle? labelTextStyle;

  ///
  ///
  /// Typically an [Icon] widget.
  final Widget? icon;

  /// Color for the icon in the [icon] of this [CustomRichText].
  ///
  /// If null, [CustomRichText.labelTextStyle]'s color is used. If that's null,
  /// defaults to the color defined in [TextTheme.bodyMedium] of
  /// [ThemeData.textTheme]. If that's null, defaults to white if
  /// [ThemeData.brightness] is dark and black if
  /// [ThemeData.brightness] is light.
  final Color? iconColor;

  /// How visual overflow should be handled.
  ///
  /// [TextOverflow.visible] wraps the label onto as many lines as it needs.
  final TextOverflow? overflow;

  /// The most lines the label can take.
  ///
  /// If null, defaults to 1 unless [overflow] is [TextOverflow.visible].
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final defaults = Theme.of(context).textTheme.bodyMedium!;

    // Whether to wrap the text to new lines or not.
    final softWrap =
        maxLines != null && maxLines! > 1 || overflow == TextOverflow.visible;

    final text = DefaultTextStyle(
      style: labelTextStyle ?? defaults,
      softWrap: softWrap,
      overflow:
          overflow ?? (softWrap ? TextOverflow.ellipsis : TextOverflow.fade),
      maxLines: maxLines,
      child: label,
    );

    if (icon == null) return text;

    final fontSize = labelTextStyle?.fontSize ?? defaults.fontSize ?? 24.0;

    // The label wraps beside the icon, never underneath it.
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: <Widget>[
        IconTheme(
          data: IconThemeData(
            size: fontSize + 4.0,
            color: iconColor ?? labelTextStyle?.color ?? defaults.color,
            applyTextScaling: false,
          ),
          child: icon!,
        ),
        Flexible(child: text),
      ],
    );
  }
}
