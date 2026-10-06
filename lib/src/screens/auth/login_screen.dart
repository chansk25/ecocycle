import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../app_routes.dart';
import '../../models/app_models.dart';
import '../../services/auth_service.dart';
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
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  final _password = TextEditingController();
  bool _staff = false;
  bool _loading = false;
  String? _error;
  String? _unconfirmedEmail;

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
    subtitle: 'Sign in to your EcoCycle account.',
    children: [
      SegmentedButton<bool>(
        segments: const [
          ButtonSegment(
            value: false,
            icon: Icon(Icons.person_outline),
            label: Text('Customer'),
          ),
          ButtonSegment(
            value: true,
            icon: Icon(Icons.badge_outlined),
            label: Text('Staff'),
          ),
        ],
        selected: {_staff},
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(
          minimumSize: const Size(0, 48),
          selectedBackgroundColor: AppColors.greenSoft,
          selectedForegroundColor: AppColors.green,
          side: const BorderSide(color: AppColors.line),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onSelectionChanged: _loading
            ? null
            : (value) => setState(() {
                _staff = value.first;
                _error = null;
                _unconfirmedEmail = null;
              }),
      ),
      if (_staff) ...[
        const SizedBox(height: 14),
        const AuthNotice(
          message: 'Admin and collector accounts are issued by EcoCycle.',
        ),
      ] else
        const SizedBox(height: 24),
      if (widget.message != null) AuthNotice(message: widget.message!),
      if (_error != null) AuthNotice(message: _error!, error: true),
      if (_unconfirmedEmail != null) ...[
        OutlinedButton.icon(
          onPressed: _loading ? null : _verifyEmail,
          icon: const Icon(Icons.mark_email_read_outlined),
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
                icon: Icons.mail_outline,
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
                icon: Icons.lock_outline,
                password: true,
                validator: AuthValidators.loginPassword,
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
              AuthSubmitButton(
                label: 'Log in',
                icon: Icons.login,
                loading: _loading,
                onPressed: _login,
              ),
            ],
          ),
        ),
      ),
      if (!_staff) ...[
        const SizedBox(height: 24),
        const Divider(color: AppColors.line),
        const SizedBox(height: 16),
        const Text(
          'New to EcoCycle?',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.muted),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _loading
              ? null
              : () => Navigator.of(context).pushNamed(AppRoutes.register),
          icon: const Icon(Icons.person_add_outlined, size: 20),
          label: const Text('Create account'),
        ),
      ],
    ],
  );
}
