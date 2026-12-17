import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'auth_controller.dart';
import 'auth_form.dart';

class RegisterScreen extends ConsumerWidget {
  const RegisterScreen({super.key, this.fromWelcome = false});

  final bool fromWelcome;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(registerControllerProvider);
    final controller = ref.read(registerControllerProvider.notifier);
    return AuthForm(
      registering: true,
      fromWelcome: fromWelcome,
      loading: state is RegisterInProgress,
      success: state is RegisterSuccess,
      failure: state is RegisterFailed ? state.failure : null,
      onChanged: controller.clearError,
      onSubmit: controller.submit,
      onSwitch: () => GoRouter.of(context).go('/auth/login'),
    );
  }
}
