import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/di/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/first_run_store.dart';
import '../../domain/entities/anime.dart';
import '../../domain/series.dart';
import '../../domain/title_search.dart';
import '../../shared/widgets/brand_mark.dart';
import '../../shared/widgets/media/smart_image.dart';
import '../home/home_controller.dart';
import '../settings/playback_cache.dart';
import '../taste/taste_controller.dart';
import 'first_run_library.dart';

part 'first_run_choices.dart';

class FirstRunScreen extends ConsumerStatefulWidget {
  const FirstRunScreen({super.key});

  @override
  ConsumerState<FirstRunScreen> createState() => _FirstRunState();
}

class _FirstRunState extends ConsumerState<FirstRunScreen> {
  int step = 0;
  String language = 'vostfr';
  final chosen = <String, AnimeCard>{};
  bool saving = false;
  bool get connected => ref.watch(accountSessionProvider) != null;

  static const titles = [
    'Tu préfères la VOSTFR ou la VF ?',
    'Tes coups de cœur',
    'Retrouve ton suivi',
  ];
  static const descriptions = [
    'Choisis ta langue de lecture préférée. Si elle manque, Nyanim essaiera l’autre version.',
    'Choisis 3 à 5 œuvres déjà vues et aimées. Elles rejoindront les « Terminés » de ta bibliothèque et guideront tes recommandations.',
    'Avec un compte, ta bibliothèque et tes reprises te suivent d’un appareil à l’autre.',
  ];
  static const welcome = [
    'Bienvenue\nsur Nyanim',
    'À toi de choisir',
    'À chacun\nson écran',
  ];

