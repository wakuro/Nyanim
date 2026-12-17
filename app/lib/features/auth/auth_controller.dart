import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/di/providers.dart';
import '../../core/result.dart';
import '../../domain/usecases/login_usecase.dart';
import '../../domain/usecases/register_usecase.dart';

sealed class LoginState {
  const LoginState();
}

class LoginIdle extends LoginState {
  const LoginIdle();
}

class LoginInProgress extends LoginState {
  const LoginInProgress();
}

class LoginSuccess extends LoginState {
  const LoginSuccess(this.needsOnboarding);
  final bool needsOnboarding;
}

class LoginFailed extends LoginState {
  const LoginFailed(this.failure);
  final AppFailure failure;
  String get message => failure.message;
}

class LoginController extends StateNotifier<LoginState> {
  LoginController(this._useCase, this._ref) : super(const LoginIdle());

  final LoginUseCase _useCase;
  final Ref _ref;

  void clearError() {
    if (state is LoginFailed) state = const LoginIdle();
  }

  Future<void> submit(String email, String password) async {
    if (state is LoginInProgress || state is LoginSuccess) return;
    state = const LoginInProgress();
    final result = await _useCase(email, password);
    if (!mounted) return;
    state = result.when(
      ok: (value) {
        _ref.read(needsOnboardingProvider.notifier).state = value.$3;
        return LoginSuccess(value.$3);
      },
      err: LoginFailed.new,
    );
  }
}

final loginUseCaseProvider = Provider<LoginUseCase>((ref) {
  return LoginUseCase(ref.watch(authRepositoryProvider));
});

final loginControllerProvider =
    StateNotifierProvider.autoDispose<LoginController, LoginState>((ref) {
      return LoginController(ref.watch(loginUseCaseProvider), ref);
    });

// ── Register ───────────────────────────────────────────────────────────────

sealed class RegisterState {
  const RegisterState();
}

class RegisterIdle extends RegisterState {
  const RegisterIdle();
}

class RegisterInProgress extends RegisterState {
  const RegisterInProgress();
}

class RegisterSuccess extends RegisterState {
  const RegisterSuccess(this.needsOnboarding);
  final bool needsOnboarding;
}

class RegisterFailed extends RegisterState {
  const RegisterFailed(this.failure);
  final AppFailure failure;
  String get message => failure.message;
}

class RegisterController extends StateNotifier<RegisterState> {
  RegisterController(this._useCase, this._ref) : super(const RegisterIdle());

  final RegisterUseCase _useCase;
  final Ref _ref;

  void clearError() {
    if (state is RegisterFailed) state = const RegisterIdle();
  }

  Future<void> submit(
    String email,
    String password,
    String? displayName, {
    bool useGuestChoices = false,
  }) async {
    if (state is RegisterInProgress || state is RegisterSuccess) return;
    state = const RegisterInProgress();
    final result = await _useCase(
      email,
      password,
      displayName,
      useGuestChoices: useGuestChoices,
    );
    // Le formulaire peut être démonté pendant l'appel réseau : écrire l'état
    // d'un notifier déjà disposé lève.
    if (!mounted) return;
    state = result.when(
      ok: (value) {
        // C'est cette valeur que le routeur lit pour envoyer — ou non — vers
        // l'onboarding juste après la création du compte.
        _ref.read(needsOnboardingProvider.notifier).state = value.$3;
        return RegisterSuccess(value.$3);
      },
      err: RegisterFailed.new,
    );
  }
}

final registerUseCaseProvider = Provider<RegisterUseCase>((ref) {
  return RegisterUseCase(ref.watch(authRepositoryProvider));
});

final registerControllerProvider =
    StateNotifierProvider.autoDispose<RegisterController, RegisterState>((ref) {
      return RegisterController(ref.watch(registerUseCaseProvider), ref);
    });
