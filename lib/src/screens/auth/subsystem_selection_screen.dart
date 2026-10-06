import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../customer/customer_shell.dart';
import 'auth_navigation.dart';
import 'auth_widgets.dart';

class SubsystemSelectionScreen extends StatelessWidget {
  const SubsystemSelectionScreen({super.key});

  void _open(BuildContext context, Subsystem subsystem) =>
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => CustomerShell(subsystem: subsystem),
        ),
      );

  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Choose your service',
    subtitle: 'Welcome to EcoCycle.',
    children: [
      _ServiceChoice(
        title: 'Valuable E-Waste',
        subtitle: 'Home Collection & Marketplace',
        icon: Icons.local_shipping_outlined,
        color: AppColors.green,
        onTap: () => _open(context, Subsystem.homeCollection),
      ),
      const SizedBox(height: 20),
      _ServiceChoice(
        title: 'Smart Bin Reward',
        subtitle: 'Smart Bin Collection & Rewards',
        icon: Icons.recycling_outlined,
        color: AppColors.blue,
        onTap: () => _open(context, Subsystem.smartBin),
      ),
      const SizedBox(height: 28),
      TextButton.icon(
        onPressed: () async {
          try {
            await AuthScope.of(context).signOut();
            if (context.mounted) returnToLogin(context);
          } catch (error) {
            if (context.mounted) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(authErrorMessage(error))));
            }
          }
        },
        icon: const Icon(Icons.logout, size: 18),
        label: const Text('Log out'),
      ),
    ],
  );
}

class _ServiceChoice extends StatelessWidget {
  const _ServiceChoice({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(8),
      side: const BorderSide(color: AppColors.line),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(icon, color: color, size: 30),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.arrow_forward, size: 20, color: color),
          ],
        ),
      ),
    ),
  );
}
