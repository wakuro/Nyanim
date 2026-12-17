import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../core/result.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/brand_mark.dart';
import '../../shared/widgets/clay/clay_button.dart';
import '../../shared/widgets/clay/clay_field.dart';
import '../../shared/widgets/clay/clay_surface.dart';
import '../../shared/widgets/spatial/ambient_backdrop.dart';
import 'account_gateway.dart';

class AuthForm extends StatefulWidget {
  const AuthForm({
    super.key,
    required this.registering,
    this.fromWelcome = false,
    required this.loading,
    required this.success,
    required this.failure,
    required this.onSubmit,
    required this.onChanged,
    required this.onSwitch,
  });

  final bool registering;
  final bool fromWelcome;
  final bool loading;
  final bool success;
  final AppFailure? failure;
  final void Function(
    String email,
    String password,
    String? name, {
    required bool useGuestChoices,
  })
  onSubmit;
  final VoidCallback onChanged;
  final VoidCallback onSwitch;

  @override
  State<AuthForm> createState() => _AuthFormState();
}

class _AuthFormState extends State<AuthForm> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  final _nameFocus = FocusNode();
  final _emailFocus = FocusNode();
  final _passwordFocus = FocusNode();
  final _confirmFocus = FocusNode();
  final _failureKey = GlobalKey();
  bool _obscure = true;
  bool _obscureConfirm = true;
  bool _validate = false;
  late bool _useGuestChoices = widget.fromWelcome;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    _nameFocus.dispose();
    _emailFocus.dispose();
    _passwordFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(AuthForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.success && !oldWidget.success) TextInput.finishAutofillContext();
    if (widget.failure != null && widget.failure != oldWidget.failure) {
      _reveal(() => _failureKey.currentContext);
    }
  }

  // Attendre que le message ait pris sa place avant de le faire défiler.
  void _reveal(BuildContext? Function() target) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = target();
      if (anchor != null) Scrollable.ensureVisible(anchor, alignment: 0.3);
    });
  }

  String? get _nameError => _name.text.trim().runes.length > 64
      ? 'Limitez le nom à 64 caractères.'
      : null;

  String? get _emailError {
    final email = _email.text.trim();
    if (email.isEmpty) return 'Saisissez votre adresse e-mail.';
    return RegExp(r'^[^\s@]+@[^\s@.]+(?:\.[^\s@.]+)+$').hasMatch(email)
        ? null
        : 'Adresse e-mail invalide';
  }

  String? get _passwordError {
    final length = _password.text.runes.length;
    if (length == 0) return 'Saisissez votre mot de passe.';
    if (widget.registering && length < 12) return 'Mot de passe trop court';
    if (length > 256) return 'Limitez le mot de passe à 256 caractères.';
    return null;
  }

  String? get _confirmError {
    if (!widget.registering || _confirm.text == _password.text) return null;
    if (_confirm.text.isEmpty) return 'Confirmez votre mot de passe.';
    return 'Les mots de passe ne correspondent pas.';
  }

  void _changed(String _) {
    if (widget.failure != null) widget.onChanged();
    if (_validate) setState(() {});
  }

  void _submit() {
    if (widget.loading || widget.success) return;
    final invalid = [
      if (_nameError != null) _nameFocus,
      if (_emailError != null) _emailFocus,
      if (_passwordError != null) _passwordFocus,
      if (_confirmError != null) _confirmFocus,
    ];
    setState(() => _validate = invalid.isNotEmpty);
    if (invalid.isNotEmpty) {
      invalid.first.requestFocus();
      _reveal(() => invalid.first.context);
      return;
    }
    final name = _name.text.trim();
    widget.onSubmit(
      _email.text.trim(),
      _password.text,
      name.isEmpty ? null : name,
      useGuestChoices: widget.registering && _useGuestChoices,
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final compact = MediaQuery.sizeOf(context).width < 460;
    return Scaffold(
      backgroundColor: p.canvas,
      body: AmbientBackdrop(
        tone: p.brand,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(Space.xs),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: ClaySurface(
                  depth: Depth.overlay,
                  color: p.surface,
                  borderRadius: Radii.rXl,
                  border: Border.all(color: p.hairline),
                  padding: EdgeInsets.all(compact ? Space.md : Space.xl),
                  child: AutofillGroup(
                    onDisposeAction: AutofillContextAction.cancel,
                    child: _fields(context, compact),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fields(BuildContext context, bool compact) {
    final text = Theme.of(context).textTheme;
    final register = widget.registering;
    final busy = widget.loading || widget.success;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const BrandMark(width: 44),
            const SizedBox(width: Space.sm),
            Flexible(
              child: Text(
                'Nyanim',
                style: compact ? text.titleMedium : text.headlineSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.lg),
        Semantics(
          header: true,
          child: Text(
            register ? 'Créer un compte' : 'Content de vous revoir',
            style: compact ? text.headlineSmall : text.headlineMedium,
          ),
        ),
        const SizedBox(height: Space.xs),
        Text(
          'Le compte est facultatif. Il synchronise votre suivi et vos plugins entre vos appareils. Vous pourrez importer votre profil local après la connexion.',
          style: text.bodyMedium,
        ),
        AccountGateway.serverButton(context, busy: busy),
        const SizedBox(height: Space.lg),
        if (register) ...[
          ClayTextField(
            key: const Key('register_display_name'),
            controller: _name,
            focusNode: _nameFocus,
            label: 'Nom affiché (facultatif)',
            icon: Icons.badge_outlined,
            autofocus: !compact,
            textInputAction: TextInputAction.next,
            autofillHints: const [AutofillHints.nickname],
            errorText: _validate ? _nameError : null,
            onChanged: _changed,
          ),
          const SizedBox(height: Space.md),
        ],
        ClayTextField(
          key: Key(register ? 'register_email' : 'login_email'),
          controller: _email,
          focusNode: _emailFocus,
          label: 'Adresse e-mail',
          icon: Icons.alternate_email_rounded,
          hintText: 'vous@exemple.fr',
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.username, AutofillHints.email],
          autocorrect: false,
          autofocus: !register && !compact,
          errorText: _validate ? _emailError : null,
          onChanged: _changed,
        ),
        const SizedBox(height: Space.md),
        _passwordField(),
        if (register) ...[
          const SizedBox(height: Space.xxs),
          Text('12 caractères minimum', style: text.bodyMedium),
          const SizedBox(height: Space.md),
          _passwordField(confirmation: true),
          Material(
            type: MaterialType.transparency,
            child: CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _useGuestChoices,
              title: const Text(
                'Reprendre ma langue et mes coups de cœur du profil invité',
              ),
              onChanged: busy
                  ? null
                  : (value) => setState(() => _useGuestChoices = value == true),
            ),
          ),
        ],
        if (widget.failure case final failure?) ...[
          const SizedBox(height: Space.md),
          Semantics(
            key: _failureKey,
            liveRegion: true,
            child: Text(
              _message(failure),
              style: text.bodyMedium?.copyWith(color: context.palette.danger),
            ),
          ),
        ],
        const SizedBox(height: Space.lg),
        if (busy)
          Center(
            child: CircularProgressIndicator.adaptive(
              semanticsLabel: register
                  ? 'Création du compte en cours'
                  : 'Connexion en cours',
            ),
          )
        else
          ClayButton(
            label: widget.failure != null
                ? 'Réessayer'
                : register
                ? 'Créer mon compte'
                : 'Se connecter',
            icon: compact ? null : Icons.arrow_forward_rounded,
            variant: ClayVariant.primary,
            expand: true,
            wrapLabel: true,
            onPressed: _submit,
          ),
        const SizedBox(height: Space.sm),
        ClayButton(
          label: register
              ? 'Déjà un compte ? Se connecter'
              : 'Pas encore de compte ? En créer un',
          variant: ClayVariant.ghost,
          expand: true,
          wrapLabel: true,
          onPressed: busy ? null : widget.onSwitch,
        ),
        TextButton(
          onPressed: busy ? null : () => context.go('/home'),
          child: const Text('Continuer sans compte'),
        ),
      ],
    );
  }

  Widget _passwordField({bool confirmation = false}) {
    final register = widget.registering;
    final last = !register || confirmation;
    final obscure = confirmation ? _obscureConfirm : _obscure;
    final label = confirmation ? 'la confirmation' : 'le mot de passe';
    return ClayTextField(
      key: Key(
        confirmation
            ? 'register_confirm_password'
            : register
            ? 'register_password'
            : 'login_password',
      ),
      controller: confirmation ? _confirm : _password,
      focusNode: confirmation ? _confirmFocus : _passwordFocus,
      label: confirmation ? 'Confirmer le mot de passe' : 'Mot de passe',
      icon: Icons.lock_outline_rounded,
      obscureText: obscure,
      keyboardType: TextInputType.visiblePassword,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: [
        register ? AutofillHints.newPassword : AutofillHints.password,
      ],
      textInputAction: last ? TextInputAction.done : TextInputAction.next,
      onSubmitted: (_) => last ? _submit() : _confirmFocus.requestFocus(),
      onChanged: _changed,
      errorText: !_validate
          ? null
          : confirmation
          ? _confirmError
          : _passwordError,
      trailing: ClayIconButton(
        variant: ClayVariant.ghost,
        size: 48,
        tooltip: obscure ? 'Afficher $label' : 'Masquer $label',
        icon: obscure ? Icons.visibility_rounded : Icons.visibility_off_rounded,
        onPressed: () => setState(() {
          if (confirmation) {
            _obscureConfirm = !_obscureConfirm;
          } else {
            _obscure = !_obscure;
          }
        }),
      ),
    );
  }
}

String _message(AppFailure error) {
  if (error.code == 'incompatible_server') return error.message;
  if (error.code == 'rate_limited' || error.statusCode == 429) {
    return 'Trop de tentatives. Patientez un moment avant de réessayer.';
  }
  if (error.code == 'email_taken' || error.statusCode == 409) {
    return 'Cette adresse est déjà utilisée. Connectez-vous ou choisissez une autre adresse.';
  }
  if (error.isAuthError || error.code == 'invalid_credentials') {
    if (error.message == 'Ce compte est désactivé.') return error.message;
    return 'Connexion refusée. Vérifiez votre adresse e-mail et votre mot de passe.';
  }
  if (error.statusCode == 422 || error.code == 'validation_error') {
    if (error.message.contains('mot de passe est trop courant')) {
      return 'Ce mot de passe est trop courant. Choisissez-en un autre.';
    }
    return 'Vérifiez le format de votre adresse e-mail, par exemple vous@exemple.fr.';
  }
  if (error.code == 'network_error') {
    // Le dépôt distingue déjà les délais et les certificats en français.
    if (error.message.contains('trop de temps') ||
        error.message.contains('certificat')) {
      return error.message;
    }
    return 'Serveur injoignable. Vérifiez votre connexion, puis réessayez.';
  }
  if (error.code == 'unknown_error' &&
      error.message.contains('enregistrer la session')) {
    return error.message;
  }
  return 'Le serveur n’a pas pu traiter votre demande. Réessayez dans un instant.';
}
