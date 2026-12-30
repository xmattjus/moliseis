import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/domain/models/content_base.dart';
import 'package:moliseis/ui/core/themes/app_colors_theme_extension.dart';
import 'package:moliseis/ui/core/ui/custom_snack_bar.dart';
import 'package:moliseis/ui/favourite/view_models/favourite_view_model.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:provider/provider.dart';

enum FavouriteButtonType { small, overlay, wide }

/// A toggle that sets the saved state of [content].
///
/// Its appearance follows only whether [content] is a favourite. While any
/// favourite is being stored it is dimmed and rejects activation.
class FavouriteButton extends StatelessWidget {
  /// Creates an [IconButton] for ordinary surfaces such as list rows.
  const FavouriteButton({required this.content, super.key})
    : borderRadius = null,
      _type = FavouriteButtonType.small;

  /// Creates an [IconButton] for photographs, legible over any image.
  ///
  /// [borderRadius] defaults to the one concentric with standard cards.
  const FavouriteButton.overlay({
    required this.content,
    this.borderRadius,
    super.key,
  }) : _type = FavouriteButtonType.overlay;

  /// Creates a labelled [OutlinedButton.icon].
  const FavouriteButton.wide({required this.content, super.key})
    : borderRadius = null,
      _type = FavouriteButtonType.wide;

  final ContentBase content;
  final BorderRadius? borderRadius;
  final FavouriteButtonType _type;

  @override
  Widget build(BuildContext context) {
    return Consumer<FavouriteViewModel>(
      builder: (_, viewModel, _) {
        final isSaved = viewModel.isFavourite(content);
        final onPressed = viewModel.isUpdating
            ? null
            : () => unawaited(_handlePressed(context, content, viewModel));
        final style = _style(context, isSaved: isSaved);
        final icon = Icon(
          isSaved ? Symbols.favorite : Symbols.favorite_border,
          fill: isSaved ? 1.0 : 0.0,
        );

        if (_type == FavouriteButtonType.wide) {
          return OutlinedButton.icon(
            onPressed: onPressed,
            style: style.copyWith(
              iconSize: const WidgetStatePropertyAll(20),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 16),
              ),
            ),
            icon: icon,
            label: Semantics(
              selected: isSaved,
              child: Text(isSaved ? 'Rimuovi' : 'Salva'),
            ),
          );
        }

        return GestureDetector(
          // A disabled button lets taps through to the content behind it.
          onTap: onPressed == null ? () {} : null,
          excludeFromSemantics: true,
          child: IconButton(
            onPressed: onPressed,
            isSelected: isSaved,
            tooltip: "${isSaved ? 'Rimuovi dai' : 'Salva nei'} preferiti",
            style: style,
            icon: icon,
          ),
        );
      },
    );
  }

  ButtonStyle _style(BuildContext context, {required bool isSaved}) {
    final colorScheme = context.colorScheme;
    final corners = context.appShapes.circular;
    final isOverlay = _type == FavouriteButtonType.overlay;

    final foreground = isSaved
        ? colorScheme.onTertiaryContainer
        : isOverlay
        ? Colors.white
        : colorScheme.onSurfaceVariant;
    final background = isSaved
        ? colorScheme.tertiaryContainer
        : isOverlay
        ? AppColorsThemeExtension.imageScrim
        : Colors.transparent;
    final side = _type == FavouriteButtonType.wide && !isSaved
        ? BorderSide(color: colorScheme.outlineVariant)
        // Not null, which would bring back the default outline.
        : BorderSide.none;
    // On photographs the button controls the colours on both sides of the ring,
    // so one stroke in its own content colour is enough.
    final focusRing = isOverlay
        ? [BorderSide(color: foreground, width: 3, strokeAlign: -7 / 3)]
        : [
            BorderSide(
              color: colorScheme.secondaryFixed,
              width: 3,
              strokeAlign: -5 / 3,
            ),
            // Covers the first dp of the light one.
            BorderSide(color: colorScheme.onSecondaryFixed, width: 2),
          ];

    OutlinedBorder shapeFor(Set<WidgetState> states) {
      if (isOverlay) {
        return RoundedRectangleBorder(
          borderRadius: borderRadius ?? corners.cornerExtraSmall,
        );
      }
      if (states.contains(WidgetState.pressed)) {
        return RoundedRectangleBorder(borderRadius: corners.cornerSmall);
      }
      return isSaved
          ? RoundedRectangleBorder(borderRadius: corners.cornerMedium)
          : const StadiumBorder();
    }

    // Also derives the pressed, hovered and focused layers from [foreground].
    return OutlinedButton.styleFrom(
      foregroundColor: foreground,
      disabledForegroundColor: foreground.withValues(alpha: 0.38),
      backgroundColor: background,
      minimumSize: isOverlay
          ? const Size.square(kMinInteractiveDimension)
          : null,
    ).copyWith(
      side: WidgetStatePropertyAll(side),
      shape: WidgetStateProperty.resolveWith(shapeFor),
      backgroundBuilder: (_, states, child) =>
          states.contains(WidgetState.focused)
          ? _FocusRing(
              shape: shapeFor(states),
              strokes: focusRing,
              child: child!,
            )
          : child!,
    );
  }

  Future<void> _handlePressed(
    BuildContext context,
    ContentBase content,
    FavouriteViewModel viewModel,
  ) async {
    // An enabled callback can be invoked again before Provider rebuilds the
    // button. Revalidate against current state before producing any feedback.
    if (viewModel.isUpdating) return;

    clearAppSnackBars();
    unawaited(HapticFeedback.lightImpact());

    final wasFavourite = viewModel.isFavourite(content);
    final result = await viewModel.setFavourite(content, save: !wasFavourite);
    if (!context.mounted) return;
    if (result.isError) {
      showSnackBarGenericError(context: context);
      return;
    }

    if (!wasFavourite) {
      showSnackBar(
        context: context,
        textContent: 'Aggiunto ai preferiti',
        action: SnackBarAction(
          label: 'Annulla',
          onPressed: () =>
              unawaited(_handleUndo(context, content, wasFavourite, viewModel)),
        ),
        replaceCurrent: true,
      );
    }
  }

  Future<void> _handleUndo(
    BuildContext context,
    ContentBase content,
    bool previousState,
    FavouriteViewModel viewModel,
  ) async {
    final result = await viewModel.setFavourite(content, save: previousState);
    if (result.isError && context.mounted) {
      showSnackBarGenericError(context: context);
    }
  }
}

