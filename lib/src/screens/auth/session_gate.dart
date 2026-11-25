import '../../widgets/logout_confirmation.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../admin/admin_shell.dart';
import '../collector/collector_shell.dart';
import 'auth_navigation.dart';
import 'auth_widgets.dart';
import 'login_screen.dart';
import '../customer/my_orders_page.dart';
import 'privacy_notice.dart';
import 'subsystem_selection_screen.dart';

class SessionGate extends StatefulWidget {
  const SessionGate({super.key, this.requiredRole, this.openOrders = false});
  final bool openOrders;
  final LoginRole? requiredRole;
  @override
  State<SessionGate> createState() => _SessionGateState();
}

class _SessionGateState extends State<SessionGate> {
  Future<UserProfile?>? _profile;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _profile ??= _restore(AuthScope.of(context));
  }

  Future<UserProfile?> _restore(AuthService auth) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await auth.currentProfile();
      } catch (error) {
        final failure = sessionRestoreFailure(error);
        debugPrint('Session restore: ${failure.name}, attempt $attempt');
        if (attempt != 1 || failure != SessionRestoreFailure.connection) {
          rethrow;
        }
        await Future<void>.delayed(const Duration(milliseconds: 400));
        if (!mounted) return null;
      }
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<UserProfile?>(
    future: _profile,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(
          body: Center(
            child: CircularProgressIndicator(color: AppColors.green),
          ),
        );
      }
      if (snapshot.hasError) {
        final error = snapshot.error!;
        final failure = sessionRestoreFailure(error);
        return AuthLayout(
          title: switch (failure) {
            SessionRestoreFailure.expired => 'Session expired',
            SessionRestoreFailure.access => 'Account access',
            _ => 'Reconnect to EcoCycle',
          },
          subtitle: switch (failure) {
            SessionRestoreFailure.expired => 'Sign in again to continue.',
            SessionRestoreFailure.access => 'Your account needs attention.',
            _ => 'Your account could not be loaded.',
          },
          children: [
            AuthNotice(
              message: switch (failure) {
                SessionRestoreFailure.expired =>
                  'Your saved session is no longer valid.',
                SessionRestoreFailure.connection =>
                  'Check your internet connection and try again.',
                SessionRestoreFailure.access when error is! AuthFlowException =>
                  'This account is inactive. Please contact EcoCycle support.',
                SessionRestoreFailure.service =>
                  'Account services are temporarily unavailable. Please try again.',
                _ => authErrorMessage(error),
              },
              error: true,
            ),
            if (failure == SessionRestoreFailure.connection ||
                failure == SessionRestoreFailure.service)
              FilledButton.icon(
                onPressed: () => setState(() {
                  _profile = _restore(AuthScope.of(context));
                }),
                icon: const Icon(AppIcons.refresh),
                label: const Text('Try again'),
              ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => _signOut(context),
              child: const Text('Back to login'),
            ),
          ],
        );
      }
      final profile = snapshot.data;
      if (profile == null) {
        return LoginScreen(message: AuthScope.of(context).sessionNotice);
      }
      if (widget.requiredRole != null && profile.role != widget.requiredRole) {
        return AuthLayout(
          title: 'Account access',
          subtitle: 'This page is not available for your account.',
          children: [
            FilledButton(
              onPressed: () => openAccount(context, profile),
              child: const Text('Go to my account'),
            ),
          ],
        );
      }
      if (profile.needsPrivacyConsent) {
        return PrivacyConsentScreen(
          profile: profile,
          onAccepted: (updated) => setState(() {
            _profile = Future.value(updated);
          }),
          onDeclined: () => _signOut(context),
        );
      }
      return switch (profile.role) {
        LoginRole.customer =>
          widget.openOrders
              ? const MyOrdersPage()
              : const SubsystemSelectionScreen(),
        LoginRole.collector => const CollectorShell(),
        LoginRole.admin => const AdminShell(),
      };
    },
  );

  Future<void> _signOut(BuildContext context) => confirmEcoLogout(
    context,
    onConfirmed: () async {
      try {
        await AuthScope.of(context).signOut();
        if (context.mounted) returnToLogin(context);
      } catch (error) {
        if (context.mounted) {
          AppNotice.show(
            context,
            authErrorMessage(error),
            kind: NoticeKind.error,
          );
        }
      }
    },
  );
}
