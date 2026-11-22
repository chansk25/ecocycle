import 'package:flutter/material.dart';
import 'app_confirmation.dart';

final _activeLogoutActions = <NavigatorState>{};

/// Review once before changing the session or stopping collector sharing.
Future<void> confirmEcoLogout(
  BuildContext context, {
  required Future<void> Function() onConfirmed,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (!_activeLogoutActions.add(navigator)) return;
  try {
    final confirmed = await showEcoConfirmation(
      context: context,
      title: 'Log out?',
      target: 'EcoCycle account',
      message: 'Are you sure you want to log out of your account?',
      confirmLabel: 'Confirm logout',
      canConfirm: () => context.mounted && navigator.mounted,
    );
    if (confirmed == true && context.mounted) await onConfirmed();
  } finally {
    _activeLogoutActions.remove(navigator);
  }
}
