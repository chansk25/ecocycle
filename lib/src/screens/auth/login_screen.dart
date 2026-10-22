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

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, this.email, this.message});
  final String? email;
  final String? message;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  var _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  bool _staff = false;
  bool _remember = false;
  bool _loading = false;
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
    setState(() {
      _email.text = email;
      _remember = true;
      // A fresh form, so the filled email does not count as typing and the
      // empty password is not flagged before the person touches it.
      _form = GlobalKey<FormState>();
    });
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
      final profile = await auth.signIn(
        email,
        _password.text,
        rememberMe: _remember,
      );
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
      if (mounted) setState(() => _loading = false);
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
        child: Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AuthField(
                label: 'Email address',
                hint: 'name@example.com',
                controller: _email,
                icon: AppIcons.envelope,
                validator: AuthValidators.email,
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
                controller: _password,
                icon: AppIcons.lock,
                password: true,
                validator: AuthValidators.loginPassword,
                autofillHints: const [AutofillHints.password],
                action: TextInputAction.done,
                onSubmitted: _login,
                enabled: !_loading,
              ),
              const SizedBox(height: 6),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  InkWell(
                    key: const Key('remember-me'),
                    borderRadius: BorderRadius.circular(AppRadii.sm),
                    onTap: _loading
                        ? null
                        : () => setState(() => _remember = !_remember),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Checkbox(
                          value: _remember,
                          onChanged: _loading
                              ? null
                              : (value) =>
                                    setState(() => _remember = value ?? false),
                        ),
                        const Flexible(
                          child: Padding(
                            padding: EdgeInsets.only(right: 8),
                            child: Text(
                              'Remember me for 30 days',
                              style: TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _loading
                        ? null
                        : () => Navigator.of(context).pushNamed(
                            AppRoutes.forgotPassword,
                            arguments: _email.text.trim(),
                          ),
                    child: const Text('Forgot password?'),
                  ),
                ],
              ),
              _reveal(
                context,
                _remember,
                const Padding(
                  padding: EdgeInsets.only(left: 12, bottom: 4),
                  child: Text(
                    'Stays signed in on this device while you keep using '
                    'EcoCycle. Unused for 30 days, it signs out. Do not use on '
                    'a shared phone.',
                    style: TextStyle(color: AppColors.muted, fontSize: 12),
                  ),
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
      _reveal(
        context,
        !_staff,
        Padding(
          padding: const EdgeInsets.only(top: 22),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'New to EcoCycle?',
                style: TextStyle(color: AppColors.muted),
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
      decoration: BoxDecoration(
        color: const Color(0xFFECF3F0),
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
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
                ),
              ),
            ),
            Row(
              children: [
                _modeButton(
                  'Customer',
                  AppIcons.user,
                  false,
                  compact: constraints.maxWidth < 320,
                ),
                _modeButton(
                  'Staff',
                  AppIcons.idCard,
                  true,
                  compact: constraints.maxWidth < 320,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeButton(
    String label,
    IconData icon,
    bool value, {
    required bool compact,
  }) => Expanded(
    child: TextButton(
      onPressed: enabled ? () => onChanged(value) : null,
      style: TextButton.styleFrom(
        minimumSize: const Size.fromHeight(44),
        padding: EdgeInsets.zero,
        foregroundColor: staff == value ? Colors.white : AppColors.ink,
        disabledForegroundColor: AppColors.muted,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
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
