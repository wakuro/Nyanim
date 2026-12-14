import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/local/local_torrent_engine.dart';
import '../../data/sources/plugins.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_field.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';

class SourcesScreen extends ConsumerWidget {
  const SourcesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final compact = MediaQuery.sizeOf(context).width < 600;
    final gutter = compact ? Space.md : Space.xl;
    return AmbientBackdrop(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          gutter,
          AppShell.topInset + Space.lg,
          gutter,
          Space.xxxl,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 840),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: ClayButton(
                    label: 'Paramètres',
                    icon: Icons.arrow_back_rounded,
                    variant: ClayVariant.ghost,
                    dense: true,
                    wrapLabel: true,
                    onPressed: () => context.canPop()
                        ? context.pop()
                        : context.go('/settings'),
                  ),
                ),
                const SizedBox(height: Space.md),
                Semantics(
                  header: true,
                  child: Text(
                    'Sources et extensions',
                    style: compact ? text.headlineSmall : text.displaySmall,
                  ),
                ),
                const SizedBox(height: Space.xs),
                Text(
                  'Les sources actives sont consultées par ordre de priorité. Les adresses et les connexions restent sur cet appareil.',
                  style: text.bodyMedium,
                ),
                const SizedBox(height: Space.lg),
                ref
                    .watch(sourcePluginsProvider)
                    .when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator()),
                      error: (_, _) => ClayButton(
                        label: 'Chargement impossible. Réessayer',
                        icon: Icons.refresh_rounded,
                        wrapLabel: true,
                        onPressed: () => ref.invalidate(sourcePluginsProvider),
                      ),
                      data: (plugins) => _SourceList(plugins),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SourceList extends ConsumerStatefulWidget {
  const _SourceList(this.plugins);
  final List<SourcePlugin> plugins;

  @override
  ConsumerState<_SourceList> createState() => _SourceListState();
}

class _SourceListState extends ConsumerState<_SourceList> {
  bool _busy = false;

