import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/config/dependencies.dart';
import 'package:moliseis/utils/extensions/extensions.dart';
import 'package:moliseis/utils/logging/logging.dart';
import 'package:provider/provider.dart';

/// The severity of a snack bar, which drives its background, foreground and
/// action foreground (if not provided in the call site) colors as well as the
/// leading icon shown by [showSnackBar].
///
/// - [info]: neutral informational feedback.
/// - [warning]: alerts the user that an action needs attention.
/// - [error]: signals a failed operation.
enum SnackBarType { info, warning, error }

/// The duration of a snack bar.
///
/// * [extrashort] - 1000ms.
/// * [short] - 1500ms.
/// * [medium] - 3000ms, matches current SnackBar standard duration.
/// * [long] - 5000ms.
enum SnackBarDuration { extrashort, short, medium, long }

/// Shows the standard generic error snack bar, reusing the same localized
/// message across the app.
///
/// Convenience wrapper around [showSnackBar] for failures whose specific
/// cause should not be shown to the user; the message is a fixed Italian
/// string ("Si è verificato un errore, riprova più tardi").
void showSnackBarGenericError({required BuildContext context}) => showSnackBar(
  context: context,
  textContent: 'Si è verificato un errore, riprova più tardi',
  type: SnackBarType.error,
);

/// Removes the current and queued snack bars from the app-wide messenger.
///
/// This intentionally applies a global latest-feedback policy. Call it only
/// when newer feedback must revoke a previously actionable message.
void clearAppSnackBars() {
  $scaffoldMessengerKey.currentState
    ?..clearSnackBars()
    ..removeCurrentSnackBar();
}

/// Shows a floating Material 3 snack bar through the nearest messenger.
///
/// Public screens resolve the app-wide messenger, so feedback works without a
/// `Scaffold` ancestor. A private presentation that provides its own
/// messenger keeps its feedback, which retires with that presentation.
///
/// The snack bar text is [textContent] and its severity is [type], which
/// drives the background, foreground, and leading icon. When [replaceCurrent]
/// is true, current and queued feedback of that messenger is removed first.
/// If no messenger is available, or an ordinary exception prevents display,
/// the failure is logged through the injected [Logger]. Flutter contract
/// errors and assertions remain visible.
void showSnackBar({
  required BuildContext context,
  required String textContent,
  SnackBarType type = SnackBarType.info,
  SnackBarAction? action,
  SnackBarDuration duration = SnackBarDuration.medium,
  bool replaceCurrent = false,
}) {
  final messenger =
      (context.mounted ? ScaffoldMessenger.maybeOf(context) : null) ??
      $scaffoldMessengerKey.currentState;

  if (messenger == null) {
    context.read<Logger?>()?.log(
      const SnackBarShowFailed(reason: 'The global ScaffoldMessenger is null'),
    );

    return;
  }

  try {
    if (replaceCurrent) {
      messenger
        ..clearSnackBars()
        ..removeCurrentSnackBar();
    }
    messenger.showSnackBar(
      _buildSnackBar(
        context,
        textContent,
        type,
        action,
        _snackBarDurationEnumToDuration(duration),
      ),
    );
  } on Exception catch (exception, stackTrace) {
    context.read<Logger?>()?.log(
      const SnackBarShowFailed(),
      error: exception,
      stackTrace: stackTrace,
    );
  }
}

Duration _snackBarDurationEnumToDuration(SnackBarDuration duration) =>
    switch (duration) {
      SnackBarDuration.extrashort => const Duration(milliseconds: 1000),
      SnackBarDuration.short => const Duration(milliseconds: 1500),
      SnackBarDuration.medium => const Duration(milliseconds: 3000),
      SnackBarDuration.long => const Duration(milliseconds: 5000),
    };

