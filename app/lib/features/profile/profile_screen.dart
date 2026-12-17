import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/sources/import_guest.dart';
import '../../domain/entities/anime.dart';
import '../../domain/entities/continue_watching.dart';
import '../../domain/entities/user.dart';
import '../../domain/entities/user_anime_state.dart';
import '../../shared/widgets/app_shell.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/clay/clay_tappable.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../../shared/widgets/nyanim_state.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import '../home/home_controller.dart';
import '../library/library_screen.dart';
import '../settings/playback_cache.dart';
import '../settings/playback_settings_dialog.dart';
import '../sync/sync_indicator.dart';
import '../sync/sync_status.dart';
import 'profile_history.dart';

part 'profile_phone.dart';

/// La page de compte : qui l'on est, et ce qu'on a regardé.
///
/// Elle et la bibliothèque étaient le même écran. Les fusionner évitait un
/// clic, et coûtait plus cher : la bibliothèque est un outil — on y filtre,
/// on y cherche, on y trie — quand le profil est un bilan, qu'on regarde
/// sans rien manipuler. Deux usages, deux rythmes, deux écrans.
///
/// Tout ce qui est affiché ici est **compté**, jamais estimé. Un profil dont
/// les chiffres sont approximatifs ne se regarde qu'une fois.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final guest = ref.watch(localOnlyProvider);
    final config = ref.watch(appConfigProvider);
    final compte = guest ? null : ref.watch(currentUserProvider);
    final pseudo = compte == null
        ? 'Invité'
        : compte.hasError
        ? 'indisponible'
        : compte.valueOrNull == null
        ? 'votre compte'
        : userHandle(compte.valueOrNull);
    final bibliotheque = ref.watch(libraryProvider);
    final cartes = ref.watch(libraryCardsProvider);
    final activite = ref.watch(continueWatchingProvider);
    final etats = (bibliotheque.valueOrNull ?? const [])
        .where((s) => !s.isDeleted)
        .toList();
    final index = cartes.valueOrNull ?? const <String, AnimeCard>{};
    final reprises = activite.valueOrNull ?? const [];

    final episodes = etats.fold<int>(0, (n, s) => n + s.episodesWatched);
    final secondes = etats.fold<int>(0, (n, s) => n + s.totalWatchTimeSeconds);
    final known = etats.map((s) => index[s.animeId]).nonNulls;
    final films = known.where((card) => card.isMovie).length;
    final series = known.length - films;
    final shortcuts = _Raccourcis(
      series: series,
      films: films,
      favoris: etats.where((s) => s.isFavorite).length,
      aVoir: etats.where((s) => s.status == WatchStatus.planToWatch).length,
    );
    final genres = _Genres(compte: _comptageGenres(etats, index));
    final accountError = compte?.hasError == true
        ? NyanimState(
            title: 'Compte indisponible',
            message: 'Vos informations de compte ne sont pas accessibles.',
            action: 'Réessayer',
            onAction: () => ref.invalidate(currentUserProvider),
            compact: true,
          )
        : null;
    final libraryError = bibliotheque.hasError
        ? NyanimState(
            title: 'Bibliothèque indisponible',
            message: 'Le classement local n’a pas pu être lu.',
            action: 'Réessayer',
            onAction: () => ref.invalidate(libraryProvider),
            compact: true,
          )
        : null;
    final catalogError = cartes.hasError
        ? NyanimState(
            title: 'Catalogue indisponible',
            message:
                'Les catégories de votre bibliothèque ne sont pas accessibles.',
            action: 'Réessayer',
            onAction: () => ref.invalidate(libraryCardsProvider),
            compact: true,
          )
        : null;
    if (AppShell.isPhone(context)) {
      final recent = [...etats]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      final last = reprises.firstOrNull;
      final decor = [
        index[last?.animeId]?.bannerImageUrl,
        last?.bannerImageUrl,
        for (final state in recent) index[state.animeId]?.bannerImageUrl,
        last?.thumbnailUrl,
        for (final state in recent) index[state.animeId]?.coverImageUrl,
      ].whereType<String>().where((s) => s.trim().isNotEmpty).firstOrNull;
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PhoneIdentity(
              guest: guest,
              pseudo: compte?.isLoading == true ? '…' : pseudo,
              avatar: compte?.valueOrNull?['avatar_url'] as String?,
              decor: decor,
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, Space.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ?accountError,
                  ?libraryError,
                  if (bibliotheque.isLoading)
                    const Center(child: CircularProgressIndicator())
                  else if (!bibliotheque.hasError)
                    _PhoneStats(
                      titles: etats.length,
                      episodes: episodes,
                      time: _Statistiques._duree(secondes),
                    ),
                  const SizedBox(height: Space.md),
                  if (guest)
                    const _GuestActions()
                  else if (!config.demo)
                    const _AccountActions(),
                  const ProfileActivity(),
                  const _ProfileLinks(),
                  const SizedBox(height: Space.md),
                  if (!bibliotheque.hasError &&
                      !bibliotheque.isLoading &&
                      etats.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(bottom: Space.sm),
                      child: Text('Votre bibliothèque est vide.'),
                    ),
                  ClayButton(
                    label: 'Ma bibliothèque',
                    wrapLabel: true,
                    icon: Icons.local_library_outlined,
                    expand: true,
                    onPressed: () => AppShell.navigate(context, '/library'),
                  ),
                  const SizedBox(height: Space.md),
                  ?catalogError,
                  if (bibliotheque.hasValue &&
                      cartes.hasValue &&
                      !bibliotheque.hasError &&
                      !cartes.hasError) ...[
                    shortcuts,
                    const SizedBox(height: Space.md),
                    genres,
                  ],
                ],
              ),
            ),
          ],
        ),
      );
    }
    final gutter = MediaQuery.sizeOf(context).width < 700
        ? Space.md
        : Space.gutter;

    return AmbientBackdrop(
      tone: p.brand,
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              gutter,
              AppShell.topInset + Space.lg,
              gutter,
              Space.xxxl,
            ),
            sliver: SliverList.list(
              children: [
                _Fil(label: guest ? 'Profil local' : '@$pseudo'),
                ?accountError,
                ?libraryError,
                if (bibliotheque.isLoading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: Space.lg),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                const SizedBox(height: Space.lg),
                // Deux blocs côte à côte tant que la fenêtre le permet, et
                // empilés sinon : l'identité au-dessus du bilan, jamais
                // l'inverse — on lit d'abord de qui il s'agit.
                LayoutBuilder(
                  builder: (context, c) {
                    final carte = _Identite(
                      pseudo: pseudo,
                      stacked: c.maxWidth < 980,
                      loading: compte?.isLoading ?? false,
                      guest: guest,
                      demo: config.demo,
                      serverConfigured: config.hasAccountServer,
                      couvertures: _couvertures(etats, index),
                      titres: etats.length,
                      favoris: etats.where((s) => s.isFavorite).length,
                    );
                    final stats = _Statistiques(
                      episodes: episodes,
                      secondes: secondes,
                      titres: etats.length,
                      libraryError:
                          bibliotheque.hasError || bibliotheque.isLoading,
                      termines: etats
                          .where((s) => s.status == WatchStatus.completed)
                          .length,
                    );
                    if (c.maxWidth < 980) {
                      return Column(
                        children: [
                          carte,
                          const SizedBox(height: Space.md),
                          stats,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: carte),
                        const SizedBox(width: Space.md),
                        Expanded(child: stats),
                      ],
                    );
                  },
                ),
                const SizedBox(height: Space.md),
                catalogError ?? shortcuts,
                const SizedBox(height: Space.md),
                LayoutBuilder(
                  builder: (context, c) {
                    final activiteWidget = _Activite(
                      items: reprises,
                      hasError: activite.hasError,
                      onRetry: () => ref.invalidate(continueWatchingProvider),
                    );
                    if (c.maxWidth < 980) {
                      return Column(
                        children: [
                          genres,
                          const SizedBox(height: Space.md),
                          activiteWidget,
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: genres),
                        const SizedBox(width: Space.md),
                        Expanded(flex: 2, child: activiteWidget),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Les affiches qui composent le bandeau : les plus récemment touchées.
  static List<String> _couvertures(
    List<UserAnimeState> etats,
    Map<String, AnimeCard> index,
  ) {
    final tries = [...etats]
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return [
      for (final s in tries)
        if (index[s.animeId]?.coverImageUrl case final url?) url,
    ].take(7).toList();
  }

  static List<MapEntry<String, int>> _comptageGenres(
    List<UserAnimeState> etats,
    Map<String, AnimeCard> index,
  ) {
    final compte = <String, int>{};
    for (final s in etats) {
      for (final g in index[s.animeId]?.genres ?? const <String>[]) {
        compte[g] = (compte[g] ?? 0) + 1;
      }
    }
    final entrees = compte.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entrees.take(6).toList();
  }
}

class _Fil extends StatelessWidget {
  const _Fil({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.bodyMedium;

    return Wrap(
      spacing: Space.xs,
      runSpacing: Space.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        TextButton(
          onPressed: () => context.go('/home'),
          child: Text('Accueil', style: style?.copyWith(color: p.textMid)),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Space.xs),
          child: Icon(Icons.chevron_right_rounded, size: 16, color: p.textLow),
        ),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style?.copyWith(color: Theme.of(context).colorScheme.primary),
        ),
      ],
    );
  }
}

/// Le bloc d'identité : bandeau d'affiches, avatar, nom, comptes.
class _Identite extends StatelessWidget {
  const _Identite({
    required this.pseudo,
    required this.stacked,
    required this.loading,
    required this.guest,
    required this.demo,
    required this.serverConfigured,
    required this.couvertures,
    required this.titres,
    required this.favoris,
  });

  final String pseudo;
  final bool stacked;
  final bool loading;
  final bool guest;
  final bool demo;
  final bool serverConfigured;
  final List<String> couvertures;
  final int titres;
  final int favoris;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    return ClaySurface(
      depth: Depth.raised,
      color: p.surface.withValues(alpha: 0.55),
      borderRadius: Radii.rLg,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: guest && stacked
                ? 88
                : stacked
                ? 120
                : 190,
            child: _Bandeau(urls: couvertures),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // L'avatar chevauche le bandeau : c'est ce recouvrement qui
                // rattache la personne à ce qu'elle regarde, plutôt que de
                // poser deux blocs l'un sous l'autre.
                Transform.translate(
                  offset: const Offset(0, -46),
                  child: Container(
                    width: 92,
                    height: 92,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: p.surfaceHigh,
                      border: Border.all(color: p.canvas, width: 4),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      pseudo.substring(0, 1).toUpperCase(),
                      style: theme.textTheme.displaySmall?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: const Offset(0, -30),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (guest)
                        Text(
                          'Mode invité',
                          style: theme.textTheme.headlineSmall,
                        )
                      else
                        Text(
                          loading ? '…' : pseudo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.displaySmall,
                        ),
                      Text(
                        guest
                            ? 'Votre suivi et vos plugins sont enregistrés sur cet appareil, sans compte.'
                            : '@$pseudo',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: guest ? p.textMid : p.textLow,
                        ),
                      ),
                      const SizedBox(height: Space.lg),
                      Wrap(
                        spacing: Space.md,
                        runSpacing: Space.md,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          _Compte(
                            valeur: titres,
                            libelle: titres == 1
                                ? 'œuvre suivie'
                                : 'œuvres suivies',
                          ),
                          _Compte(
                            valeur: favoris,
                            libelle: favoris == 1 ? 'favori' : 'favoris',
                          ),
                          if (guest && !serverConfigured && !demo)
                            ClayButton(
                              label: 'Configurer la synchronisation',
                              icon: Icons.cloud_outlined,
                              wrapLabel: true,
                              onPressed: () => context.push('/auth/login'),
                            ),
                          if (guest && serverConfigured) ...[
                            ClayButton(
                              label: 'Se connecter',
                              icon: Icons.login_rounded,
                              variant: ClayVariant.primary,
                              wrapLabel: true,
                              onPressed: () => context.push('/auth/login'),
                            ),
                            ClayButton(
                              label: 'Créer un compte',
                              icon: Icons.person_add_outlined,
                              wrapLabel: true,
                              onPressed: () => context.push('/auth/register'),
                            ),
                          ],
                          ClayButton(
                            label: 'Mes goûts',
                            icon: Icons.favorite_border_rounded,
                            variant: guest && !serverConfigured
                                ? ClayVariant.primary
                                : ClayVariant.soft,
                            wrapLabel: true,
                            onPressed: () => context.go('/settings/taste'),
                          ),
                          if (guest)
                            ClayButton(
                              label: 'Paramètres',
                              icon: Icons.tune_rounded,
                              wrapLabel: true,
                              onPressed: () => context.go('/settings'),
                            )
                          else if (!demo)
                            const _AccountActions(),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountActions extends ConsumerStatefulWidget {
  const _AccountActions();

  @override
  ConsumerState<_AccountActions> createState() => _AccountActionsState();
}

class _AccountActionsState extends ConsumerState<_AccountActions> {
  bool _busy = false;

  Future<void> _import() async {
    if (_busy) return;
    final session = ref.read(accountSessionProvider);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Importer le profil local ?'),
        content: const Text(
          'Le suivi des œuvres et la sélection des plugins de l’invité seront fusionnés avec ce compte et synchronisés sur vos appareils. Le profil local sera conservé. Les adresses privées et les identifiants des sources restent sur cet appareil.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Importer'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        session == null ||
        session.isClosed ||
        session != ref.read(accountSessionProvider)) {
      return;
    }
    setState(() => _busy = true);
    var message = 'Suivi et plugins importés.';
    try {
      await importGuest(ref);
    } catch (_) {
      message = 'Import impossible. Réessayez dans un instant.';
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (session.isClosed || session != ref.read(accountSessionProvider)) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _logout() async {
    if (_busy) return;
    final session = ref.read(accountSessionProvider);
    final status = ref.read(syncStatusProvider).asData?.value;
    if (status?.pending != 0 && !await confirmPendingLogout(context, status)) {
      return;
    }
    if (!mounted ||
        session == null ||
        session.isClosed ||
        session != ref.read(accountSessionProvider)) {
      return;
    }
    setState(() => _busy = true);
    final result = await ref.read(authRepositoryProvider).logout();
    if (!mounted) return;
    if (result.isOk) {
      context.go('/home');
      return;
    }
    setState(() => _busy = false);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(result.errorOrNull!.message)));
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: Space.sm,
    runSpacing: Space.sm,
    children: [
      ClayButton(
        label: 'Importer le suivi et les plugins du profil local',
        icon: Icons.file_download_outlined,
        wrapLabel: true,
        onPressed: _busy ? null : _import,
      ),
      ClayButton(
        label: 'Se déconnecter',
        icon: Icons.logout_rounded,
        wrapLabel: true,
        variant: ClayVariant.ghost,
        onPressed: _busy ? null : _logout,
      ),
    ],
  );
}

/// Le bandeau : les affiches récentes, inclinées.
///
/// Vide, il ne montre pas un rectangle gris mais la teinte de la marque :
/// un compte neuf n'a pas à ressembler à un chargement raté.
class _Bandeau extends StatelessWidget {
  const _Bandeau({required this.urls});

  final List<String> urls;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [p.brandDeep, p.surface],
            ),
          ),
        ),
        if (urls.isNotEmpty)
          ClipRect(
            child: OverflowBox(
              maxWidth: double.infinity,
              alignment: Alignment.topCenter,
              child: Transform.rotate(
                angle: -0.12,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < urls.length; i++)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: SizedBox(
                          width: 96,
                          height: 144,
                          child: Transform.translate(
                            // Un décalage vertical alterné : sept affiches
                            // parfaitement alignées se lisent comme une
                            // planche de contact, pas comme une collection.
                            offset: Offset(0, (i.isEven ? -10 : 10).toDouble()),
                            child: ClipRRect(
                              borderRadius: Radii.rSm,
                              child: SmartImage(url: urls[i]),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        // Le voile : sans lui, l'avatar et le nom reposent sur des affiches
        // et deviennent illisibles dès qu'une image claire passe dessous.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                p.voidBg.withValues(alpha: 0.10),
                p.voidBg.withValues(alpha: 0.55),
                p.surface,
              ],
              stops: const [0.0, 0.55, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}

class _Compte extends StatelessWidget {
  const _Compte({required this.valeur, required this.libelle});

  final int valeur;
  final String libelle;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final compact = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$valeur', style: theme.textTheme.titleLarge),
              Text(
                libelle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(color: p.textLow),
              ),
            ],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$valeur', style: theme.textTheme.titleLarge),
              const SizedBox(width: 5),
              Text(
                libelle,
                style: theme.textTheme.bodyMedium?.copyWith(color: p.textLow),
              ),
            ],
          );
  }
}

/// Le bilan chiffré.
class _Statistiques extends StatelessWidget {
  const _Statistiques({
    required this.episodes,
    required this.secondes,
    required this.titres,
    required this.libraryError,
    required this.termines,
  });

  final int episodes;
  final int secondes;
  final int titres;
  final bool libraryError;
  final int termines;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return ClaySurface(
      depth: Depth.raised,
      color: p.surface.withValues(alpha: 0.55),
      borderRadius: Radii.rLg,
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: Space.md,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ClaySurface(
                width: 40,
                height: 40,
                depth: Depth.content,
                color: p.accent.withValues(alpha: 0.25),
                borderRadius: Radii.rSm,
                child: Icon(Icons.bar_chart_rounded, color: p.accentGlow),
              ),
              const SizedBox(width: Space.md),
              Text(
                'Statistiques',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ],
          ),
          const SizedBox(height: Space.lg),
          // Deux rangées de deux, et non une grille.
          //
          // La grille imposait un rapport de forme aux tuiles, puis vivait
          // dans un `Expanded` qui lui donnait la hauteur restante. Quand
          // cette hauteur ne suffisait pas au rapport demandé, la seconde
          // rangée passait sous le bord du bloc : les chiffres « Œuvres
          // suivies » et « Terminées » se lisaient coupés en deux.
          //
          // Les tuiles se dimensionnent maintenant sur leur contenu, et
          // c'est le bloc qui s'ajuste. Une valeur ne peut plus être
          // tronquée, quel que soit le texte qu'elle porte.
          _RangeeDeTuiles(
            gauche: _Tuile(
              titre: 'Épisodes vus',
              valeur: '$episodes',
              detail: _detailEpisodes(episodes),
            ),
            droite: _Tuile(
              titre: 'Temps passé',
              valeur: _duree(secondes),
              detail: secondes == 0 ? 'rien de compté' : _jours(secondes),
            ),
          ),
          const SizedBox(height: Space.sm),
          _RangeeDeTuiles(
            gauche: _Tuile(
              titre: 'Œuvres suivies',
              valeur: '$titres',
              detail: libraryError
                  ? null
                  : titres == 0
                  ? 'bibliothèque vide'
                  : null,
            ),
            droite: _Tuile(
              titre: 'Terminées',
              valeur: '$termines',
              detail: titres == 0
                  ? null
                  : '${(termines * 100 / titres).round()} % du suivi',
            ),
          ),
          // Pas de `Spacer` pour pousser le bouton en bas : côte à côte le
          // bloc a une hauteur bornée, mais empilé sur une fenêtre étroite
          // il n'en a aucune — et un `Spacer` dans une colonne sans borne
          // lève. Le bouton suit donc les tuiles, et c'est le bloc voisin
          // qui s'étire quand il est plus haut.
          const SizedBox(height: Space.md),
          SizedBox(
            width: double.infinity,
            child: ClayButton(
              label: 'Ma bibliothèque',
              wrapLabel: true,
              icon: Icons.arrow_forward_rounded,
              variant: ClayVariant.soft,
              expand: true,
              onPressed: () => context.go('/library'),
            ),
          ),
        ],
      ),
    );
  }

  static String _detailEpisodes(int n) =>
      n == 0 ? 'aucun épisode marqué' : 'sur ce profil';

  static String _duree(int secondes) {
    if (secondes < 60) return '0 min';
    final heures = secondes ~/ 3600;
    final minutes = (secondes % 3600) ~/ 60;
    if (heures == 0) return '$minutes min';
    return '$heures h ${minutes.toString().padLeft(2, '0')}';
  }

  static String _jours(int secondes) {
    final jours = secondes / 86400;
    return jours < 1
        ? 'moins d\'une journée'
        : '${jours.toStringAsFixed(1)} jours de visionnage';
  }
}

/// Deux tuiles de même hauteur, côte à côte.
///
/// `IntrinsicHeight` les aligne sur la plus haute : sans lui, une tuile sans
/// ligne de détail serait plus courte que sa voisine, et la rangée
/// ressemblerait à un défaut d'alignement plutôt qu'à une différence de
/// contenu.
class _RangeeDeTuiles extends StatelessWidget {
  const _RangeeDeTuiles({required this.gauche, required this.droite});

  final Widget gauche;
  final Widget droite;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.maxWidth < 420 ||
          MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;
      if (compact) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            gauche,
            const SizedBox(height: Space.sm),
            droite,
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: gauche),
            const SizedBox(width: Space.sm),
            Expanded(child: droite),
          ],
        ),
      );
    },
  );
}

