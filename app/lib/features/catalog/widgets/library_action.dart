import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/anime.dart';
import '../../../domain/entities/user_anime_state.dart';
import '../../../domain/repositories/sync_repository.dart';
import '../../../shared/widgets/clay/clay_surface.dart';
import '../../../shared/widgets/clay/clay_tappable.dart';
import '../catalog_controller.dart';

const _labels = {
  WatchStatus.watching: 'En cours',
  WatchStatus.planToWatch: 'À voir',
  WatchStatus.completed: 'Terminé',
  WatchStatus.onHold: 'En pause',
  WatchStatus.dropped: 'Abandonné',
};
const _add = 'Ajouter à ma liste';
const _menu = 'Statut et favoris';

/// Le chevron donne accès à tous les statuts, y compris avant le premier ajout.
class LibraryAction extends ConsumerStatefulWidget {
  const LibraryAction({
    super.key,
    required this.animeId,
    required this.state,
    this.onBanner = false,
    this.compact = false,
    this.separateIcons = false,
  });

  final String animeId;
  final UserAnimeState? state;
  final bool onBanner;
  final bool compact;
  final bool separateIcons;

  @override
  ConsumerState<LibraryAction> createState() => _LibraryActionState();
}

class _LibraryActionState extends ConsumerState<LibraryAction> {
  final _menuFocus = FocusNode();
  bool _busy = false;
  bool _hovered = false;
  bool _added = false;
  late UserAnimeState? _state = _visibleState;

  UserAnimeState? get _visibleState =>
      widget.state?.isDeleted == true ? null : widget.state;