SnackBar _buildSnackBar(
  BuildContext context,
  String textContent,
  SnackBarType type,
  SnackBarAction? action,
  Duration duration, {
  bool persist = false,
  bool showCloseIcon = false,
}) {
  const contentMaxLines = 2;
  const horizontalMargin = 24.0;
  const contentSpacing = 8.0;
  const leadingIconSize = 20.0;
  const fullWidthTextLength = 40;

  final appColors = context.appColors;

  final background = switch (type) {
    SnackBarType.info => appColors.infoSnackBar.background,
    SnackBarType.warning => appColors.warningSnackBar.background,
    SnackBarType.error => appColors.errorSnackBar.background,
  };

  final foreground = switch (type) {
    SnackBarType.info => appColors.infoSnackBar.foreground,
    SnackBarType.warning => appColors.warningSnackBar.foreground,
    SnackBarType.error => appColors.errorSnackBar.foreground,
  };

  final actionForeground = switch (type) {
    SnackBarType.info => appColors.infoSnackBar.actionForeground,
    SnackBarType.warning => appColors.warningSnackBar.actionForeground,
    SnackBarType.error => appColors.errorSnackBar.actionForeground,
  };

  final icon = switch (type) {
    SnackBarType.info => Symbols.info,
    SnackBarType.warning => Symbols.warning,
    SnackBarType.error => Symbols.error,
  };

  /// Rebuilds the call-site action with a per-type `textColor` so its label
  /// reads as a tappable text button on this snack bar's container background.
  ///
  /// Call sites pass only `label` and `onPressed`, leaving
  /// [SnackBarAction.textColor] null. The null resolves to the M3 default —
  /// [ColorScheme.inversePrimary] (see `_SnackbarDefaultsM3`) — which is
  /// tuned for the dark default background; this app's info, warning, and
  /// error backgrounds are light containers, so the default label washes out.
  ///
  /// A single [SnackBarThemeData.actionTextColor] cannot fix this, because the
  /// three backgrounds differ in hue. Instead `actionForeground` holds an
  /// intermediate tone of the *same* per-type seed palette (tone 40 in light,
  /// tone 80 in dark), mirroring how [ColorScheme.inversePrimary] relates to
  /// [ColorScheme.inverseSurface]. It is deliberately distinct from the body
  /// `foreground`, giving the label a tinted-button affordance rather than
  /// looking like plain text.
  ///
  /// `disabledTextColor` receives the same per-type treatment, since the M3
  /// default does not visually distinguish the disabled action.
  /// `backgroundColor` and `disabledBackgroundColor` pass through untouched
  /// so the action stays a transparent text button.
  final recoloredAction = action == null
      ? null
      : SnackBarAction(
          textColor: action.textColor ?? actionForeground,
          disabledTextColor: action.disabledTextColor ?? actionForeground,
          backgroundColor: action.backgroundColor,
          disabledBackgroundColor: action.disabledBackgroundColor,
          label: action.label,
          onPressed: action.onPressed,
        );

  return SnackBar(
    content: Builder(
      builder: (context) {
        final contentStyle = context.textTheme.bodyMedium!.copyWith(
          color: foreground,
        );
        // Match Text's effective accessibility style without changing the role.
        final measuredStyle = contentStyle.copyWith(
          fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
          height: MediaQuery.maybeLineHeightScaleFactorOverrideOf(context),
          letterSpacing: MediaQuery.maybeLetterSpacingOverrideOf(context),
          wordSpacing: MediaQuery.maybeWordSpacingOverrideOf(context),
        );
        final locale = Localizations.maybeLocaleOf(context);
        final width = MediaQuery.sizeOf(context).width;
        final textSpan = TextSpan(text: textContent, style: measuredStyle);
        final availableWidth =
            width - (horizontalMargin * 2) - (showCloseIcon ? 48 : 0);
        final snackBarContentWidth = availableWidth > 1 ? availableWidth : 1.0;

        final textPainter = TextPainter(
          text: textSpan,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: locale,
          maxLines: contentMaxLines,
        )..layout(maxWidth: snackBarContentWidth);

        final contentLinesSpan = textPainter.computeLineMetrics().length;
        textPainter.dispose();

        // Keep long feedback readable below the leading icon. TextPainter may
        // run before the app font has loaded, so the character threshold keeps
        // this conservative.
        final usesFullWidthText =
            contentLinesSpan > 1 || textContent.length > fullWidthTextLength;

        final leadingIcon = Icon(
          icon,
          color: foreground,
          size: leadingIconSize,
        );

        final contentText = Text(
          textContent,
          style: contentStyle,
          locale: locale,
          maxLines: contentMaxLines,
          overflow: TextOverflow.ellipsis,
        );

        final row = Row(
          spacing: contentSpacing,
          children: [
            leadingIcon,
            Expanded(child: contentText),
            if (!usesFullWidthText && contentLinesSpan == 1) ?recoloredAction,
          ],
        );

        return !usesFullWidthText
            ? row
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: contentSpacing,
                children: [
                  row,
                  if (recoloredAction != null)
                    Align(
                      alignment: AlignmentGeometry.bottomEnd,
                      child: recoloredAction,
                    ),
                ],
              );
      },
    ),
    backgroundColor: background,
    elevation: 3,
    margin: const EdgeInsetsDirectional.symmetric(
      horizontal: horizontalMargin,
      vertical: 16,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: context.appShapes.circular.cornerMedium,
    ),
    behavior: SnackBarBehavior.floating,
    duration: duration,
    persist: persist,
    showCloseIcon: showCloseIcon,
    closeIconColor: foreground,
  );
}
