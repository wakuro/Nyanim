/// Menu contextuel bureau — clic droit sur une vignette, un épisode, une
/// ligne de planning.
///
/// Pourquoi pas `showMenu`
/// -----------------------
/// Le menu de Material sait se placer et se refermer, mais il ignore deux
/// choses dont on ne peut pas se passer ici : les sous-menus, et un habillage
/// autre que le sien. Un menu blanc à coins droits au milieu d'une interface
/// en pâte à modeler ne se lit pas comme une partie de l'application mais
/// comme un accident.
///
/// Ce qu'un menu contextuel doit faire, et que l'on oublie souvent
/// ----------------------------------------------------------------
/// - s'ouvrir **au pointeur**, pas au centre de l'élément ;
/// - rester **dans l'écran**, quitte à s'ouvrir vers le haut ou la gauche ;
/// - se fermer au clic ailleurs ou à Échap ;
/// - dire ce qui est déjà vrai (coche) plutôt que d'en proposer la bascule
///   sans dire dans quel sens.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../app_shell.dart';
import '../clay/clay_surface.dart';

/// Une entrée de menu. Séparateur, intitulé de section ou commande.
sealed class ContextMenuEntry {
  const ContextMenuEntry();
}

/// Un trait de séparation entre deux groupes de commandes.
class ContextMenuDivider extends ContextMenuEntry {
  const ContextMenuDivider();
}

/// Un intitulé de groupe. Ne se clique pas.
class ContextMenuLabel extends ContextMenuEntry {
  const ContextMenuLabel(this.text);

  final String text;
}

/// Une commande.
///
/// [children] non vide en fait un sous-menu : l'élément ne se déclenche plus,
/// il ouvre. Les deux à la fois — cliquable *et* dépliable — est le défaut
/// classique des menus maison : on ne sait jamais lequel des deux on vient
/// de faire.
class ContextMenuItem extends ContextMenuEntry {
  const ContextMenuItem({
    required this.label,
    this.icon,
    this.onTap,
    this.children = const [],
    this.checked = false,
    this.enabled = true,
    this.destructive = false,
    this.trailing,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final List<ContextMenuEntry> children;

  /// Coché : l'état est **déjà** celui-là. Une commande qui bascule sans le
  /// dire oblige à essayer pour savoir.
  final bool checked;
  final bool enabled;

  /// Rouge, et placé en dernier. Ce qui détruit ne se met pas au milieu.
  final bool destructive;

  /// Complément à droite — un raccourci, un décompte.
  final String? trailing;

  bool get hasChildren => children.isNotEmpty;
}

const double _menuWidth = 268;
const double _itemHeight = 34;
const double _margin = 8;

/// Ouvre le menu au pointeur. Les commandes gardent leur rappel synchrone.
Future<void> showContextMenu({
  required BuildContext context,
  required Offset globalPosition,
  required List<ContextMenuEntry> entries,
}) {
  if (entries.isEmpty) return Future.value();
  return Navigator.of(context, rootNavigator: true).push(
    _ContextMenuRoute(
      anchor: globalPosition,
      entries: entries,
      reduceMotion: MediaQuery.disableAnimationsOf(context),
    ),
  );
}

/// Enveloppe un widget pour lui donner un menu au clic droit.
///
/// [entriesBuilder] et non une liste : l'état affiché (vu / non vu, favori)
/// doit être celui du moment de l'ouverture, pas celui de la construction de
/// la vignette — un rail reste à l'écran des minutes entières.
class ContextMenuRegion extends StatelessWidget {
  const ContextMenuRegion({
    super.key,
    required this.child,
    required this.entriesBuilder,
  });

  final Widget child;
  final List<ContextMenuEntry> Function() entriesBuilder;

  @override
  Widget build(BuildContext context) {
    void ouvrir(Offset position) => showContextMenu(
      context: context,
      globalPosition: position,
      entries: entriesBuilder(),
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(
          LogicalKeyboardKey.f10,
          shift: true,
          includeRepeats: false,
        ): () {
          final box = context.findRenderObject() as RenderBox;
          ouvrir(box.localToGlobal(box.size.center(Offset.zero)));
        },
      },
      child: RawGestureDetector(
        // Opaque et non `deferToChild` : une vignette a des zones vides — la
        // marge autour de l'affiche, le blanc sous un titre d'une seule ligne
        // — et `deferToChild` y laisserait le clic droit sans effet. Les
        // gestes de l'enfant continuent de passer : ils sont testés avant.
        behavior: HitTestBehavior.opaque,
        gestures: {
          _CtrlClickRecognizer:
              GestureRecognizerFactoryWithHandlers<_CtrlClickRecognizer>(
                _CtrlClickRecognizer.new,
                (recognizer) => recognizer.onCtrlClick = ouvrir,
              ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (details) => ouvrir(details.globalPosition),
          // Le trackpad sans clic droit, et le tactile : un appui long ouvre
          // le même menu. Sans cela, tout ce qui suit serait inaccessible à
          // qui n'a pas configuré son pointeur.
          onLongPressStart: (details) => ouvrir(details.globalPosition),
          child: child,
        ),
      ),
    );
  }
}

/// Le ctrl+clic de macOS, qui n'est pas un clic droit.
///
/// L'embarqueur ne le traduit pas : il arrive comme un clic **primaire**,
/// avec la touche Contrôle enfoncée. Un `onSecondaryTap` ne le verra jamais,
/// et le poser sur `onTap` ferait ouvrir le menu à chaque clic ordinaire.
///
/// D'où ce reconnaisseur, qui ne rejoint l'arène que si Contrôle est
/// enfoncé — et qui, dans ce cas, **s'adjuge le pointeur immédiatement**.
/// C'est ce dernier point qui compte : sans lui, le geste de l'enfant
/// (lancer l'épisode) gagnerait au relâchement, et l'on verrait la lecture
/// démarrer derrière le menu qu'on vient d'ouvrir.
class _CtrlClickRecognizer extends OneSequenceGestureRecognizer {
  late void Function(Offset globalPosition) onCtrlClick;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton ||
        !HardwareKeyboard.instance.isControlPressed) {
      // On ne rejoint même pas l'arène : un clic ordinaire doit se comporter
      // exactement comme si ce reconnaisseur n'existait pas.
      return;
    }
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onCtrlClick(event.position);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  String get debugDescription => 'ctrl+clic';
}

class _ContextMenuRoute extends PopupRoute<void> {
  _ContextMenuRoute({
    required this.anchor,
    required this.entries,
    required this.reduceMotion,
  });

