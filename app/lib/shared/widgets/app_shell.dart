import 'dart:async';
import 'dart:ui';

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/platform/viewport.dart';
import '../../core/theme/app_theme.dart';
import '../../features/search/browse_index.dart';
import '../../features/search/search_overlay.dart';
import '../../features/settings/playback_cache.dart';
import '../../features/simulcast/simulcast_controller.dart';
import '../../features/simulcast/simulcast_posters.dart';
import '../../features/sync/sync_indicator.dart';
import '../../features/sync/sync_status.dart';
import 'brand_mark.dart';
import 'clay/clay_button.dart';
import 'clay/clay_surface.dart';
import 'clay/clay_tappable.dart';

/// Même navigation au clic et au clavier, même après une ouverture directe.
void pageBack(BuildContext context, {String fallback = '/home'}) =>
    context.canPop() ? context.pop() : context.go(fallback);

class EscapeBack extends StatelessWidget {
  const EscapeBack({super.key, required this.child, this.fallback = '/home'});
  final Widget child;
  final String fallback;

  @override
  Widget build(BuildContext context) => Focus(
    autofocus: true,
    skipTraversal: true,
    onKeyEvent: (_, event) {
      if (event is! KeyDownEvent ||
          event.logicalKey != LogicalKeyboardKey.escape ||
          ModalRoute.isCurrentOf(context) != true) {
        return KeyEventResult.ignored;
      }
      pageBack(context, fallback: fallback);
      return KeyEventResult.handled;
    },
    child: child,
  );
}

/// Une entrée de la barre de navigation.
class NavCategory {
  const NavCategory(
    this.label,
    this.location, {
    this.matchPrefix,
    this.shortLabel,
    this.icon = Icons.menu_rounded,
  });

  final String label;
  final String location;
  final String? shortLabel;
  final IconData icon;

  /// Préfixe qui marque l'entrée comme active — `/catalog/…` doit allumer
  /// « Accueil », sinon la barre paraît se désactiver dès qu'on ouvre une
  /// fiche.
  final String? matchPrefix;

  bool isActive(String location) {
    final path = Uri.parse(location).path;
    return path == Uri.parse(this.location).path ||
        (matchPrefix != null &&
            (path == matchPrefix || path.startsWith('$matchPrefix/')));
  }
}

/// Les catégories de la barre haute.
///
/// Sept au maximum. Au-delà, la barre devient un menu et l'utilisateur ne
/// mémorise plus où sont les choses — ce qui annule l'intérêt d'une
/// navigation permanente en haut d'écran.
const navCategories = <NavCategory>[
  NavCategory(
    'Accueil',
    '/home',
    matchPrefix: '/catalog',
    icon: Icons.home_outlined,
  ),
  NavCategory('Simulcast', '/simulcast', icon: Icons.live_tv_rounded),
  NavCategory('Genres', '/browse?f=genres', icon: Icons.category_outlined),
  NavCategory(
    'Ma bibliothèque',
    '/library',
    shortLabel: 'Bibliothèque',
    icon: Icons.local_library_outlined,
  ),
];

