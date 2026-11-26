import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../widgets/logout_confirmation.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import '../customer/customer_shell.dart';
import 'auth_navigation.dart';
import 'auth_widgets.dart';

class SubsystemSelectionScreen extends StatelessWidget {
  const SubsystemSelectionScreen({super.key});

  void _open(BuildContext context, Subsystem subsystem) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        settings: RouteSettings(arguments: subsystem),
        pageBuilder: (_, _, _) => CustomerShell(subsystem: subsystem),
        transitionDuration: reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 260),
        reverseTransitionDuration: reducedMotion
            ? Duration.zero
            : const Duration(milliseconds: 200),
        transitionsBuilder: (_, animation, _, child) {
          final entrance = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: entrance,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 0.025),
                end: Offset.zero,
              ).animate(entrance),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AuthLayout(
    title: 'Choose your service',
    subtitle: 'What would you like to do today?',
    focused: true,
    children: [
      _ServiceChoice(
        title: 'Valuable E-Waste',
        subtitle: 'Home Collection & Marketplace',
        details: 'Estimate & book pickup  ·  Marketplace',
        icon: AppIcons.truck,
        color: AppColors.green,
        softColor: context.colors.greenSoft,
        onTap: () => _open(context, Subsystem.homeCollection),
      ),
      const SizedBox(height: 14),
      _ServiceChoice(
        title: 'Smart Bin Reward',
        subtitle: 'Smart Bin Collection & Rewards',
        details: 'Find bins  ·  Scan QR  ·  Earn rewards',
        icon: AppIcons.qrScan,
        color: AppColors.green,
        softColor: context.colors.greenSoft,
        onTap: () => _open(context, Subsystem.smartBin),
      ),
      const SizedBox(height: 20),
      TextButton.icon(
        onPressed: () => confirmEcoLogout(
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
        ),
        icon: const Icon(AppIcons.logOut, size: 18),
        label: const Text('Log out'),
      ),
    ],
  );
}

class _ServiceChoice extends StatelessWidget {
  const _ServiceChoice({
    required this.title,
    required this.subtitle,
    required this.details,
    required this.icon,
    required this.color,
    required this.softColor,
    required this.onTap,
  });
  final String title;
  final String subtitle;
  final String details;
  final IconData icon;
  final Color color;
  final Color softColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Pressable(
    onTap: onTap,
    pressedScale: 0.985,
    border: Border.all(color: context.colors.lineSoft),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(width: 5, color: color),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SoftIcon(icon: icon, color: color, size: 46),
                      const Spacer(),
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: softColor,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          AppIcons.arrowRight,
                          color: context.colors.tone(color),
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 19,
                      color: context.colors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: TextStyle(fontSize: 13, color: context.colors.muted),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    details,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: context.colors.tone(color),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
