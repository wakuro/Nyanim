part of 'library_screen.dart';

/// La page porte l’écriture : le flux Drift peut remplacer la découverte
/// par la grille (ou retirer un favori) avant même la réception du résultat.
class _LibraryActions {
  final _pending = <String>{};

  Future<void> write(WidgetRef ref, String id, {required bool add}) async {
    final context = ref.context;
    final session = ref.read(accountSessionProvider);
    bool active() =>
        context.mounted &&
        session?.isClosed != true &&
        session == ref.read(accountSessionProvider);
    if (!active() || !_pending.add(id)) return;
    try {
      final submit = ref.read(
        add ? addToLibraryProvider : toggleFavoriteProvider,
      );
      final result = await submit(id);
      if (!context.mounted || !active()) return;
      final messenger = ScaffoldMessenger.of(context);
      if (result.errorOrNull case final failure?) {
        messenger.showSnackBar(SnackBar(content: Text(failure.message)));
        return;
      }
      if (!add) return;
      final undo = result.valueOrNull?.undo;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('Ajouté à « À voir ».'),
            duration: const Duration(seconds: 5),
            persist: false,
            action: undo == null
                ? null
                : SnackBarAction(
                    label: 'Annuler',
                    textColor: Theme.of(context).colorScheme.primary,
                    onPressed: () async {
                      // Le reçu vérifie lui-même la session et la progression.
                      // Le Scaffold peut survivre au départ de la bibliothèque.
                      if (session?.isClosed == true) return;
                      final failure = (await undo()).errorOrNull;
                      if (failure != null &&
                          session?.isClosed != true &&
                          messenger.mounted) {
                        messenger.showSnackBar(
                          SnackBar(content: Text(failure.message)),
                        );
                      }
                    },
                  ),
          ),
        );
    } finally {
      _pending.remove(id);
    }
  }
}

void _clearFilters(WidgetRef ref) {
  ref.read(libraryKindProvider.notifier).state = LibraryKind.all;
  ref.read(libraryFilterProvider.notifier).state = null;
  ref.read(librarySearchProvider.notifier).state = '';
}