/// Coquille bureau : barre de navigation flottante au-dessus du contenu.
///
/// La barre **flotte** au lieu d'occuper une bande opaque : le carrousel
/// géant passe dessous, ce qui donne à la page sa profondeur. Elle se
/// densifie au défilement pour rester lisible sur du contenu clair.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, required this.child});

  final Widget child;

  /// Hauteur réservée sous la barre par les écrans qui ne veulent pas
  /// passer dessous.
  static const double barHeight = 68;
  static const double topInset = barHeight + 24;
  static const double phoneBarHeight = 54;

  static bool isPhone(BuildContext context) =>
      isPhoneSize(MediaQuery.sizeOf(context));

  /// Sur téléphone, réutiliser une destination déjà ouverte (avec ses filtres
  /// et sa position) évite d'empiler indéfiniment les allers-retours.
  static void navigate(BuildContext context, String path) {
    final router = GoRouter.of(context);
    if (!isPhone(context)) {
      router.go(path);
      return;
    }
    final routes = router.routerDelegate.currentConfiguration.matches;
    final top = routes.last;
    final pages = top is ShellRouteMatch ? top.matches : routes;
    final target = pages.lastIndexWhere((page) => page.matchedLocation == path);
    if (target >= 0) {
      for (var i = pages.length - 1; i > target && router.canPop(); i--) {
        router.pop();
      }
    } else if (path == '/home') {
      router.go(path);
    } else {
      router.push<void>(path);
    }
  }

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _condensed = false;
  double _drag = 0;

  void _changeTab(int index, DragEndDetails details) {
    final speed = details.primaryVelocity ?? 0;
    if (_drag.abs() < 60 && speed.abs() < 450) return;
    final direction = speed.abs() >= 450 ? speed : _drag;
    final next = index + (direction < 0 ? 1 : -1);
    final tabs = _PhoneTabs.destinations;
    if (next >= 0 && next < tabs.length) {
      AppShell.navigate(context, tabs[next].location);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (ref.read(authStateProvider)) {
        unawaited(ref.read(playbackCacheProvider).preload());
      }
      ref.listenManual(titleIndexProvider, (_, _) {});
      final posters = <String>{};
      ref.listenManual(simulcastProvider.select((state) => state.valueOrNull), (
        _,
        entries,
      ) {
        if (mounted && entries != null) {
          preloadSimulcastPosters(context, entries, posters);
        }
      }, fireImmediately: true);
    });
  }

  bool _onScroll(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final condensed = n.metrics.pixels > 24;
    if (condensed != _condensed) setState(() => _condensed = condensed);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final phone = AppShell.isPhone(context);
    final path = Uri.parse(location).path;
    final gallery = phone && path == '/home';
    final detail =
        phone &&
        path.startsWith('/catalog/') &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final ownHeader =
        detail ||
        phone &&
            const {
              '/browse',
              '/simulcast',
              '/library',
              '/profile',
            }.contains(path);
    final p = context.palette;

    final shell = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.comma, meta: true): () =>
            AppShell.navigate(context, '/settings'),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
            AppShell.navigate(context, '/settings'),
        // Le raccourci vit sur la coquille et non sur un écran : il doit
        // fonctionner depuis l'accueil comme depuis une fiche.
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () =>
            showSearchOverlay(context),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
            showSearchOverlay(context),
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        onKeyEvent: (_, event) {
          // Une route vide (chargement, erreur) retient Tab dans son scope.
          // Rendre la main au scope de la coquille dans ce seul cas.
          final focus = FocusManager.instance.primaryFocus;
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.tab &&
              focus is FocusScopeNode &&
              focus.traversalDescendants.isEmpty) {
            final scope = FocusScope.of(context);
            if (HardwareKeyboard.instance.isShiftPressed) {
              scope.previousFocus();
            } else {
              scope.nextFocus();
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: context.palette.canvas,
          bottomNavigationBar:
              phone && !detail && MediaQuery.viewInsetsOf(context).bottom == 0
              ? _PhoneTabs(location: location)
              : null,
          body: AnnotatedRegion<SystemUiOverlayStyle>(
            value: p.isDark
                ? SystemUiOverlayStyle.light
                : SystemUiOverlayStyle.dark,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: gallery ? p.galleryLight : null,
              ),
              child: SafeArea(
                top: !detail,
                bottom: false,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: NotificationListener<ScrollNotification>(
                        onNotification: gallery ? null : _onScroll,
                        child: widget.child,
                      ),
                    ),
                    if (!ownHeader)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: phone
                            ? _PhoneHeader(
                                showBack: path == '/settings',
                                condensed: !gallery && _condensed,
                                transparent: gallery,
                              )
                            : _NavBar(
                                condensed: _condensed,
                                location: location,
                              ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final tab = phone
        ? _PhoneTabs.destinations.indexWhere((entry) => entry.location == path)
        : -1;
    // Le Navigator de la coquille traite les pages empilées. Si le téléphone
    // a ouvert un lien direct, le retour remonte d'abord vers son parent.
    return PopScope(
      canPop: !phone || path == '/home',
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !context.canPop()) {
          context.go(path.startsWith('/settings/') ? '/settings' : '/home');
        }
      },
      // Les reconnaisseurs descendants (galerie, rails, bord iOS) ont la
      // priorité dans l'arène des gestes, même en bout de carrousel.
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        supportedDevices: const {PointerDeviceKind.touch},
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragStart: tab < 0 ? null : (_) => _drag = 0,
        onHorizontalDragUpdate: tab < 0 ? null : (d) => _drag += d.delta.dx,
        onHorizontalDragEnd: tab < 0 ? null : (d) => _changeTab(tab, d),
        child: shell,
      ),
    );
  }
}