class _Tuile extends StatelessWidget {
  const _Tuile({required this.titre, required this.valeur, this.detail});

  final String titre;
  final String valeur;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    return Container(
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: Radii.rMd,
        color: p.surfaceSunken.withValues(alpha: 0.7),
        border: Border.all(color: p.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            titre,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(color: p.textMid),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(valeur, style: theme.textTheme.displaySmall),
          ),
          if (detail != null) ...[
            const SizedBox(height: 2),
            Text(
              detail!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: p.textLow),
            ),
          ],
        ],
      ),
    );
  }
}

/// Les quatre entrées colorées vers la bibliothèque.
class _Raccourcis extends StatelessWidget {
  const _Raccourcis({
    required this.series,
    required this.films,
    required this.favoris,
    required this.aVoir,
  });

  final int series;
  final int films;
  final int favoris;
  final int aVoir;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return LayoutBuilder(
      builder: (context, c) {
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final colonnes = c.maxWidth >= 940 * scale
            ? 4
            : c.maxWidth >= 480 * scale
            ? 2
            : 1;
        final width = (c.maxWidth - Space.md * (colonnes - 1)) / colonnes;
        final links = [
          _Raccourci(
            titre: 'SÉRIES',
            valeur: series,
            legende: 'Votre collection de séries',
            tone: p.brandBright,
            onTap: () => _ouvrir(context, LibraryKind.series, null),
          ),
          _Raccourci(
            titre: 'FILMS',
            valeur: films,
            legende: 'Longs métrages suivis',
            tone: p.swarmGood,
            onTap: () => _ouvrir(context, LibraryKind.movies, null),
          ),
          _Raccourci(
            titre: 'FAVORIS',
            valeur: favoris,
            legende: 'Ce que vous avez aimé',
            tone: p.accentSoft,
            onTap: () => _ouvrir(context, LibraryKind.favorites, null),
          ),
          _Raccourci(
            titre: 'À VOIR',
            valeur: aVoir,
            legende: 'Votre file d\'attente',
            tone: p.swarmFair,
            onTap: () =>
                _ouvrir(context, LibraryKind.all, WatchStatus.planToWatch),
          ),
        ];
        return Wrap(
          spacing: Space.md,
          runSpacing: Space.md,
          children: [
            for (final link in links) SizedBox(width: width, child: link),
          ],
        );
      },
    );
  }

  /// Ouvrir un raccourci **pré-règle** la bibliothèque.
  ///
  /// Y arriver sur « Tout » après avoir cliqué « À voir » obligerait à
  /// refaire à la main le geste qu'on vient de faire.
  static void _ouvrir(
    BuildContext context,
    LibraryKind kind,
    WatchStatus? statut,
  ) {
    final container = ProviderScope.containerOf(context, listen: false);
    container.read(librarySearchProvider.notifier).state = '';
    container.read(libraryKindProvider.notifier).state = kind;
    container.read(libraryFilterProvider.notifier).state = statut;
    AppShell.navigate(context, '/library');
  }
}

