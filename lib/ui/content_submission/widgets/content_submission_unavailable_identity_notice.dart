import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// Explains that the draft's bound identity is gone and offers the explicit
/// discard that starts a new suggestion.
class ContentSubmissionUnavailableIdentityNotice extends StatelessWidget {
  const ContentSubmissionUnavailableIdentityNotice({
    required this.onDiscard,
    required this.discardFailed,
    super.key,
  });

  /// Discards this draft and starts a new suggestion.
  final VoidCallback onDiscard;

  /// Whether the last discard attempt failed and kept the draft.
  final bool discardFailed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Card.outlined(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Text(
                'Questo suggerimento non può più essere inviato',
                style: textTheme.titleSmall,
              ),
              const Text(
                'La sessione con cui è stato avviato non è più disponibile su '
                'questo dispositivo. Un invio precedente potrebbe essere già '
                'arrivato a Molise Is. Puoi scartarlo e iniziare un nuovo '
                'suggerimento.',
              ),
              if (discardFailed)
                Text(
                  'Non è stato possibile scartare il suggerimento. Riprova.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.error,
                  ),
                ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: onDiscard,
                  icon: const Icon(Symbols.delete),
                  label: const Text('Scarta e inizia un nuovo suggerimento'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
