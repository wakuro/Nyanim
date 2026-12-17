import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/di/providers.dart';
import '../../core/config/app_config.dart';
import '../../data/sources/plugins.dart';
import '../../shared/widgets/brand_mark.dart';

/// Les versions autonomes ne pointent vers aucun service par défaut.
/// L'adresse est choisie avant de demander le moindre identifiant.
class AccountGateway extends ConsumerStatefulWidget {
  const AccountGateway({
    super.key,
    required this.register,
    required this.child,
  });
  final bool register;
  final Widget child;
  static Widget serverButton(BuildContext context, {required bool busy}) {
    final gateway = context.findAncestorStateOfType<_GatewayState>();
    if (gateway == null) return const SizedBox.shrink();
    final url = gateway.ref.read(appConfigProvider).apiBaseUrl;
    if (AppConfig.fromEnvironment().hasAccountServer) return Text(url);
    return TextButton.icon(
      icon: const Icon(Icons.edit_outlined, size: 16),
      label: Text(url),
      onPressed: busy ? null : () => gateway.edit(url),
    );
  }

  @override
  ConsumerState<AccountGateway> createState() => _GatewayState();
}

class _GatewayState extends ConsumerState<AccountGateway> {
  final address = TextEditingController();
  String? error;
  bool busy = false;
  bool editing = false;

  void edit(String url) {
    address.text = url;
    setState(() => editing = true);
  }

  @override
  void dispose() {
    address.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final url = apiOrigin(address.text);
      if (Uri.parse(url).host.endsWith('.invalid')) {
        throw const FormatException('Adresse de serveur invalide.');
      }
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString('account.server', url)) {
        throw StateError('Adresse non enregistrée');
      }
      if (!mounted) return;
      if (url == ref.read(appConfigProvider).apiBaseUrl) {
        setState(() {
          busy = false;
          editing = false;
          error = null;
        });
        return;
      }
      ref.read(selectAccountServerProvider)(url, (
        route: widget.register ? '/auth/register' : '/auth/login',
        origin:
            !editing &&
                widget.register &&
                GoRouterState.of(context).extra == RegistrationOrigin.welcome
            ? RegistrationOrigin.welcome
            : null,
      ));
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = e is FormatException
              ? e.message
              : 'Impossible de conserver cette adresse.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(appConfigProvider).hasAccountServer && !editing) {
      return widget.child;
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: BrandMark(width: 56),
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Serveur de compte',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    editing
                        ? 'Indique l’adresse de ton serveur Nyanim. Chaque serveur conserve ses propres comptes.'
                        : 'Aucun serveur public n’est configuré. Si tu disposes d’un serveur Nyanim, indique son adresse pour synchroniser ton suivi.',
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: address,
                    enabled: !busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    onSubmitted: (_) => connect(),
                    decoration: InputDecoration(
                      labelText: 'Adresse HTTPS',
                      hintText: 'https://…',
                      errorText: error,
                      errorMaxLines: 4,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: busy ? null : connect,
                    child: const Text(
                      'Utiliser ce serveur',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => context.go('/home'),
                    child: const Text(
                      'Continuer sans compte',
                      textAlign: TextAlign.center,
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