  final Offset anchor;
  final List<ContextMenuEntry> entries;
  final bool reduceMotion;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => 'Fermer le menu';

  @override
  Duration get transitionDuration => reduceMotion ? Duration.zero : Motion.fast;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _ContextMenuLayer(anchor: anchor, entries: entries);
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (reduceMotion) return child;
    final courbe = animation.drive(CurveTween(curve: Motion.emphasized));
    return FadeTransition(
      opacity: courbe,
      // Une échelle très légère, ancrée en haut à gauche : le menu paraît
      // sortir du point cliqué. Plus ample, il donnerait l'impression de
      // surgir d'ailleurs.
      child: ScaleTransition(
        scale: Tween(begin: 0.96, end: 1.0).animate(courbe),
        alignment: Alignment.topLeft,
        child: child,
      ),
    );
  }
}

class _ContextMenuLayer extends StatefulWidget {
  const _ContextMenuLayer({required this.anchor, required this.entries});

  final Offset anchor;
  final List<ContextMenuEntry> entries;

  @override
  State<_ContextMenuLayer> createState() => _ContextMenuLayerState();
}

class _ContextMenuLayerState extends State<_ContextMenuLayer> {
  // Un épisode peut ouvrir le menu de la série, puis celui de son statut.
  final _ouverts = <({ContextMenuItem item, FocusNode parent, Rect ancre})>[];

  void _remonter() {
    setState(() => _ouverts.removeLast().parent.requestFocus());
  }

  void _activer(
    int niveau,
    ContextMenuItem item,
    FocusNode ligne, {
    required bool survol,
  }) {
    if (!item.hasChildren && !survol) {
      Navigator.of(context).pop();
      item.onTap?.call();
      return;
    }
    if (_ouverts.length > niveau && _ouverts[niveau].parent == ligne) return;
    ligne.requestFocus();
    if (!item.hasChildren && _ouverts.length == niveau) return;
    setState(() {
      _ouverts.length = niveau;
      if (item.hasChildren) {
        _ouverts.add((item: item, parent: ligne, ancre: ligne.rect));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_ouverts.isEmpty) {
            Navigator.of(context).maybePop();
          } else {
            _remonter();
          }
        },
        if (_ouverts.isNotEmpty)
          const SingleActivator(LogicalKeyboardKey.arrowLeft): _remonter,
      },
      child: SafeArea(
        child: Stack(
          children: [
            // La barrière : un clic n'importe où referme. `Positioned.fill`
            // et non un `GestureDetector` sur toute la page — le menu doit
            // rester cliquable, lui.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
                onSecondaryTap: () => Navigator.of(context).maybePop(),
              ),
            ),
            for (var niveau = 0; niveau <= _ouverts.length; niveau++)
              _panneau(niveau),
          ],
        ),
      ),
    );
  }

  Widget _panneau(int niveau) {
    final parent = niveau == 0 ? null : _ouverts[niveau - 1];
    final insets = MediaQuery.paddingOf(context);
    final origin = Offset(insets.left, insets.top);
    return CustomSingleChildLayout(
      key: ObjectKey(parent?.parent),
      delegate: _Placement(
        widget.anchor - origin,
        parent?.ancre.shift(-origin),
      ),
      child: FocusScope(
        autofocus: true,
        child: _Panel(
          entries: parent?.item.children ?? widget.entries,
          onActivate: (item, ligne, {required survol}) =>
              _activer(niveau, item, ligne, survol: survol),
        ),
      ),
    );
  }
}