class _PhoneHeader extends ConsumerWidget {
  const _PhoneHeader({
    required this.condensed,
    required this.transparent,
    required this.showBack,
  });
  final bool showBack;
  final bool condensed;
  final bool transparent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    return Container(
      height: AppShell.phoneBarHeight,
      padding: const EdgeInsets.only(left: 20, right: 12),
      decoration: BoxDecoration(
        color: transparent ? Colors.transparent : p.canvas,
        border: condensed
            ? Border(bottom: BorderSide(color: p.hairline))
            : null,
      ),
      child: Row(
        children: [
          if (showBack)
            IconButton(
              tooltip: 'Retour',
              onPressed: () => pageBack(context),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ClayTappable(
                semanticLabel: 'Nyanim — accueil',
                hoverLift: 0,
                onTap: () => AppShell.navigate(context, '/home'),
                builder: (_, _, _) => SizedBox(
                  height: 48,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const BrandMark(width: 36),
                      const SizedBox(width: 7),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'Nyanim',
                            textScaler: TextScaler.noScaling,
                            style: _wordmarkStyle(context)?.copyWith(
                              fontSize: 23,
                              letterSpacing: -.9,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Rechercher',
            color: p.textHigh,
            onPressed: () => showSearchOverlay(context),
            icon: const Icon(Icons.search_rounded, size: 26),
          ),
          if (!ref.watch(localOnlyProvider)) const SyncIndicator(),
          const _AvatarMenu(),
        ],
      ),
    );
  }
}

class _PhoneTabs extends StatelessWidget {
  const _PhoneTabs({required this.location});
  final String location;

  static const destinations = [
    NavCategory(
      'Accueil',
      '/home',
      matchPrefix: '/catalog',
      icon: Icons.home_outlined,
    ),
    NavCategory('Explorer', '/browse', icon: Icons.explore_outlined),
    NavCategory('Planning', '/simulcast', icon: Icons.calendar_month_outlined),
    NavCategory(
      'Ma bibliothèque',
      '/library',
      shortLabel: 'Bibliothèque',
      icon: Icons.library_books_outlined,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              for (final tab in destinations)
                Expanded(child: _tab(context, tab)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tab(BuildContext context, NavCategory tab) {
    final active =
        tab.isActive(location) ||
        (tab.location == '/home' && location.startsWith('/home/'));
    final color = active
        ? context.palette.galleryAccent
        : context.palette.textMid;
    final label = 'Navigation : ${tab.label}';
    return Tooltip(
      message: label,
      excludeFromSemantics: true,
      child: Semantics(
        selected: active,
        label: label,
        button: true,
        child: InkWell(
          onTap: () => AppShell.navigate(context, tab.location),
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    active && tab.location == '/home'
                        ? Icons.home_rounded
                        : tab.icon,
                    size: 24,
                    color: color,
                  ),
                  const SizedBox(height: 3),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      tab.shortLabel ?? tab.label,
                      textScaler: MediaQuery.textScalerOf(context)
                          .clamp(maxScaleFactor: 1.3),
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.25,
                        letterSpacing: -.2,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavBar extends ConsumerWidget {
  const _NavBar({required this.condensed, required this.location});

  final bool condensed;
  final String location;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final width = MediaQuery.sizeOf(context).width;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final wide = width >= 1024 && scale <= 1.5;
    final spare = width - _tabsWidth(context);
    final text = Theme.of(context).textTheme;
    double measure(String label, TextStyle? style) => TextPainter.computeWidth(
      text: TextSpan(text: label, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    ).ceilToDouble();
    final brand = wide
        ? measure('Nyanim', _wordmarkStyle(context)) + Space.xs
        : 0;
    // Marque, synchronisation, compte et espaces entre les groupes.
    final fixed =
        3 * 44 +
        brand +
        (wide ? Space.xl + Space.lg + 2 * Space.sm : Space.xs + 3 * Space.xxs);
    final searchWidth =
        2 * Space.md + 18 + Space.xs + measure('Rechercher', text.labelMedium);
    final gutter = !wide
        ? Space.sm
        : spare >= fixed + 2 * Space.gutter + searchWidth + 4
        ? Space.gutter
        : Space.xl;
    final available = spare - fixed - 2 * gutter - 4;
    final compact = width < 700 || scale > 1.5 || available < 44;
    final searchLabel = wide && (compact || available >= searchWidth);
    final showShortcut =
        compact ||
        available >=
            searchWidth +
                Space.md +
                14 +
                measure(
                  kSearchShortcutLabel,
                  text.labelSmall?.copyWith(letterSpacing: .4),
                );

    // Le flou d'arrière-plan est le seul effet de l'interface qui se
    // recalcule dès que *n'importe quoi* bouge dessous — un défilement, un
    // survol de vignette. Deux économies : un sigma deux fois plus faible
    // (le coût y est proportionnel), et plus de flou du tout une fois la
    // barre condensée, où le fond est presque opaque et ne laisse de toute
    // façon rien transparaître.
    return ClipRect(
      // Garder le même sous-arbre préserve le focus au défilement.
      child: BackdropFilter(
        enabled: !condensed,
        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : Motion.base,
          curve: Motion.standard,
          height: AppShell.barHeight,
          decoration: BoxDecoration(
            color: p.canvas.withValues(alpha: condensed ? 0.96 : 0.86),
            border: Border(
              bottom: BorderSide(
                color: condensed ? p.hairline : Colors.transparent,
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Row(
              children: [
                _Wordmark(showName: wide),
                SizedBox(width: wide ? Space.xl : Space.xs),
                if (compact)
                  Expanded(child: _NavMenu(location: location))
                else ...[
                  for (final c in navCategories)
                    _NavLink(category: c, location: location),
                  const Spacer(),
                ],
                SizedBox(width: wide ? Space.lg : Space.xxs),
                if (searchLabel)
                  _SearchTrigger(showShortcut: showShortcut)
                else
                  ClayIconButton(
                    icon: Icons.search_rounded,
                    tooltip: 'Rechercher',
                    onPressed: () => showSearchOverlay(context),
                  ),
                SizedBox(width: wide ? Space.sm : Space.xxs),
                if (!ref.watch(localOnlyProvider)) ...[
                  const SyncIndicator(),
                  SizedBox(width: wide ? Space.sm : Space.xxs),
                ],
                const _AvatarMenu(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Mesurer le texte réel : un lien tronqué ou hors champ ne donne aucun
  // indice sur la rubrique active quand on agrandit la police.
  double _tabsWidth(BuildContext context) => navCategories.fold(
    0.0,
    (sum, c) =>
        sum +
        2 * Space.sm +
        Space.xxs +
        TextPainter.computeWidth(
          text: TextSpan(
            text: c.label,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        ),
  );
}

TextStyle? _wordmarkStyle(BuildContext context) =>
    Theme.of(context).textTheme.headlineSmall
        ?.copyWith(letterSpacing: 0.2, fontWeight: FontWeight.w700);

class _Wordmark extends StatelessWidget {
  const _Wordmark({required this.showName});

  final bool showName;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return ClayTappable(
      onTap: () => GoRouter.of(context).go('/home'),
      hoverLift: 0,
      semanticLabel: 'Nyanim — accueil',
      builder: (context, hovered, pressed) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox.square(
            dimension: 44,
            child: Center(child: BrandMark(width: 34)),
          ),
          if (showName) ...[
            const SizedBox(width: Space.xs),
            ExcludeSemantics(
              child: Text(
                'Nyanim',
                style: _wordmarkStyle(context)?.copyWith(
                  color: hovered
                      ? (p.isDark ? p.accentSoft : p.brand)
                      : p.textHigh,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _NavLink extends StatelessWidget {
  const _NavLink({required this.category, required this.location});

  final NavCategory category;
  final String location;

  Future<void> _navigate(BuildContext context) async {
    final focus = FocusManager.instance.primaryFocus;
    final fromKeyboard =
        focus?.context?.findAncestorWidgetOfExactType<_NavLink>() == this;
    context.go(category.location);
    if (fromKeyboard) {
      // Le Navigator de la nouvelle page prend le focus à la construction.
      // Garder Tab sur le lien activé pour continuer le parcours de la barre.
      await WidgetsBinding.instance.endOfFrame;
      if (context.mounted && focus?.context != null) focus!.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = category.isActive(location);
    return Padding(
      padding: const EdgeInsets.only(right: Space.xxs),
      child: TextButton(
        onPressed: () => _navigate(context),
        style: _navStyle(context, active),
        child: Semantics(
          selected: active,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.xs),
                child: Text(category.label),
              ),
              Positioned(
                bottom: 0,
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : Motion.fast,
                  curve: Motion.emphasized,
                  height: 3,
                  width: active ? Space.lg : 0,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primary,
                    borderRadius: Radii.rPill,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

ButtonStyle _navStyle(BuildContext context, bool active) {
  final p = context.palette;
  return TextButton.styleFrom(
    minimumSize: const Size(44, 44),
    visualDensity: VisualDensity.standard,
    padding: const EdgeInsets.symmetric(horizontal: Space.sm),
    textStyle: Theme.of(context).textTheme.labelLarge,
    foregroundColor: active ? p.textHigh : p.textMid,
    backgroundColor: active ? p.surfaceRaised : Colors.transparent,
    shape: const RoundedRectangleBorder(borderRadius: Radii.rMd),
  ).copyWith(side: _focusBorder(context));
}

WidgetStateProperty<BorderSide> _focusBorder(BuildContext context) =>
    WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? BorderSide(width: 2, color: Theme.of(context).colorScheme.primary)
          : BorderSide.none,
    );

class _NavMenu extends StatelessWidget {
  const _NavMenu({required this.location});

  final String location;

  @override
  Widget build(BuildContext context) {
    final active = navCategories.where((c) => c.isActive(location)).firstOrNull;
    final label = active?.shortLabel ?? active?.label ?? 'Menu';
    final description = 'Navigation : ${active?.label ?? 'Menu'}';
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: MenuAnchor(
        style: _menuStyle(context),
        menuChildren: [
          for (final c in navCategories)
            MenuItemButton(
              onPressed: () => context.go(c.location),
              style: ButtonStyle(side: _focusBorder(context)),
              trailingIcon: active == c
                  ? const Icon(Icons.check_rounded)
                  : null,
              child: Semantics(selected: active == c, child: Text(c.label)),
            ),
        ],
        builder: (context, controller, _) => TextButton(
          onPressed: () =>
              controller.isOpen ? controller.close() : controller.open(),
          style: _navStyle(context, true),
          child: Semantics(
            label: description,
            excludeSemantics: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = TextPainter.computeWidth(
                  text: TextSpan(
                    text: label,
                    style: DefaultTextStyle.of(context).style,
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                );
                const chevron = Icon(Icons.expand_more_rounded, size: 18);
                final fits = width + Space.xxs + 18 <= constraints.maxWidth;
                final row = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (fits)
                      Text(label)
                    else
                      Icon(active?.icon ?? Icons.menu_rounded, size: 20),
                    const SizedBox(width: Space.xxs),
                    chevron,
                  ],
                );
                return fits ? row : Tooltip(message: description, child: row);
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchTrigger extends StatelessWidget {
  const _SearchTrigger({required this.showShortcut});

  final bool showShortcut;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    return ClayTappable(
      onTap: () => showSearchOverlay(context),
      hoverLift: 1,
      semanticLabel: 'Rechercher',
      builder: (context, hovered, pressed) => ClaySurface(
        relief: ClayRelief.inset,
        depth: Depth.content,
        color: hovered ? p.surface : p.surfaceSunken,
        borderRadius: Radii.rPill,
        padding: const EdgeInsets.symmetric(
          horizontal: Space.md,
          vertical: Space.xs + 1,
        ),
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_rounded, size: 18, color: p.textMid),
              const SizedBox(width: Space.xs),
              Text(
                'Rechercher',
                style: Theme.of(context).textTheme.labelMedium
                    ?.copyWith(color: p.textMid),
              ),
              if (showShortcut) ...[
                const SizedBox(width: Space.md),
                ClayBadgeKey(label: kSearchShortcutLabel),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Rappel du raccourci clavier — sur bureau, c'est ce qui fait qu'on
/// n'utilise plus jamais la souris pour chercher.
class ClayBadgeKey extends StatelessWidget {
  const ClayBadgeKey({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: p.surfaceRaised,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.hairline),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: p.textMid, letterSpacing: 0.4),
      ),
    );
  }
}

MenuStyle _menuStyle(BuildContext context) => MenuStyle(
  backgroundColor: WidgetStatePropertyAll(context.palette.surfaceHigh),
  surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
  shape: const WidgetStatePropertyAll(
    RoundedRectangleBorder(borderRadius: Radii.rMd),
  ),
  padding: const WidgetStatePropertyAll(EdgeInsets.all(Space.xs)),
);

class _AvatarMenu extends ConsumerWidget {
  const _AvatarMenu();

  Widget _button(BuildContext context, String label, VoidCallback onPressed) {
    if (!AppShell.isPhone(context)) {
      return ClayIconButton(
        icon: Icons.person_rounded,
        tooltip: label,
        onPressed: onPressed,
      );
    }
    final p = context.palette;
    return IconButton(
      tooltip: label,
      onPressed: onPressed,
      padding: const EdgeInsets.all(6),
      icon: Container(
        width: 36,
        height: 36,
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: p.surfaceHigh,
          border: Border.all(color: p.galleryAccent, width: 1.5),
        ),
        child: Icon(
          Icons.person_rounded,
          size: 22,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(localOnlyProvider)) {
      return _button(
        context,
        'Profil local',
        () => AppShell.navigate(context, '/profile'),
      );
    }
    final p = context.palette;

    return MenuAnchor(
      style: _menuStyle(context),
      menuChildren: [
        _menuItem(
          context,
          Icons.person_outline_rounded,
          'Profil',
          () => AppShell.navigate(context, '/profile'),
        ),
        _menuItem(
          context,
          Icons.favorite_border_rounded,
          'Mes goûts',
          () => AppShell.navigate(context, '/settings/taste'),
        ),
        _menuItem(
          context,
          Icons.tune_rounded,
          'Paramètres',
          () => AppShell.navigate(context, '/settings'),
        ),
        Divider(color: p.hairline, height: Space.md),
        _menuItem(context, Icons.logout_rounded, 'Se déconnecter', () async {
          final status = ref.read(syncStatusProvider).asData?.value;
          if (status?.pending != 0) {
            final confirmed = await confirmPendingLogout(context, status);
            if (!context.mounted || !confirmed) return;
          }
          final result = await ref.read(authRepositoryProvider).logout();
          final failure = result.errorOrNull;
          if (context.mounted && failure != null) {
            ScaffoldMessenger.maybeOf(context)
                ?.showSnackBar(SnackBar(content: Text(failure.message)));
          }
        }, danger: true),
      ],
      builder: (context, controller, _) => _button(
        context,
        'Compte',
        () => controller.isOpen ? controller.close() : controller.open(),
      ),
    );
  }

  Widget _menuItem(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool danger = false,
  }) {
    final p = context.palette;
    final color = danger ? p.danger : p.textMid;

    return MenuItemButton(
      onPressed: onTap,
      leadingIcon: Icon(icon, size: 17, color: color),
      style: ButtonStyle(
        side: _focusBorder(context),
        shape: const WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: Radii.rSm),
        ),
        overlayColor: WidgetStatePropertyAll(p.surfaceRaised),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color),
      ),
    );
  }
}
