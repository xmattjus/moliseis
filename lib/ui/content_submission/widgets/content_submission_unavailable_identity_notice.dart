import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

/// Explains that the draft's bound identity is not current, which may be
/// temporary for a staff session, and offers the explicit discard that starts
/// a new suggestion.
class ContentSubmissionUnavailableIdentityNotice extends StatelessWidget {
  const ContentSubmissionUnavailableIdentityNotice({
    required this.onDiscard,
    super.key,
  });

  /// Discards this draft and starts a new suggestion.
  final VoidCallback onDiscard;

  @override
  Widget build(BuildContext context) {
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
                'La sessione originale non è disponibile',
                style: textTheme.titleSmall,
              ),
              const Text(
                'Per inviare questo suggerimento è necessaria la sessione con '
                'cui è stato avviato. Un invio precedente potrebbe essere già '
                'arrivato a Molise Is. Puoi scartarlo e iniziare un nuovo '
                'suggerimento.',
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
