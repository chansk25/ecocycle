import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import 'app_confirmation.dart';

final _activeLogoutActions = <NavigatorState>{};

/// Review once before changing the session or stopping collector sharing.
///
/// The dialog names who is signed in: [name] when the page already shows a
/// fresher one, otherwise the name read with the session, for every role.
Future<void> confirmEcoLogout(
  BuildContext context, {
  String? name,
  required Future<void> Function() onConfirmed,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!_activeLogoutActions.add(navigator)) return;
  final shown = name?.trim().isNotEmpty == true
      ? name!.trim()
      : context
            .getInheritedWidgetOfExactType<AuthScope>()
            ?.service
            .signedInName
            ?.trim();
  try {
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Log out?',
      target: shown == null || shown.isEmpty ? 'EcoCycle account' : shown,
      message: 'Are you sure you want to log out of your account?',
      confirmLabel: 'Confirm logout',
      canConfirm: () => context.mounted && navigator.mounted,
    );
    if (confirmed == true && context.mounted) await onConfirmed();
  } finally {
    _activeLogoutActions.remove(navigator);
  }
}
