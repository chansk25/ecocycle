import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import 'auth_navigation.dart';
import 'auth_validators.dart';
import 'auth_widgets.dart';
import 'password_recovery_screens.dart';
import 'privacy_notice.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});
  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _loading = false;
  bool _privacyAgreed = false;
  bool _privacyMissing = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name, _email, _phone, _password, _confirm]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _register() async {
    if (_loading) return;
    final valid = _form.currentState!.validate();
    setState(() => _privacyMissing = !_privacyAgreed);
    if (!valid || !_privacyAgreed) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    final email = _email.text.trim().toLowerCase();
    try {
      final profile = await AuthScope.of(context).register(
        name: _name.text.trim(),
        email: email,
        password: _password.text,
        phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
      );
      if (!mounted) return;
      TextInput.finishAutofillContext();
      _password.clear();
      _confirm.clear();
      if (profile != null) {
        openAccount(context, profile);
      } else {
        await Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => OtpVerificationScreen(
              email: email,
              purpose: VerificationPurpose.registration,
            ),
          ),
        );
      }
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
      title: 'Create account',
      subtitle: 'One customer account for both EcoCycle services.',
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
                  label: 'Full name',
                  controller: _name,
                  icon: AppIcons.user,
                  validator: AuthValidators.name,
                  autofillHints: const [AutofillHints.name],
                  enabled: !_loading,
                ),
                const SizedBox(height: 18),
                AuthField(
                  label: 'Email address',
                  controller: _email,
                  icon: AppIcons.envelope,
                  validator: AuthValidators.email,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  enabled: !_loading,
                ),
                const SizedBox(height: 18),
                AuthField(
                  label: 'Phone number (optional)',
                  hint: '+60',
                  controller: _phone,
                  icon: AppIcons.phone,
                  validator: AuthValidators.phone,
                  keyboardType: TextInputType.phone,
                  autofillHints: const [AutofillHints.telephoneNumber],
                  enabled: !_loading,
                ),
                const SizedBox(height: 18),
                AuthField(
                  label: 'Password',
                  controller: _password,
                  icon: AppIcons.lock,
                  password: true,
                  validator: AuthValidators.newPassword,
                  autofillHints: const [AutofillHints.newPassword],
                  enabled: !_loading,
                ),
                const SizedBox(height: 10),
                PasswordRequirements(controller: _password),
                const SizedBox(height: 18),
                AuthField(
                  label: 'Confirm password',
                  controller: _confirm,
                  icon: AppIcons.lock,
                  password: true,
                  action: TextInputAction.done,
                  onSubmitted: _register,
                  enabled: !_loading,
                  validator: (value) => value == null || value.isEmpty
                      ? 'Confirm your password.'
                      : value != _password.text
                      ? 'Passwords do not match.'
                      : null,
                ),
                const SizedBox(height: 14),
                CheckboxListTile(
                  key: const Key('register-privacy'),
                  value: _privacyAgreed,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  onChanged: _loading
                      ? null
                      : (value) => setState(() {
                          _privacyAgreed = value ?? false;
                          if (_privacyAgreed) _privacyMissing = false;
                        }),
                  title: const Text('I agree to the EcoCycle privacy notice.'),
                  subtitle: _privacyMissing
                      ? const Text(
                          'Agree to the privacy notice to create an account.',
                          style: TextStyle(color: AppColors.red),
                        )
                      : null,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => openPrivacyNotice(context),
                    icon: const Icon(AppIcons.shieldCheck, size: 18),
                    label: const Text('Read the privacy notice'),
                  ),
                ),
                const SizedBox(height: 14),
                AuthSubmitButton(
                  label: 'Create account',
                  icon: AppIcons.userPlus,
                  loading: _loading,
                  onPressed: _register,
                ),
                const SizedBox(height: 16),
                TextButton(
                  onPressed: _loading
                      ? null
                      : () => Navigator.of(context).pop(),
                  child: const Text('Already have an account? Log in'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
