import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'auth_controller.dart';
import 'auth_form.dart';

class LoginScreen extends ConsumerWidget {
  const LoginScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(loginControllerProvider);
    final controller = ref.read(loginControllerProvider.notifier);
    return AuthForm(
      registering: false,
      loading: state is LoginInProgress,
      success: state is LoginSuccess,
      failure: state is LoginFailed ? state.failure : null,
      onChanged: controller.clearError,
      onSubmit: (email, password, _, {required useGuestChoices}) =>
          controller.submit(email, password),
      onSwitch: () => GoRouter.of(context).go('/auth/register'),
    );
  }
}