  void move(int delta) {
    if (saving || step + delta < 0 || step + delta > 2) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => step += delta);
  }

  Future<void> finish([String? route]) async {
    if (saving || chosen.length < 3) return;
    setState(() => saving = true);
    try {
      final profile = ref.read(profileKeyProvider);
      final session = ref.read(accountSessionProvider);
      final selection = chosen.values.toList();
      if (session != null) {
        await FirstRunStore.submit(
          ref.read(apiClientProvider).dio,
          language,
          selection.map((card) => card.id),
        );
        if (!mounted) return;
      }
      await FirstRunStore.save(profile, language, selection);
      if (!mounted) return;
      // La navigation vers le compte peut continuer pendant l'ouverture du
      // fichier invité. Le profil reprendra l'import en cas d'interruption.
      if (route == null) {
        ref.invalidate(firstRunLibraryProvider);
        await ref.read(firstRunLibraryProvider.future);
        if (!mounted) return;
      }
      if (session != null) {
        await ref.read(tokenStorageProvider).finishOnboarding(session);
        if (!mounted) return;
      }
      ref.invalidate(heroTasteProvider);
      ref.invalidate(playbackCacheProvider);
      ref.read(needsOnboardingProvider.notifier).state = false;
      if (route != null) {
        context.go(
          route,
          extra: route == '/auth/register' ? RegistrationOrigin.welcome : null,
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enregistrement impossible. Réessaie dans un instant.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final total = connected ? 2 : 3;
    final size = MediaQuery.sizeOf(context);
    final wide =
        size.width >= 900 &&
        size.height >= 510 &&
        MediaQuery.textScalerOf(context).scale(16) <= 24;
    final heroHeight = math.min(size.height * .47, 430.0);
    final header = _Header(
      step: step,
      total: total,
      back: () => move(-1),
      wide: wide,
    );
    final title = Text(
      wide && step == 0 ? 'Tu préfères la\nVOSTFR ou la VF ?' : titles[step],
      textAlign: !wide && step == 2 ? TextAlign.center : TextAlign.start,
      style: TextStyle(
        fontSize: wide ? 38 : 32,
        height: 1.13,
        fontWeight: FontWeight.w800,
        letterSpacing: -1.45,
        color: p.textHigh,
      ),
    );
    final description = Text(
      descriptions[step],
      textAlign: step == 2 ? TextAlign.center : TextAlign.start,
      style: TextStyle(fontSize: 15, height: 1.5, color: p.textMid),
    );
    final next = FilledButton.icon(
      onPressed: saving || step == 1 && chosen.length < 3
          ? null
          : step == 1 && total == 2
          ? finish
          : () => move(1),
      style: _buttonStyle(context),
      icon: const Icon(Icons.arrow_forward_rounded, size: 19),
      label: Text(step == 1 && total == 2 ? 'Terminer' : 'Continuer'),
    );
    final small =
        MediaQuery.textScalerOf(context).scale(16) > 20 || size.width < 350;
    final count = Text(
      '${chosen.length} œuvre${chosen.length > 1 ? 's choisies' : ' choisie'}',
      semanticsLabel: '${chosen.length} sur 5 œuvres choisies',
      style: const TextStyle(fontWeight: FontWeight.w700),
    );
    final footer = Padding(
      padding: EdgeInsets.symmetric(vertical: wide ? 22 : 14),
      child: step == 0
          ? next
          : small
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [count, const SizedBox(height: 6), next],
            )
          : Row(
              children: [
                Expanded(child: count),
                const SizedBox(width: 8),
                SizedBox(
                  width: wide ? 176 : math.min(200, size.width * .5),
                  child: next,
                ),
              ],
            ),
    );
    final stacked =
        !wide &&
        (size.height < 510 ||
            MediaQuery.viewInsetsOf(context).bottom > 0 ||
            small);
    final contents = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!wide && step == 0)
          SizedBox(height: math.max(76, heroHeight - 153)),
        if (!wide && step == 2) _Fan(chosen.values.take(3).toList()),
        title,
        if (!wide) ...[const SizedBox(height: 12), description],
        SizedBox(height: wide ? 32 : 20),
        if (step == 0)
          for (final lang in ['vostfr', 'vf'])
            _Language(
              lang: lang,
              selected: language == lang,
              onTap: () => setState(() => language = lang),
            ),
        if (step == 1)
          _Choices(wide: wide, chosen: chosen, changed: () => setState(() {})),
        if (step == 2) ...[
          FilledButton.icon(
            style: _buttonStyle(context),
            onPressed: saving ? null : () => finish('/auth/register'),
            icon: const Icon(Icons.cloud_outlined, size: 20),
            label: const Text('Créer un compte', textAlign: TextAlign.center),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 52),
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              backgroundColor: p.surfaceRaised,
              foregroundColor: p.textHigh,
              side: BorderSide(color: p.hairline),
            ),
            onPressed: saving ? null : finish,
            child: const Text(
              'Continuer sans compte',
              textAlign: TextAlign.center,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Sans compte, ton suivi reste sur cet appareil.',
              textAlign: TextAlign.center,
              style: TextStyle(color: p.textMid),
            ),
          ),
          TextButton(
            onPressed: saving ? null : () => finish('/auth/login'),
            child: const Text(
              'J’ai déjà un compte',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ],
    );
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            key: ValueKey(step),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                header,
                contents,
                if (step < 2 && (wide && step == 0 || stacked)) footer,
                if (total == 2)
                  TextButton(
                    onPressed: saving
                        ? null
                        : () async {
                            final result = await ref
                                .read(authRepositoryProvider)
                                .logout();
                            if (!context.mounted || !result.isErr) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Déconnexion impossible. Réessaie dans un instant.',
                                ),
                              ),
                            );
                          },
                    child: const Text('Revenir au profil invité'),
                  ),
                if (step == 2) const SizedBox(height: 24),
              ],
            ),
          ),
        ),
        if (!stacked && (step == 1 || !wide && step == 0)) ...[
          Divider(height: 1, color: p.hairline),
          footer,
        ],
      ],
    );
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) move(-1);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () => move(-1),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: p.canvas,
            body: Stack(
              children: [
                if (wide)
                  Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    width: size.width * .47,
                    child: _WideArt(
                      title: welcome[step],
                      description: descriptions[step],
                    ),
                  ),
                if (!wide && step == 0)
                  Positioned(
                    left: 0,
                    top: 0,
                    right: 0,
                    height: heroHeight + MediaQuery.paddingOf(context).top,
                    child: _Art(wide: false),
                  ),
                SafeArea(
                  child: Align(
                    alignment: wide
                        ? Alignment.centerRight
                        : Alignment.topCenter,
                    child: SizedBox(
                      width: wide ? size.width * .56 : 560,
                      child: Padding(
                        padding: wide
                            ? EdgeInsets.fromLTRB(
                                math.max(18, size.width * .062),
                                step == 1
                                    ? 34
                                    : math.max(30, (size.height - 480) * .45),
                                math.max(48, size.width * .052),
                                0,
                              )
                            : const EdgeInsets.symmetric(horizontal: 20),
                        child: body,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

ButtonStyle _buttonStyle(BuildContext context) => FilledButton.styleFrom(
  minimumSize: const Size(0, 52),
  backgroundColor: context.palette.galleryAccent,
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
  textStyle: Theme.of(context).textTheme.labelLarge
      ?.copyWith(fontSize: 16, fontWeight: FontWeight.w700),
);

class _Mark extends StatelessWidget {
  const _Mark({required this.overlay});
  final bool overlay;
  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const BrandMark(width: 36),
        const SizedBox(width: 8),
        Text(
          'Nyanim',
          style: TextStyle(
            color: overlay ? Colors.white : context.palette.textHigh,
            fontSize: 23,
            letterSpacing: -1,
            fontWeight: FontWeight.w800,
            shadows: overlay
                ? const [Shadow(blurRadius: 6, color: Colors.black)]
                : null,
          ),
        ),
      ],
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header({
    required this.step,
    required this.total,
    required this.back,
    required this.wide,
  });
  final int step, total;
  final VoidCallback back;
  final bool wide;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: wide ? 0 : 12, bottom: wide ? 12 : 18),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (step > 0 && wide)
          TextButton.icon(
            onPressed: back,
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
            label: const Text('Retour'),
          ),
        if (step > 0 && !wide)
          IconButton.filledTonal(
            tooltip: 'Retour',
            onPressed: back,
            icon: const Icon(Icons.chevron_left_rounded),
          ),
        if (!wide) Flexible(child: _Mark(overlay: step == 0)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Text(
            wide ? 'ÉTAPE ${step + 1} SUR $total' : '${step + 1} / $total',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: wide ? 12 : 14,
              color: wide
                  ? context.palette.galleryAccent
                  : step == 0
                  ? Colors.white
                  : context.palette.textHigh,
              shadows: step == 0 && !wide
                  ? const [Shadow(color: Colors.black, blurRadius: 5)]
                  : null,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Art extends StatelessWidget {
  const _Art({required this.wide});
  final bool wide;
  @override
  Widget build(BuildContext context) {
    final bg = context.palette.canvas;
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/welcome/${wide ? 'wide' : 'phone'}.webp',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black38,
                Colors.transparent,
                bg.withValues(alpha: .02),
                bg,
              ],
              stops: [0, .24, wide ? .36 : .52, 1],
            ),
          ),
        ),
        if (wide)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [bg.withValues(alpha: 0), bg],
                stops: const [.36, 1],
              ),
            ),
          ),
      ],
    );
  }
}

class _WideArt extends StatelessWidget {
  const _WideArt({required this.title, required this.description});
  final String title, description;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      const _Art(wide: true),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(40, 40, 80, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const _Mark(overlay: true),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 43,
                            height: 1.05,
                            letterSpacing: -1.8,
                            color: context.palette.textHigh,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 17,
                            height: 1.45,
                            color: context.palette.textHigh,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ],
  );
}

class _Language extends StatelessWidget {
  const _Language({
    required this.lang,
    required this.selected,
    required this.onTap,
  });
  final String lang;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final vf = lang == 'vf';
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? p.surface : Colors.transparent,
          shape: RoundedRectangleBorder(
            side: BorderSide(color: selected ? p.galleryAccent : p.hairline),
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
              child: Row(
                children: [
                  Icon(
                    vf
                        ? Icons.graphic_eq_rounded
                        : Icons.closed_caption_outlined,
                    size: 26,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          lang.toUpperCase(),
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          vf
                              ? 'Audio en français'
                              : 'Audio original, sous-titres français',
                          style: TextStyle(fontSize: 13, color: p.textMid),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    color: selected ? p.galleryAccent : p.textMid,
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
