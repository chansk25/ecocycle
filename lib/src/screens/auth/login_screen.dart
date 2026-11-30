import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import 'auth_navigation.dart';
import 'auth_validators.dart';
import 'auth_widgets.dart';
import 'password_recovery_screens.dart';
import 'collector_activation_page.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.email, this.message});
  final String? email;
  final String? message;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  bool _staff = false;
  bool _loading = false;
  int _editingRevision = 0;
  String? _error;
  String? _unconfirmedEmail;

  bool _lookedUpEmail = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_lookedUpEmail) return;
    _lookedUpEmail = true;
    if (widget.email == null) _fillRememberedEmail(AuthScope.of(context));
  }

  Future<void> _fillRememberedEmail(AuthService auth) async {
    final email = await auth.rememberedEmail();
    if (!mounted || email == null || _email.text.isNotEmpty) return;
    // The controller updates the email without replacing the password editor,
    // its FocusNode, selection or the browser's text-input connection.
    _email.text = email;
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _unconfirmedEmail = null;
    });
    final auth = AuthScope.of(context);
    final email = _email.text.trim().toLowerCase();
    try {
      final profile = await auth.signIn(email, _password.text);
      if (!mounted) return;
      if (_staff == (profile.role == LoginRole.customer)) {
        await auth.signOut();
        if (!mounted) return;
        setState(
          () => _error = _staff
              ? 'This is a customer account. Select Customer to sign in.'
              : 'This is a staff account. Select Staff to sign in.',
        );
        return;
      }
      TextInput.finishAutofillContext();
      _password.clear();
      openAccount(context, profile);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = authErrorMessage(error);
        if (error is AuthException && error.code == 'email_not_confirmed') {
          _unconfirmedEmail = email;
        }
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          // Chrome may retain an inactive autofill editor after a visible
          // password was disabled during sign-in. Renew only the native
          // editors on failure; AuthField still owns visibility and focus,
          // and these controllers retain the entered credentials.
          if (_error != null) _editingRevision++;
        });
      }
    }
  }

  Future<void> _verifyEmail() async {
    if (_loading || _unconfirmedEmail == null) return;
    final email = _unconfirmedEmail!;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await AuthScope.of(context).resendRegistrationCode(email);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => OtpVerificationScreen(
            email: email,
            purpose: VerificationPurpose.registration,
          ),
        ),
      );
    } catch (error) {
      if (mounted) setState(() => _error = authErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Welcome back',
    subtitle: _staff
        ? 'Sign in to manage EcoCycle operations.'
        : 'Sign in to continue your EcoCycle journey.',
    focused: true,
    animateSubtitle: true,
    children: [
      _LoginModeToggle(
        staff: _staff,
        enabled: !_loading,
        onChanged: (staff) => setState(() {
          _staff = staff;
          _error = null;
          _unconfirmedEmail = null;
        }),
      ),
      const SizedBox(height: 18),
      _reveal(
        context,
        _staff,
        const AuthNotice(
          message: 'Admin and collector accounts are issued by EcoCycle.',
        ),
      ),
      if (widget.message != null) AuthNotice(message: widget.message!),
      if (_error != null) AuthNotice(message: _error!, error: true),
      if (_unconfirmedEmail != null) ...[
        OutlinedButton.icon(
          onPressed: _loading ? null : _verifyEmail,
          icon: const Icon(AppIcons.envelopeOpen),
          label: const Text('Verify email address'),
        ),
        const SizedBox(height: 16),
      ],
      AutofillGroup(
        key: const ValueKey('login-autofill'),
        child: Form(
          key: _form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                label: 'Email address',
                editingRevision: _editingRevision,
                hint: 'name@example.com',
                controller: _email,
                icon: AppIcons.envelope,
                validator: AuthValidators.email,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                keyboardType: TextInputType.emailAddress,
                autofillHints: const [
                  AutofillHints.username,
                  AutofillHints.email,
                ],
                enabled: !_loading,
              ),
              const SizedBox(height: 18),
              AuthField(
                label: 'Password',
                editingRevision: _editingRevision,
                controller: _password,
                icon: AppIcons.lock,
                password: true,
                validator: AuthValidators.loginPassword,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                autofillHints: const [AutofillHints.password],
                action: TextInputAction.done,
                onSubmitted: _login,
                enabled: !_loading,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _loading
                      ? null
                      : () => Navigator.of(context).pushNamed(
                          AppRoutes.forgotPassword,
                          arguments: _email.text.trim(),
                        ),
                  child: const Text('Forgot password?'),
                ),
              ),
              const SizedBox(height: 10),
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  begin: AppColors.green,
                  end: _staff ? AppColors.blue : AppColors.green,
                ),
                duration: MediaQuery.of(context).disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 240),
                builder: (context, color, _) => AuthSubmitButton(
                  label: 'Log in',
                  icon: AppIcons.logIn,
                  loading: _loading,
                  onPressed: _login,
                  backgroundColor: color,
                ),
              ),
            ],
          ),
        ),
      ),
      if (_staff)
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: OutlinedButton.icon(
            onPressed: _loading
                ? null
                : () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const CollectorActivationPage(),
                    ),
                  ),
            icon: const Icon(Icons.mark_email_read_outlined),
            label: const Text('Activate collector account'),
          ),
        ),
      _reveal(
        context,
        !_staff,
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'New to EcoCycle?',
                style: TextStyle(color: context.colors.muted),
              ),
              TextButton(
                onPressed: _loading
                    ? null
                    : () => Navigator.of(context).pushNamed(AppRoutes.register),
                child: const Text('Create account'),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _reveal(BuildContext context, bool visible, Widget child) {
    if (MediaQuery.of(context).disableAnimations) {
      return visible ? child : const SizedBox.shrink();
    }
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeInOutCubic,
      alignment: Alignment.topCenter,
      child: visible ? child : const SizedBox.shrink(),
    );
  }
}

class _LoginModeToggle extends StatelessWidget {
  const _LoginModeToggle({
    required this.staff,
    required this.enabled,
    required this.onChanged,
  });

  final bool staff;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.of(context).disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return Container(
      height: 52,
      padding: const EdgeInsets.all(4),
      // An inset track with a sliding thumb, like a system segmented control.
      decoration: BoxDecoration(
        color: Theme.of(context).brightness == Brightness.dark
            ? Colors.white.withValues(alpha: .07)
            : context.colors.ink.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            AnimatedPositioned(
              duration: duration,
              curve: Curves.easeInOutCubic,
              left: staff ? constraints.maxWidth / 2 : 0,
              width: constraints.maxWidth / 2,
              top: 0,
              bottom: 0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: staff ? AppColors.blue : AppColors.green,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  boxShadow: AppShadows.pressed,
                ),
              ),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _modeButton(
                  context,
                  'Customer',
                  AppIcons.user,
                  false,
                  compact: constraints.maxWidth < 260,
                ),
                _modeButton(
                  context,
                  'Staff',
                  AppIcons.idCard,
                  true,
                  compact: constraints.maxWidth < 260,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeButton(
    BuildContext context,
    String label,
    IconData icon,
    bool value, {
    required bool compact,
  }) => Expanded(
    child: TextButton(
      onPressed: enabled ? () => onChanged(value) : null,
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        padding: EdgeInsets.zero,
        foregroundColor: staff == value ? Colors.white : context.colors.ink,
        disabledForegroundColor: context.colors.muted,
        textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact) ...[Icon(icon, size: 19), const SizedBox(width: 7)],
            Text(label),
          ],
        ),
      ),
    ),
  );
}