class _Raccourci extends StatelessWidget {
  const _Raccourci({
    required this.titre,
    required this.valeur,
    required this.legende,
    required this.tone,
    required this.onTap,
  });

  final String titre;
  final int valeur;
  final String legende;
  final Color tone;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    return ClayTappable(
      onTap: onTap,
      hoverLift: 0,
      builder: (_, hovered, pressed) => AnimatedContainer(
        duration: reduced ? Duration.zero : Motion.fast,
        curve: Motion.standard,
        padding: const EdgeInsets.all(Space.lg),
        decoration: BoxDecoration(
          borderRadius: Radii.rLg,
          color: Color.alphaBlend(
            tone.withValues(alpha: hovered || pressed ? .23 : .14),
            p.surface,
          ),
          border: Border.all(
            color: hovered ? tone.withValues(alpha: 0.7) : Colors.transparent,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              style: theme.textTheme.labelLarge?.copyWith(color: p.textHigh),
            ),
            const SizedBox(height: Space.md),
            Text('$valeur', style: theme.textTheme.displayMedium),
            const SizedBox(height: 2),
            Text(
              legende,
              style: theme.textTheme.bodySmall?.copyWith(color: p.textHigh),
            ),
            const SizedBox(height: Space.sm),
            Wrap(
              spacing: 4,
              runSpacing: 2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Voir tout',
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: p.textHigh,
                  ),
                ),
                AnimatedSlide(
                  duration: reduced ? Duration.zero : Motion.fast,
                  offset: Offset(hovered && !reduced ? 0.25 : 0, 0),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 16,
                    color: p.textHigh,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Les genres les plus présents dans la bibliothèque.
class _Genres extends StatelessWidget {
  const _Genres({required this.compte});

  final List<MapEntry<String, int>> compte;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final max = compte.isEmpty
        ? 1
        : compte.map((e) => e.value).reduce(math.max);

    return ClaySurface(
      depth: Depth.raised,
      color: p.surface.withValues(alpha: 0.55),
      borderRadius: Radii.rLg,
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Vos genres', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 2),
          Text(
            'ce que votre bibliothèque raconte de vous',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: p.textLow),
          ),
          const SizedBox(height: Space.lg),
          if (compte.isEmpty)
            Text(
              'Suivez quelques œuvres et vos affinités apparaîtront ici.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: p.textLow),
            )
          else
            for (final entree in compte) ...[
              _Barre(
                libelle: entree.key,
                valeur: entree.value,
                fraction: entree.value / max,
              ),
              if (entree != compte.last) const SizedBox(height: Space.sm),
            ],
        ],
      ),
    );
  }
}

