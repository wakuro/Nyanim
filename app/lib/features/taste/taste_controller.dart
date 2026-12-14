import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../domain/entities/anime.dart';
import '../home/home_controller.dart';

/// Nombre d'œuvres retenues de chaque côté.
///
/// Cinq : assez pour dessiner un goût, assez peu pour que la saisie reste un
/// plaisir. Au-delà, l'écran devient un formulaire et se fait abandonner.
const kTasteMaxPerSide = 5;

class TasteState {
  const TasteState({
    this.loved = const [],
    this.disliked = const [],
    this.results = const [],
    this.query = '',
    this.loading = true,
    this.loadError,
    this.searching = false,
    this.saving = false,
    this.conflict = false,
    this.error,
    this.saved = false,
    this.resolving,
  });

  final List<AnimeCard> loved;
  final List<AnimeCard> disliked;
  final List<TasteSuggestion> results;
  final String query;
  final bool loading;
  final String? loadError;
  final bool searching;
  final bool saving;
  final bool conflict;
  final String? error;
  final bool saved;

  /// Clé de la suggestion en cours d'import, s'il y en a une.
  ///
  /// Une œuvre absente du catalogue doit y entrer avant de pouvoir être
  /// citée, ce qui suppose un aller-retour ; sans ce repère, la ligne
  /// resterait inerte et l'on cliquerait une seconde fois.
  final String? resolving;

  /// Le rejet reste facultatif — seul le « j'aime » conditionne la validation.
  bool get canSubmit => !conflict && loadError == null && canSubmitOnboarding;
  bool get canSubmitOnboarding => !loading && loved.isNotEmpty && !saving;

  bool contains(String id) =>
      loved.any((a) => a.id == id) || disliked.any((a) => a.id == id);

  TasteState copyWith({
    List<AnimeCard>? loved,
    List<AnimeCard>? disliked,
    List<TasteSuggestion>? results,
    String? query,
    bool? loading,
    String? loadError,
    bool? searching,
    bool? saving,
    bool? conflict,
    String? error,
    bool clearError = false,
    bool? saved,
    String? resolving,
    bool clearResolving = false,
  }) => TasteState(
    loved: loved ?? this.loved,
    disliked: disliked ?? this.disliked,
    results: results ?? this.results,
    query: query ?? this.query,
    loading: loading ?? this.loading,
    loadError: loadError ?? this.loadError,
    searching: searching ?? this.searching,
    saving: saving ?? this.saving,
    conflict: conflict ?? this.conflict,
    error: clearError ? null : (error ?? this.error),
    saved: saved ?? this.saved,
    resolving: clearResolving ? null : (resolving ?? this.resolving),
  );
}

class TasteController extends StateNotifier<TasteState> {
  TasteController(this._ref) : super(const TasteState()) {
    unawaited(_load());
  }

  final Ref _ref;
  Timer? _debounce;
  TasteSelection? _original;

  Future<void> _load() async {
    final hero = _ref.read(heroTasteProvider.notifier);
    final cached = hero.recentSelection;
    if (cached != null) {
      _original = cached;
      state = state.copyWith(
        loading: false,
        loved: cached.loved,
        disliked: cached.disliked,
      );
      return;
    }
    final result = await hero.loadSelection();
    if (!mounted) return;
    if (result.valueOrNull case final selection?) {
      _original = selection;
      unawaited(hero.updateTaste(selection));
    }
    // Le PUT remplace les deux listes : une lecture en échec ne signifie
    // jamais que le compte n'a encore aucun goût enregistré.
    state = result.when(
      ok: (selection) => state.copyWith(
        loading: false,
        loved: selection.loved,
        disliked: selection.disliked,
      ),
      err: (failure) =>
          state.copyWith(loading: false, loadError: failure.message),
    );
  }

  /// La recherche est temporisée : sans cela, chaque frappe partirait au
  /// serveur et les réponses reviendraient dans le désordre.
  void search(String query) {
    state = state.copyWith(query: query, clearError: true);
    _debounce?.cancel();

    if (query.trim().length < 2) {
      state = state.copyWith(results: const [], searching: false);
      return;
    }

    state = state.copyWith(searching: true);
    _debounce = Timer(const Duration(milliseconds: 120), () async {
      final result = await _ref
          .read(catalogRepositoryProvider)
          .searchTaste(query);
      if (!mounted || state.query != query) return;
      state = state.copyWith(
        searching: false,
        results: result.valueOrNull ?? const [],
      );
    });
  }

  /// Cite une suggestion, en l'important au catalogue si besoin.
  ///
  /// Une œuvre venue de TMDB n'a pas encore d'identifiant chez nous : la
  /// citer suppose de la faire entrer au catalogue, ce que le serveur fait
  /// en même temps qu'il lance la récupération de ses épisodes.
  Future<void> pick(TasteSuggestion suggestion, {required bool loveIt}) async {
    // Le plafond se vérifie avant l'import : rien ne sert de faire entrer
    // une œuvre au catalogue pour lui refuser une place ensuite.
    if (!_alreadyCited(suggestion.animeId) && _isFull(loveIt)) {
      state = state.copyWith(error: _fullMessage(loveIt));
      return;
    }

    // Déjà au catalogue : la suggestion porte tout ce qu'un jeton d'écran
    // demande, inutile d'aller le redemander au serveur.
    final animeId = suggestion.animeId;
    if (animeId != null) {
      toggle(_cardFor(animeId) ?? _cardOf(suggestion, animeId), loveIt: loveIt);
      return;
    }

    state = state.copyWith(resolving: suggestion.key, clearError: true);
    final result = await _ref
        .read(catalogRepositoryProvider)
        .pickTaste(suggestion.tmdbId);
    if (!mounted) return;

    state = state.copyWith(clearResolving: true);
    result.when(
      ok: (card) => toggle(card, loveIt: loveIt),
      err: (failure) => state = state.copyWith(error: failure.message),
    );
  }

