import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../services/collector_account_store.dart';
import '../../services/error_messages.dart';
import '../../theme/app_icons.dart';
import 'auth_validators.dart';
import 'auth_widgets.dart';
import 'auth_navigation.dart';

class CollectorActivationPage extends StatefulWidget {
  const CollectorActivationPage({super.key, this.store});
  final CollectorAccountStore? store;
  @override
  State<CollectorActivationPage> createState() =>
      _CollectorActivationPageState();
}

class _CollectorActivationPageState extends State<CollectorActivationPage> {
  final form = GlobalKey<FormState>();
  final email = TextEditingController(),
      code = TextEditingController(),
      password = TextEditingController(),
      confirm = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    for (final c in [email, code, password, confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> submitActivation() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await (widget.store ??
              SupabaseCollectorAccountStore(Supabase.instance.client))
          .activate(
            email.text.trim().toLowerCase(),
            code.text.trim(),
            password.text,
          );
      if (mounted) {
        returnToLogin(
          context,
          email: email.text.trim(),
          message:
              'Collector account activated. Select Staff and log in with your new password.',
        );
      }
    } catch (e) {
      if (mounted) setState(() => error = friendlyErrorMessage(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Activate collector account',
    subtitle: 'Use the invitation sent by your EcoCycle administrator.',
    onBack: busy ? null : () => Navigator.maybePop(context),
    children: [
      if (error != null) AuthNotice(message: error!, error: true),
      Form(
        key: form,
        child: Column(
          children: [
            AuthField(
              label: 'Email address',
              controller: email,
              icon: AppIcons.envelope,
              validator: AuthValidators.email,
              enabled: !busy,
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 20),
            AuthField(
              label: '6-digit activation code',
              controller: code,
              icon: AppIcons.shield,
              validator: AuthValidators.code,
              enabled: !busy,
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 20),
            AuthField(
              label: 'Choose password',
              controller: password,
              icon: AppIcons.lock,
              password: true,
              validator: AuthValidators.newPassword,
              enabled: !busy,
            ),
            const SizedBox(height: 20),
            AuthField(
              label: 'Confirm password',
              controller: confirm,
              icon: AppIcons.lock,
              password: true,
              validator: (s) =>
                  s == password.text ? null : 'Passwords do not match.',
              enabled: !busy,
            ),
            const SizedBox(height: 24),
            AuthSubmitButton(
              label: 'Activate account',
              icon: AppIcons.userCheck,
              loading: busy,
            onPressed: submitActivation,
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      const Text(
        'If your code expired, ask your administrator to resend the invitation. After activation, sign in using Staff.',
      ),
    ],
  );
}