class _Barre extends StatelessWidget {
  const _Barre({
    required this.libelle,
    required this.valeur,
    required this.fraction,
  });

  final String libelle;
  final int valeur;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                libelle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Text(
              '$valeur',
              style: theme.textTheme.bodySmall?.copyWith(color: p.textLow),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: Radii.rPill,
          child: SizedBox(
            height: 6,
            child: Stack(
              children: [
                Positioned.fill(child: ColoredBox(color: p.hairline)),
                FractionallySizedBox(
                  widthFactor: fraction.clamp(0.04, 1.0),
                  heightFactor: 1,
                  child: ColoredBox(color: theme.colorScheme.primary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Ce qui a été regardé en dernier.
class _Activite extends StatelessWidget {
  const _Activite({required this.items, this.hasError = false, this.onRetry});

  final List<ContinueWatchingItem> items;
  final bool hasError;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final visibles = items.take(5).toList();

    return ClaySurface(
      depth: Depth.raised,
      color: p.surface.withValues(alpha: 0.55),
      borderRadius: Radii.rLg,
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: Space.sm,
            runSpacing: Space.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('Activité récente', style: theme.textTheme.headlineSmall),
              if (visibles.isNotEmpty)
                ClayButton(
                  label: 'Reprendre',
                  icon: Icons.play_arrow_rounded,
                  variant: ClayVariant.ghost,
                  dense: true,
                  onPressed: () => context.push(
                    '/player/${visibles.first.episodeId}'
                    '?animeId=${visibles.first.animeId}',
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.md),
          if (hasError)
            NyanimState(
              title: 'Activité indisponible',
              message: 'Votre historique récent n’a pas pu être chargé.',
              action: 'Réessayer',
              onAction: onRetry ?? () {},
              compact: true,
            )
          else if (visibles.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.lg),
              child: Text(
                'Rien de commencé pour l\'instant. Le premier épisode lancé '
                'apparaîtra ici, avec sa position exacte.',
                style: theme.textTheme.bodyMedium?.copyWith(color: p.textLow),
              ),
            )
          else
            for (final item in visibles) ...[
              _Ligne(item: item),
              if (item != visibles.last) const SizedBox(height: Space.sm),
            ],
        ],
      ),
    );
  }
}

class _Ligne extends StatelessWidget {
  const _Ligne({required this.item});

  final ContinueWatchingItem item;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final theme = Theme.of(context);
    final compact = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;

    return ClayTappable(
      hoverLift: 0,
      onTap: () =>
          context.push('/catalog/${item.animeId}', extra: item.toCard()),
      builder: (context, hovered, pressed) => compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _vignette(context, 40, 32),
                    const SizedBox(width: Space.sm),
                    Expanded(child: _details(context, theme, p)),
                  ],
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: _progress(context, theme),
                ),
              ],
            )
          : Row(
              children: [
                _vignette(context, 74, 42),
                const SizedBox(width: Space.md),
                Expanded(child: _details(context, theme, p)),
                _progress(context, theme),
              ],
            ),
    );
  }

  Widget _vignette(BuildContext context, double width, double height) =>
      ClipRRect(
        borderRadius: Radii.rSm,
        child: SizedBox(
          width: width,
          height: height,
          child: SmartImage(url: item.wideImageUrl),
        ),
      );

  Widget _details(BuildContext context, ThemeData theme, AppPalette p) {
    final compact = MediaQuery.textScalerOf(context).scale(14) / 14 > 1.3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          item.animeTitle,
          maxLines: compact ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleSmall,
        ),
        Text(
          'S${item.seasonNumber.toString().padLeft(2, '0')}'
          ' É${item.episodeNumber.toString().padLeft(2, '0')}',
          style: theme.textTheme.bodySmall?.copyWith(color: p.textLow),
        ),
      ],
    );
  }

  Widget _progress(BuildContext context, ThemeData theme) => SizedBox(
    width: MediaQuery.textScalerOf(context).scale(54),
    child: Text(
      '${(item.progress * 100).round()} %',
      textAlign: TextAlign.right,
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.primary,
      ),
    ),
  );
}
