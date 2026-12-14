import 'package:flutter/material.dart';

import '../../../shared/widgets/clay/clay_button.dart';

Future<bool> confirmRestore(
  BuildContext context, {
  required String title,
  required bool episode,
}) async {
  return await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          scrollable: true,
          title: Text(
            episode ? 'Restaurer cet épisode ?' : 'Restaurer cette fiche ?',
          ),
          content: Text(
            'Les textes et ${episode ? 'la vignette' : 'les images'} personnalisés de « $title » seront supprimés. Votre progression sera conservée.',
          ),
          actions: [
            ClayButton(
              label: 'Annuler',
              variant: ClayVariant.ghost,
              onPressed: () => Navigator.pop(dialog, false),
            ),
            ClayButton(
              label: 'Restaurer',
              variant: ClayVariant.danger,
              wrapLabel: true,
              onPressed: () => Navigator.pop(dialog, true),
            ),
          ],
        ),
      ) ??
      false;
}