/// A focus ring inside [shape], above the state layers.
///
/// A stand-in until `material_ui` has its own, which should then replace it:
/// https://github.com/flutter/flutter/issues/198090
class _FocusRing extends StatefulWidget {
  const _FocusRing({
    required this.shape,
    required this.strokes,
    required this.child,
  });

  final OutlinedBorder shape;

  /// In painting order.
  final List<BorderSide> strokes;
  final Widget child;

  @override
  State<_FocusRing> createState() => _FocusRingState();
}

class _FocusRingState extends State<_FocusRing> {
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addHighlightModeListener(_handleModeChange);
  }

  @override
  void dispose() {
    FocusManager.instance.removeHighlightModeListener(_handleModeChange);
    super.dispose();
  }

  // The button keeps its focus, so nothing else rebuilds it.
  void _handleModeChange(FocusHighlightMode _) => setState(() {});

  @override
  Widget build(BuildContext context) {
    // Like the focus layer of the button, hidden while the user touches.
    if (FocusManager.instance.highlightMode == FocusHighlightMode.touch) {
      return widget.child;
    }
    return widget.strokes.fold(
      widget.child,
      // Follows the shape of the button, which Material animates like this.
      (child, stroke) => AnimatedContainer(
        duration: kThemeChangeDuration,
        curve: Curves.fastOutSlowIn,
        foregroundDecoration: ShapeDecoration(
          shape: widget.shape.copyWith(side: stroke),
        ),
        child: child,
      ),
    );
  }
}