  @override
  void didUpdateWidget(LibraryAction oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animeId != oldWidget.animeId) {
      _busy = _added = false;
      _state = _visibleState;
    } else if (!_busy && widget.state != oldWidget.state) {
      _state = _visibleState;
      _added = false;
    }
  }

  @override
  void dispose() {
    _menuFocus.dispose();
    super.dispose();
  }

  Future<void> _write(LibraryWrite Function(String) submit) async {
    if (_busy) return;
    final id = widget.animeId;
    final session = ref.read(accountSessionProvider);
    final previous = widget.state;
    setState(() => _busy = true);
    final result = await submit(id);
    if (!mounted || id != widget.animeId) return;
    if (session != ref.read(accountSessionProvider) ||
        session?.isClosed == true) {
      setState(() {
        _busy = _added = false;
        _state = _visibleState;
      });
      return;
    }
    setState(() {
      _busy = false;
      // Si Drift a déjà émis pendant l'écriture, sa valeur fait foi.
      _state = previous != widget.state
          ? _visibleState
          : result.valueOrNull?.state ?? _state;
      _added = result.valueOrNull?.undo != null;
    });
    final messenger = ScaffoldMessenger.of(context);
    result.when(
      err: (failure) =>
          messenger.showSnackBar(SnackBar(content: Text(failure.message))),
      ok: (change) {
        if (change.undo == null) return;
        if (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS)) {
          unawaited(HapticFeedback.lightImpact());
        }
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: const Text('Ajouté à ma liste.'),
              duration: const Duration(seconds: 5),
              persist: false,
              action: SnackBarAction(
                label: 'Annuler',
                textColor: Theme.of(context).colorScheme.primary,
                onPressed: () => _undo(change, messenger),
              ),
            ),
          );
      },
    );
  }

  Future<void> _undo(
    LibraryChange change,
    ScaffoldMessengerState messenger,
  ) async {
    // La fiche peut avoir été quittée. Le reçu porte sa propre session.
    final result = await change.undo!();
    if (!messenger.mounted) return;
    if (result.isErr) {
      messenger.showSnackBar(
        SnackBar(content: Text(result.errorOrNull!.message)),
      );
    } else if (mounted && !_busy && widget.animeId == change.state.animeId) {
      setState(() {
        _added = false;
        _state = null;
      });
    }
  }

  Widget _buttonContent(String label, IconData icon) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.labelLarge?.copyWith(
      color: widget.onBanner ? Colors.white : null,
      fontFamily: widget.onBanner ? 'Inter' : null,
    );
    final animate = _added && !MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.sm,
          vertical: Space.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSwitcher(
              duration: animate ? Motion.fast : Duration.zero,
              switchInCurve: Motion.standard,
              child: Icon(
                icon,
                key: ValueKey(icon),
                size: 20,
                color: widget.onBanner ? Colors.white : p.textHigh,
              ),
            ),
            const SizedBox(width: Space.xs),
            // Réserver la place du libellé complet, même sur plusieurs lignes.
            Flexible(
              child: IndexedStack(
                alignment: Alignment.center,
                index: label == _add ? 0 : 1,
                children: [
                  Text(_add, style: style, textAlign: TextAlign.center),
                  if (label != _add)
                    Text(label, style: style, textAlign: TextAlign.center),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final current = _state?.status;
    final favorite = _state?.isFavorite ?? false;
    final activeColor = Theme.of(context).colorScheme.primary;
    final label = _busy
        ? (current == null ? 'Ajout…' : 'Enregistrement…')
        : _labels[current] ?? _add;
    final icon = current == null
        ? Icons.add_rounded
        : favorite
        ? Icons.favorite_rounded
        : Icons.check_rounded;

    return MenuAnchor(
      childFocusNode: _menuFocus,
      crossAxisUnconstrained: !widget.separateIcons,
      onClose: () {
        // MenuAnchor rend le focus au bouton. Au toucher il bloquerait la
        // rotation de la galerie ; au clavier, conserver ce point de retour.
        if ((widget.compact || widget.separateIcons) &&
            FocusManager.instance.highlightMode == FocusHighlightMode.touch) {
          _menuFocus.unfocus();
        }
      },
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surfaceHigh),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: Radii.rMd),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(Space.xs)),
      ),
      menuChildren: [
        for (final entry in _labels.entries)
          MenuItemButton(
            onPressed: () =>
                _write((id) => ref.read(setWatchStatusProvider)(id, entry.key)),
            leadingIcon: Icon(
              entry.key == current
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 18,
              color: entry.key == current ? activeColor : p.textMid,
            ),
            child: Semantics(
              selected: entry.key == current,
              child: Text(entry.value),
            ),
          ),
        const Divider(height: Space.sm),
        MenuItemButton(
          onPressed: () => _write(ref.read(toggleFavoriteProvider)),
          leadingIcon: Icon(
            favorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            size: 18,
          ),
          child: Text(
            favorite ? 'Retirer des favoris' : 'Marquer comme favori',
          ),
        ),
      ],
      builder: (context, controller, _) {
        void toggle() =>
            controller.isOpen ? controller.close() : controller.open();
        if (widget.separateIcons) {
          final style = IconButton.styleFrom(
            minimumSize: const Size.square(50),
            visualDensity: VisualDensity.standard,
            backgroundColor: p.surfaceRaised,
            foregroundColor: p.textHigh,
            side: BorderSide(color: p.hairline),
          );
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                focusNode: _menuFocus,
                tooltip: current == null ? label : '$label · $_menu',
                style: style,
                onPressed: _busy
                    ? null
                    : current == null
                    ? () => _write(ref.read(addToLibraryProvider))
                    : toggle,
                onLongPress: _busy ? null : toggle,
                icon: Icon(
                  current == null
                      ? Icons.bookmark_add_outlined
                      : Icons.bookmark_added_outlined,
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: favorite
                    ? 'Retirer des favoris'
                    : 'Marquer comme favori',
                style: style,
                onPressed: _busy
                    ? null
                    : () => _write(ref.read(toggleFavoriteProvider)),
                icon: Icon(
                  favorite
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  color: favorite ? p.galleryAccent : null,
                ),
              ),
            ],
          );
        }
        if (widget.compact) {
          return OutlinedButton.icon(
            focusNode: _menuFocus,
            onPressed: _busy
                ? null
                : current == null
                ? () => _write(ref.read(addToLibraryProvider))
                : toggle,
            onLongPress: _busy ? null : toggle,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 48),
              visualDensity: VisualDensity.standard,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              side: BorderSide(color: p.hairline),
              foregroundColor: p.textHigh,
              backgroundColor: p.surfaceRaised,
              textStyle: const TextStyle(
                fontFamily: 'Inter',
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
            icon: Icon(icon, size: 22),
            label: Text(
              label == _add ? 'Ma liste' : label,
              semanticsLabel: favorite ? '$label, favori' : label,
              textAlign: TextAlign.center,
            ),
          );
        }
        final actions = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Semantics(
                liveRegion: true,
                child: ClayTappable(
                  enabled: !_busy,
                  semanticLabel: favorite ? '$label, favori' : label,
                  hoverLift: 0,
                  onTap: current == null
                      ? () => _write(ref.read(addToLibraryProvider))
                      : toggle,
                  builder: (_, _, _) => _buttonContent(label, icon),
                ),
              ),
            ),
            Container(width: 1, height: Space.lg, color: p.hairline),
            Tooltip(
              message: _menu,
              excludeFromSemantics: true,
              child: ClayTappable(
                focusNode: _menuFocus,
                enabled: !_busy,
                semanticLabel: _menu,
                hoverLift: 0,
                onTap: toggle,
                builder: (context, hovered, pressed) => SizedBox.square(
                  dimension: kMinInteractiveDimension,
                  child: Icon(
                    Icons.expand_more_rounded,
                    color: widget.onBanner
                        ? Colors.white
                        : hovered || pressed
                        ? activeColor
                        : p.textHigh,
                  ),
                ),
              ),
            ),
          ],
        );
        final surface = MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : Motion.fast,
            decoration: BoxDecoration(
              color: _hovered && !_busy
                  ? (widget.onBanner ? Colors.white12 : p.surfaceHigh)
                  : Colors.transparent,
              borderRadius: widget.onBanner ? Radii.rPill : Radii.rMd,
            ),
            child: actions,
          ),
        );
        return widget.onBanner
            ? DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0x806e6974),
                  borderRadius: Radii.rPill,
                ),
                child: surface,
              )
            : ClaySurface(control: true, child: surface);
      },
    );
  }
}
