import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';

class OnboardingSelection {
  const OnboardingSelection({
    this.preferredLangs = const ['vostfr'],
    this.preferredResolutions = const ['1080p'],
    this.dataSaver = false,
    this.submitting = false,
    this.error,
    this.done = false,
  });

  final List<String> preferredLangs;
  final List<String> preferredResolutions;
  final bool dataSaver;
  final bool submitting;
  final String? error;
  final bool done;

  OnboardingSelection copyWith({
    List<String>? preferredLangs,
    List<String>? preferredResolutions,
    bool? dataSaver,
    bool? submitting,
    String? error,
    bool? done,
  }) {
    return OnboardingSelection(
      preferredLangs: preferredLangs ?? this.preferredLangs,
      preferredResolutions: preferredResolutions ?? this.preferredResolutions,
      dataSaver: dataSaver ?? this.dataSaver,
      submitting: submitting ?? this.submitting,
      error: error,
      done: done ?? this.done,
    );
  }
}

class OnboardingController extends StateNotifier<OnboardingSelection> {
  OnboardingController(this._ref) : super(const OnboardingSelection());

  final Ref _ref;

  void setLangs(List<String> langs) =>
      state = state.copyWith(preferredLangs: langs);

  void setResolutions(List<String> resolutions) =>
      state = state.copyWith(preferredResolutions: resolutions);

  void setDataSaver(bool value) => state = state.copyWith(dataSaver: value);

  Future<void> submit() async {
    if (state.submitting) return;
    state = state.copyWith(submitting: true, error: null);
    final result = await _ref
        .read(settingsRepositoryProvider)
        .completeOnboarding(
          preferredLangs: state.preferredLangs,
          preferredResolutions: state.preferredResolutions,
          dataSaver: state.dataSaver,
        );
    if (!mounted) return;
    state = result.when(
      ok: (_) {
        _ref.read(needsOnboardingProvider.notifier).state = false;
        return state.copyWith(submitting: false, done: true);
      },
      err: (e) => state.copyWith(submitting: false, error: e.message),
    );
  }
}

final onboardingControllerProvider =
    StateNotifierProvider.autoDispose<
      OnboardingController,
      OnboardingSelection
    >((ref) => OnboardingController(ref));