  /// Une œuvre déjà citée bascule de camp plutôt que d'être ajoutée deux
  /// fois : la même œuvre ne peut pas être aimée *et* rejetée.
  void toggle(AnimeCard card, {required bool loveIt}) {
    final loved = [...state.loved]..removeWhere((a) => a.id == card.id);
    final disliked = [...state.disliked]..removeWhere((a) => a.id == card.id);

    final wasThere = loveIt
        ? state.loved.any((a) => a.id == card.id)
        : state.disliked.any((a) => a.id == card.id);

    if (!wasThere) {
      final target = loveIt ? loved : disliked;
      if (target.length >= kTasteMaxPerSide) {
        state = state.copyWith(error: _fullMessage(loveIt));
        return;
      }
      target.add(card);
    }

    state = state.copyWith(
      loved: loved,
      disliked: disliked,
      clearError: true,
      saved: false,
    );
  }

  bool _alreadyCited(String? animeId) =>
      animeId != null && state.contains(animeId);

  bool _isFull(bool loveIt) =>
      (loveIt ? state.loved : state.disliked).length >= kTasteMaxPerSide;

  String _fullMessage(bool loveIt) => loveIt
      ? 'Cinq œuvres aimées au maximum.'
      : 'Cinq œuvres rejetées au maximum.';

  AnimeCard? _cardFor(String animeId) {
    for (final card in [...state.loved, ...state.disliked]) {
      if (card.id == animeId) return card;
    }
    return null;
  }

  /// La suggestion, réduite à ce dont les jetons de l'écran ont besoin.
  ///
  /// Seuls les identifiants partent au serveur : le reste n'existe que le
  /// temps de l'affichage, et la sélection revient complète après envoi.
  AnimeCard _cardOf(TasteSuggestion suggestion, String animeId) => AnimeCard(
    id: animeId,
    canonicalTitle: suggestion.title,
    kind: 'tv',
    status: 'unknown',
    coverImageUrl: suggestion.coverImageUrl,
    seasonYear: suggestion.year,
  );

  Future<void> submit({bool onboarding = false}) async {
    if (!(onboarding ? state.canSubmitOnboarding : state.canSubmit)) return;
    final submitted = state;
    state = state.copyWith(saving: true, clearError: true);

    final catalog = _ref.read(catalogRepositoryProvider);
    if (!onboarding) {
      // Le PUT remplace les deux listes. Vérifier la copie du carrousel
      // indépendamment des préchargements et sans toucher au brouillon.
      final check = await catalog.getTaste();
      if (!mounted) return;
      final current = check.valueOrNull;
      if (current == null) {
        state = state.copyWith(
          saving: false,
          error: check.errorOrNull!.message,
        );
        return;
      }
      Set<String> ids(List<AnimeCard> cards) => {
        for (final card in cards) card.id,
      };
      final original = _original!;
      if (!setEquals(ids(original.loved), ids(current.loved)) ||
          !setEquals(ids(original.disliked), ids(current.disliked))) {
        unawaited(_ref.read(heroTasteProvider.notifier).updateTaste(current));
        state = state.copyWith(
          saving: false,
          conflict: true,
          error: 'Vos goûts ont changé sur un autre appareil. Rechargez-les avant de modifier votre choix.',
        );
        return;
      }
      if (submitted.loved != state.loved ||
          submitted.disliked != state.disliked) {
        state = state.copyWith(saving: false);
        return;
      }
    }
    final result = await catalog.setTaste(
      lovedIds: submitted.loved.map((a) => a.id).toList(),
      dislikedIds: submitted.disliked.map((a) => a.id).toList(),
    );
    if (!mounted) return;

    // Chaque modification remplace les listes. Une réponse à l'ancienne
    // sélection met à jour l'accueil, mais ne valide pas le nouveau brouillon.
    if (submitted.loved != state.loved ||
        submitted.disliked != state.disliked) {
      state = state.copyWith(saving: false);
    } else {
      state = result.when(
        ok: (selection) => state.copyWith(
          saving: false,
          saved: true,
          loved: selection.loved,
          disliked: selection.disliked,
        ),
        err: (failure) => state.copyWith(saving: false, error: failure.message),
      );
    }

    // Le carrousel est reclassé localement, sans recharger les fournisseurs.
    if (result.valueOrNull case final selection?) {
      _original = selection;
      unawaited(_ref.read(heroTasteProvider.notifier).updateTaste(selection));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}

final tasteControllerProvider =
    StateNotifierProvider.autoDispose<TasteController, TasteState>(
      TasteController.new,
    );
