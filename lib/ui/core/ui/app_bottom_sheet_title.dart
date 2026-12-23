import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/core/ui/app_bottom_sheet_close_button.dart';
import 'package:moliseis/utils/extensions/extensions.dart';

class AppBottomSheetTitle extends StatelessWidget {
  const AppBottomSheetTitle({
    required this.title,
    this.tooltipMessage = 'Chiudi',
    this.icon = Symbols.close,
    this.onClose,
    super.key,
  });

  final String title;
  final String tooltipMessage;
  final IconData? icon;
  final void Function()? onClose;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    spacing: 8,
    children: <Widget>[
      Expanded(child: Text(title, style: context.textTheme.bodyLarge)),
      if (icon != null)
        AppBottomSheetCloseButton(
          tooltipMessage: tooltipMessage,
          icon: icon,
          onClose: onClose,
        ),
    ],
  );
}
