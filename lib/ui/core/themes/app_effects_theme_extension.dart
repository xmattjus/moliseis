import 'package:material_ui/material_ui.dart';

typedef ColorFunction = Color Function(Color primary, Color surface);

class AppEffectsThemeExtension
    extends ThemeExtension<AppEffectsThemeExtension> {
  factory AppEffectsThemeExtension() {
    return AppEffectsThemeExtension._(
      containerColor: (primary, surface) {
        return Color.alphaBlend(primary.withAlpha(17), surface.withAlpha(51));
      },
      containerColor2: (primary, surface) {
        return Color.alphaBlend(primary.withAlpha(54), surface.withAlpha(51));
      },
    );
  }

  const AppEffectsThemeExtension._({
    required this.containerColor,
    required this.containerColor2,
  });
  final ColorFunction containerColor;
  final ColorFunction containerColor2;

  @override
  ThemeExtension<AppEffectsThemeExtension> copyWith({
    ColorFunction? containerColor,
    ColorFunction? containerColor2,
  }) {
    return AppEffectsThemeExtension._(
      containerColor: containerColor ?? this.containerColor,
      containerColor2: containerColor2 ?? this.containerColor2,
    );
  }

  @override
  ThemeExtension<AppEffectsThemeExtension> lerp(
    covariant ThemeExtension<AppEffectsThemeExtension>? other,
    double t,
  ) {
    if (other is! AppEffectsThemeExtension) {
      return this;
    }
    return other;
  }
}