  Future<void> _run(Future<void> Function(PluginStore) action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action(ref.read(pluginStoreProvider));
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Impossible de modifier les sources. Réessayez.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _move(SourcePlugin plugin, int delta) => _run(
    (store) => store.db.transaction(() async {
      // Deux appareils peuvent avoir donné la même priorité à deux sources.
      final items = (await store.all()).where((p) => !p.deleted).toList();
      final from = items.indexWhere((p) => p.id == plugin.id);
      final to = from + delta;
      if (from < 0 || to < 0 || to >= items.length) return;
      items.insert(to, items.removeAt(from));
      for (final (index, item) in items.indexed) {
        if (item.priority != index) {
          await store.save(item.change(priority: index));
        }
      }
    }),
  );

  Future<void> _delete(SourcePlugin plugin) async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: Motion.dialog(context),
      builder: (context) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(Space.md),
        title: const Text('Supprimer cette source ?'),
        content: Text(
          plugin.isNyaa
              ? 'Vous pourrez réinstaller Nyaa à tout moment.'
              : 'La connexion à ${plugin.url ?? 'cette instance'} sera également supprimée de cet appareil.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              'Supprimer',
              style: TextStyle(color: context.palette.danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run((store) async {
      await ref.read(sourceAccountsProvider).clear(plugin);
      await store.save(plugin.change(deleted: true));
    });
  }

  Future<void> _edit([SourcePlugin? plugin]) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    animationStyle: Motion.dialog(context),
    builder: (_) => _SourceEditor(plugin: plugin),
  );

  @override
  Widget build(BuildContext context) {
    final items = widget.plugins.where((p) => !p.deleted).toList();
    final removed = widget.plugins
        .where((p) => p.isNyaa && p.deleted)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: Space.sm,
          runSpacing: Space.sm,
          children: [
            ClayButton(
              label: 'Ajouter une source',
              icon: Icons.add_rounded,
              variant: ClayVariant.primary,
              wrapLabel: true,
              onPressed: _busy ? null : () => _edit(),
            ),
            if (removed != null)
              ClayButton(
                label: 'Réinstaller Nyaa',
                icon: Icons.restore_rounded,
                wrapLabel: true,
                onPressed: _busy
                    ? null
                    : () => _run(
                        (store) => store.save(
                          removed.change(
                            enabled: true,
                            deleted: false,
                            priority: _nextPriority(items),
                          ),
                        ),
                      ),
              ),
          ],
        ),
        const SizedBox(height: Space.lg),
        if (!items.any((p) => p.active))
          const Padding(
            padding: EdgeInsets.only(bottom: Space.md),
            child: Text(
              'Aucune source active. Ajoutez ou activez une source pour trouver des épisodes.',
            ),
          ),
        for (final (index, plugin) in items.indexed)
          Padding(
            key: ValueKey(plugin.id),
            padding: const EdgeInsets.only(bottom: Space.md),
            child: _card(context, plugin, index, items.length),
          ),
      ],
    );
  }

  Widget _card(
    BuildContext context,
    SourcePlugin plugin,
    int index,
    int count,
  ) {
    final theme = Theme.of(context);
    final title = plugin.isNyaa ? 'Nyaa.si' : 'API Nyanim';
    final status = !plugin.ready
        ? 'À configurer'
        : plugin.enabled
        ? 'Activée'
        : 'Désactivée';
    return ClaySurface(
      padding: const EdgeInsets.all(Space.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Priorité ${index + 1}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    Text(title, style: theme.textTheme.titleLarge),
                  ],
                ),
              ),
              Semantics(
                label: 'Activer ${plugin.url ?? title}',
                child: Switch(
                  value: plugin.enabled,
                  onChanged: _busy
                      ? null
                      : (enabled) => _run(
                          (store) =>
                              store.save(plugin.change(enabled: enabled)),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: Space.xs),
          Wrap(
            spacing: Space.md,
            children: [
              Text(status, style: theme.textTheme.labelLarge),
              if (plugin.url != null)
                FutureBuilder<bool>(
                  future: ref.watch(sourceAccountsProvider).connected(plugin),
                  builder: (_, state) => Text(
                    state.hasError
                        ? 'Connexion inconnue'
                        : state.data == true
                        ? 'Connecté'
                        : 'Sans connexion',
                    style: theme.textTheme.labelLarge,
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.xs),
          if (plugin.isNyaa) ...[
            const Text('Source intégrée · suit vos préférences de lecture'),
            Text(
              LocalTorrentEngine.supported
                  ? 'Recherche de torrents par épisode. Lecture locale disponible sur cet appareil.'
                  : 'Lecture locale indisponible sur cet appareil (macOS et Windows uniquement). Pour lire un épisode, utilisez une API Nyanim compatible.',
              style: theme.textTheme.bodySmall,
            ),
          ] else ...[
            Text(plugin.url ?? 'Indiquez l’adresse HTTPS de cette instance.'),
            Text(
              'Catalogue, recherche, épisodes et lecture sur mobile ou ordinateur, selon les accès accordés par le serveur.',
              style: theme.textTheme.bodySmall,
            ),
          ],
          const Divider(height: Space.lg),
          Wrap(
            spacing: Space.xs,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!plugin.isNyaa)
                ClayButton(
                  label: 'Configurer',
                  icon: Icons.tune_rounded,
                  dense: true,
                  wrapLabel: true,
                  onPressed: _busy ? null : () => _edit(plugin),
                ),
              IconButton(
                tooltip: 'Remonter',
                onPressed: _busy || index == 0 ? null : () => _move(plugin, -1),
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
              IconButton(
                tooltip: 'Descendre',
                onPressed: _busy || index == count - 1
                    ? null
                    : () => _move(plugin, 1),
                icon: const Icon(Icons.arrow_downward_rounded),
              ),
              IconButton(
                tooltip: 'Supprimer',
                color: context.palette.danger,
                onPressed: _busy ? null : () => _delete(plugin),
                icon: const Icon(Icons.delete_outline_rounded),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

int _nextPriority(List<SourcePlugin> plugins) =>
    (plugins.where((p) => !p.deleted).lastOrNull?.priority ?? -1) + 1;

// Vérifier le texte brut avant que Uri ne normalise les chemins et caractères.
String _address(String input) {
  final raw = input.trim();
  if (!RegExp(
    r'^https://(?:[a-z0-9._-]+|\[[0-9a-f:.]+\])(?::\d{1,5})?/?$',
    caseSensitive: false,
  ).hasMatch(raw)) {
    throw const FormatException(
      'Indiquez une adresse HTTPS sans chemin ni identifiants.',
    );
  }
  final origin = apiOrigin(raw);
  final port = Uri.parse(origin).port;
  if (port < 1 || port > 65535) throw const FormatException('Port incorrect.');
  return origin;
}

SourcePlugin _install(String input, List<SourcePlugin> plugins) {
  final priority = _nextPriority(plugins);
  if (!input.startsWith('{')) {
    return SourcePlugin.api(_address(input)).change(priority: priority);
  }

  const invalid = FormatException(
    'Manifeste invalide. Indiquez uniquement kind et url pour une API Nyanim.',
  );
  final keys = <String>{};
  final Object? manifest;
  try {
    manifest = jsonDecode(
      input,
      reviver: (key, value) {
        if (key != null &&
            (key is! String || !keys.add(key) || value is! String)) {
          throw invalid;
        }
        return value;
      },
    );
  } on FormatException {
    throw invalid;
  }
  if (manifest is! Map || manifest.length != 2) throw invalid;
  return switch (manifest) {
    {'kind': 'api', 'url': String url} => SourcePlugin.api(
      _address(url),
    ).change(priority: priority),
    _ => throw invalid,
  };
}

class _SourceEditor extends ConsumerStatefulWidget {
  const _SourceEditor({required this.plugin});
  final SourcePlugin? plugin;

  @override
  ConsumerState<_SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends ConsumerState<_SourceEditor> {
  late final _input = TextEditingController(text: widget.plugin?.url);
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _input.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final store = ref.read(pluginStoreProvider);
    final accounts = ref.read(sourceAccountsProvider);
    final old = widget.plugin;
    final input = _input.text.trim();
    final email = _email.text.trim();
    final password = _password.text;
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final SourcePlugin next;
      try {
        next = old == null
            ? _install(input, await store.all())
            : old.change(url: _address(input));
        if (email.isEmpty != password.isEmpty) {
          throw const FormatException(
            'Renseignez l’e-mail et le mot de passe, ou laissez les deux champs vides.',
          );
        }
      } on FormatException catch (error) {
        _error = error.message;
        return;
      }
      if (email.isNotEmpty) await accounts.login(next, email, password);
      try {
        if (old != null) {
          await store.configure(next);
        } else {
          await store.save(next);
        }
      } catch (_) {
        if (email.isNotEmpty && old?.url != next.url) {
          await accounts.clear(next);
        }
        rethrow;
      }
      if (old != null && old.url != null && old.url != next.url) {
        await accounts.clear(old);
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      _error =
          'Enregistrement impossible. Vérifiez le serveur et vos identifiants.';
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final adding = widget.plugin == null;
    final text = Theme.of(context).textTheme;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        insetPadding: const EdgeInsets.all(Space.md),
        scrollable: true,
        title: Text(adding ? 'Ajouter une source' : 'Configurer l’API Nyanim'),
        content: SizedBox(
          width: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClayTextField(
                label: adding
                    ? 'Lien HTTPS ou manifeste JSON'
                    : 'Adresse HTTPS',
                controller: _input,
                hintText: 'https://api.exemple.fr',
                maxLines: adding ? 3 : 1,
                keyboardType: adding
                    ? TextInputType.multiline
                    : TextInputType.url,
                autocorrect: false,
                enableSuggestions: false,
              ),
              const SizedBox(height: Space.sm),
              if (adding)
                Text(
                  'API Nyanim : adresse du serveur sans chemin ou manifeste JSON contenant kind et url.',
                  style: text.bodySmall,
                ),
              const SizedBox(height: Space.md),
              Text('Connexion facultative à l’API', style: text.titleSmall),
              Text(
                'Utilisez les identifiants du serveur, indépendants de votre profil Nyanim.',
                style: text.bodySmall,
              ),
              const SizedBox(height: Space.sm),
              ClayTextField(
                controller: _email,
                label: 'E-mail',
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                autocorrect: false,
              ),
              const SizedBox(height: Space.sm),
              ClayTextField(
                controller: _password,
                label: 'Mot de passe',
                obscureText: true,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _save(),
              ),
              if (_error != null) ...[
                const SizedBox(height: Space.sm),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error!,
                    style: text.bodyMedium?.copyWith(
                      color: context.palette.danger,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Enregistrement…' : 'Enregistrer'),
          ),
        ],
      ),
    );
  }
}