/// Les lignes peuvent occuper plusieurs lignes de texte. On place le panneau
/// après mesure et on ne fait défiler que ce qui ne tient pas à l'écran.
class _Placement extends SingleChildLayoutDelegate {
  const _Placement(this.ancre, this.parent);

  final Offset ancre;
  final Rect? parent;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen().deflate(const EdgeInsets.all(_margin));

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    var position = ancre;
    if (parent case final ligne?) {
      var x = ligne.right - 6;
      if (x + childSize.width + _margin > size.width) {
        x = ligne.left - childSize.width + 6;
      }
      position = Offset(x, ligne.top - Space.xs);
    }
    return Offset(
      position.dx.clamp(_margin, size.width - childSize.width - _margin),
      position.dy.clamp(_margin, size.height - childSize.height - _margin),
    );
  }

  @override
  bool shouldRelayout(_Placement oldDelegate) =>
      ancre != oldDelegate.ancre || parent != oldDelegate.parent;
}

typedef _Activate = void Function(
  ContextMenuItem,
  FocusNode, {
  required bool survol,
});

class _Panel extends StatelessWidget {
  const _Panel({required this.entries, required this.onActivate});

  final List<ContextMenuEntry> entries;
  final _Activate onActivate;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final premier = entries.indexWhere(
      (e) => e is ContextMenuItem && e.enabled,
    );

    return ClaySurface(
      width: _menuWidth,
      depth: Depth.floating,
      color: p.surfaceHigh,
      borderRadius: Radii.rMd,
      padding: const EdgeInsets.symmetric(vertical: Space.xs),
      child: SingleChildScrollView(
        primary: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, entry) in entries.indexed)
              switch (entry) {
                ContextMenuDivider() => Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: Space.xxs,
                    horizontal: Space.sm,
                  ),
                  child: Divider(height: 1, thickness: 1, color: p.hairline),
                ),
                ContextMenuLabel(:final text) => Padding(
                  padding: const EdgeInsets.fromLTRB(
                    Space.sm + 2,
                    Space.xs,
                    Space.sm,
                    2,
                  ),
                  child: Text(
                    text,
                    style: Theme.of(context).textTheme.labelSmall
                        ?.copyWith(color: p.textLow),
                  ),
                ),
                final ContextMenuItem item => _Row(
                  item: item,
                  autofocus: index == premier,
                  onActivate: onActivate,
                ),
              },
          ],
        ),
      ),
    );
  }
}

class _Row extends StatefulWidget {
  const _Row({
    required this.item,
    required this.autofocus,
    required this.onActivate,
  });

  final ContextMenuItem item;
  final bool autofocus;
  final _Activate onActivate;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _activer({bool survol = false}) =>
      widget.onActivate(widget.item, _focus, survol: survol);

  KeyEventResult _clavier(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        node.nextFocus();
      case LogicalKeyboardKey.arrowUp:
        node.previousFocus();
      case LogicalKeyboardKey.arrowRight:
        if (widget.item.hasChildren) _activer();
      case LogicalKeyboardKey.enter:
      case LogicalKeyboardKey.numpadEnter:
      case LogicalKeyboardKey.space:
        if (event is KeyDownEvent) _activer();
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final item = widget.item;
    final actif = item.enabled;
    final couleur = !actif
        ? p.textLow
        : item.destructive
        ? p.danger
        : p.textHigh;

    return Focus(
      focusNode: _focus,
      canRequestFocus: actif,
      autofocus: widget.autofocus,
      onKeyEvent: _clavier,
      onFocusChange: (focused) {
        if (focused) context.findRenderObject()?.showOnScreen();
        setState(() {});
      },
      child: MouseRegion(
        cursor: actif ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onHover: actif ? (_) => _activer(survol: true) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: actif ? _activer : null,
          child: AnimatedContainer(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : Motion.fast,
            constraints: BoxConstraints(
              minHeight: AppShell.isPhone(context)
                  ? kMinInteractiveDimension
                  : _itemHeight,
            ),
            margin: const EdgeInsets.symmetric(horizontal: Space.xs),
            padding: const EdgeInsets.symmetric(
              horizontal: Space.xs + 2,
              vertical: Space.xxs,
            ),
            decoration: BoxDecoration(
              borderRadius: Radii.rSm,
              color: _focus.hasFocus && actif
                  ? p.accent.withValues(alpha: 0.16)
                  : Colors.transparent,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  child: item.checked
                      ? Icon(
                          Icons.check_rounded,
                          size: 15,
                          color: Theme.of(context).colorScheme.primary,
                        )
                      : item.icon == null
                      ? null
                      : Icon(item.icon, size: 15, color: couleur),
                ),
                Expanded(
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: Space.xxs,
                    children: [
                      Text(
                        item.label,
                        style: Theme.of(context).textTheme.bodyMedium
                            ?.copyWith(color: couleur),
                      ),
                      if (item.trailing != null)
                        Text(
                          item.trailing!,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: p.textLow),
                        ),
                    ],
                  ),
                ),
                if (item.hasChildren)
                  Icon(Icons.chevron_right_rounded, size: 16, color: p.textLow),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
