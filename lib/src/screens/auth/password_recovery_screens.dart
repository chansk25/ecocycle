import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import 'auth_navigation.dart';
import 'auth_validators.dart';
import 'auth_widgets.dart';

class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, this.email});
  final String? email;
  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  final _form = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email);
  bool _loading = false;
  String? _error;
  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    final email = _email.text.trim().toLowerCase();
    try {
      await AuthScope.of(context).sendRecoveryCode(email);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => OtpVerificationScreen(
            email: email,
            purpose: VerificationPurpose.passwordRecovery,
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
  Widget build(BuildContext context) => PopScope(
    canPop: !_loading,
    child: AuthLayout(
      title: 'Forgot password?',
      subtitle: 'Enter the email address linked to your account.',
      step: 1,
      onBack: _loading ? null : () => Navigator.of(context).pop(),
      children: [
        if (_error != null) AuthNotice(message: _error!, error: true),
        Form(
          key: _form,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          child: AuthField(
            label: 'Email address',
            hint: 'name@example.com',
            controller: _email,
            icon: Icons.mail_outline,
            validator: AuthValidators.email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            action: TextInputAction.done,
            onSubmitted: _send,
            enabled: !_loading,
          ),
        ),
        const SizedBox(height: 24),
        AuthSubmitButton(
          label: 'Send verification code',
          icon: Icons.send_outlined,
          loading: _loading,
          onPressed: _send,
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: _loading ? null : () => Navigator.of(context).pop(),
          child: const Text('Back to login'),
        ),
      ],
    ),
  );
}

class OtpVerificationScreen extends StatefulWidget {
  const OtpVerificationScreen({
    super.key,
    required this.email,
    required this.purpose,
  });
  final String email;
  final VerificationPurpose purpose;
  @override
  State<OtpVerificationScreen> createState() => _OtpVerificationScreenState();
}

class _OtpVerificationScreenState extends State<OtpVerificationScreen> {
  final _form = GlobalKey<FormState>();
  final _code = TextEditingController();
  Timer? _timer;
  DateTime _resendAt = DateTime.now().add(const Duration(seconds: 60));
  int _seconds = 60;
  bool _loading = false;
  String? _error;
  String? _notice;
  bool get _recovery => widget.purpose == VerificationPurpose.passwordRecovery;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final remaining = _resendAt.difference(DateTime.now()).inMilliseconds;
      if (mounted) {
        setState(
          () => _seconds = remaining <= 0 ? 0 : (remaining / 1000).ceil(),
        );
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    super.dispose();
  }

  Future<void> _verify() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
      _notice = null;
    });
    try {
      final profile = await AuthScope.of(context).verifyCode(
        email: widget.email,
        code: _code.text.trim(),
        purpose: widget.purpose,
      );
      if (!mounted) return;
      _code.clear();
      if (_recovery) {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => ResetPasswordScreen(email: widget.email),
          ),
        );
      } else if (profile != null) {
        openAccount(context, profile);
      } else {
        returnToLogin(
          context,
          email: widget.email,
          message: 'Email verified. You can now log in.',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _error = authErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _resend() async {
    if (_loading || _seconds > 0) return;
    setState(() {
      _loading = true;
      _error = null;
      _notice = null;
    });
    try {
      final auth = AuthScope.of(context);
      if (_recovery) {
        await auth.sendRecoveryCode(widget.email);
      } else {
        await auth.resendRegistrationCode(widget.email);
      }
      if (!mounted) return;
      _code.clear();
      setState(() {
        _resendAt = DateTime.now().add(const Duration(seconds: 60));
        _seconds = 60;
        _notice = 'A new code was requested. Check your inbox and spam folder.';
      });
    } catch (error) {
      if (mounted) setState(() => _error = authErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_loading,
    child: AuthLayout(
      title: _recovery ? 'Check your inbox' : 'Verify your email',
      subtitle: _recovery
          ? 'If an account exists, a verification code will arrive at the email address below.'
          : 'Enter the verification code sent to your email address.',
      step: _recovery ? 2 : null,
      onBack: _loading ? null : () => Navigator.of(context).pop(),
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.greenSoft,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.mark_email_unread_outlined,
                color: AppColors.green,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.email,
                  style: const TextStyle(
                    color: AppColors.ink,
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        if (_error != null) AuthNotice(message: _error!, error: true),
        if (_notice != null) AuthNotice(message: _notice!),
        Form(
          key: _form,
          child: AuthField(
            label: 'Verification code',
            controller: _code,
            icon: Icons.password_outlined,
            validator: AuthValidators.code,
            keyboardType: TextInputType.number,
            autofillHints: const [AutofillHints.oneTimeCode],
            fontSize: 26,
            textAlign: TextAlign.center,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(8),
            ],
            action: TextInputAction.done,
            onSubmitted: _verify,
            enabled: !_loading,
          ),
        ),
        const SizedBox(height: 24),
        AuthSubmitButton(
          label: 'Verify code',
          icon: Icons.verified_user_outlined,
          loading: _loading,
          onPressed: _verify,
        ),
        const SizedBox(height: 14),
        TextButton(
          onPressed: _loading || _seconds > 0 ? null : _resend,
          child: Text(
            _seconds > 0 ? 'Resend code in ${_seconds}s' : 'Resend code',
          ),
        ),
        TextButton(
          onPressed: _loading
              ? null
              : () => _recovery
                    ? Navigator.of(context).pop()
                    : returnToLogin(context, email: widget.email),
          child: Text(_recovery ? 'Use a different email' : 'Back to login'),
        ),
      ],
    ),
  );
}

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({super.key, required this.email});
  final String email;
  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  AuthService? _auth;
  bool _loading = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _auth = AuthScope.of(context);
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    unawaited(_auth?.cancelRecovery());
    super.dispose();
  }

  Future<void> _reset() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await _auth!.updateRecoveredPassword(_password.text);
      if (!mounted) return;
      _password.clear();
      _confirm.clear();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => PasswordResetSuccessScreen(email: widget.email),
        ),
        (_) => false,
      );
    } catch (error) {
      if (mounted) setState(() => _error = authErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_loading,
    child: AuthLayout(
      title: 'Set a new password',
      subtitle: 'Choose a new password for your EcoCycle account.',
      step: 3,
      onBack: _loading ? null : () => Navigator.of(context).pop(),
      children: [
        if (_error != null) AuthNotice(message: _error!, error: true),
        AutofillGroup(
          child: Form(
            key: _form,
            autovalidateMode: AutovalidateMode.onUserInteraction,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AuthField(
                  label: 'New password',
                  controller: _password,
                  icon: Icons.lock_outline,
                  password: true,
                  validator: AuthValidators.newPassword,
                  autofillHints: const [AutofillHints.newPassword],
                  enabled: !_loading,
                ),
                const SizedBox(height: 10),
                PasswordRequirements(controller: _password),
                const SizedBox(height: 20),
                AuthField(
                  label: 'Confirm new password',
                  controller: _confirm,
                  icon: Icons.lock_outline,
                  password: true,
                  action: TextInputAction.done,
                  onSubmitted: _reset,
                  enabled: !_loading,
                  validator: (value) => value == null || value.isEmpty
                      ? 'Confirm your password.'
                      : value != _password.text
                      ? 'Passwords do not match.'
                      : null,
                ),
                const SizedBox(height: 26),
                AuthSubmitButton(
                  label: 'Update password',
                  icon: Icons.check,
                  loading: _loading,
                  onPressed: _reset,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        TextButton(
          onPressed: _loading
              ? null
              : () => returnToLogin(context, email: widget.email),
          child: const Text('Cancel and return to login'),
        ),
      ],
    ),
  );
}

class PasswordResetSuccessScreen extends StatelessWidget {
  const PasswordResetSuccessScreen({super.key, required this.email});
  final String email;
  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Password updated',
    subtitle: 'Your password has been changed successfully.',
    children: [
      const SizedBox(height: 10),
      const Align(
        alignment: Alignment.centerLeft,
        child: CircleAvatar(
          radius: 36,
          backgroundColor: AppColors.greenSoft,
          child: Icon(
            Icons.check_circle_outline,
            color: AppColors.green,
            size: 40,
          ),
        ),
      ),
      const SizedBox(height: 32),
      FilledButton.icon(
        onPressed: () => returnToLogin(
          context,
          email: email,
          message: 'Log in with your new password.',
        ),
        icon: const Icon(Icons.login),
        label: const Text('Back to login'),
      ),
    ],
  );
}
