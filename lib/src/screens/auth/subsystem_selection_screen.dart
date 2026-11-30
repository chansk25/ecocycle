import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import '../../widgets/logout_confirmation.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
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
    card: false,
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
        // Blue marks the Smart Bin service apart from Home Collection.
        color: AppColors.blue,
        softColor: context.colors.blueSoft,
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
  Widget build(BuildContext context) {
    final pane = GlassStyle.of(context);
    final tone = context.colors.tone(color);
    return Pressable(
      onTap: onTap,
      pressedScale: 0.975,
      borderRadius: const BorderRadius.all(Radius.circular(AppRadii.pane)),
      color: pane.fill,
      border: Border.all(color: pane.edge),
      shadow: pane.shadow,
      child: GlassBlur(
        child: Stack(
          children: [
            // The service colour glows through the corner of the pane.
            Positioned(
              left: -70,
              top: -80,
              child: IgnorePointer(
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [
                        tone.withValues(alpha: .18),
                        tone.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SoftIcon(icon: icon, color: color, size: 54),
                      const Spacer(),
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: softColor,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(AppIcons.arrowRight, color: tone, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    style: AppType.heading(
                      size: 21,
                      weight: FontWeight.w800,
                      color: context.colors.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: context.colors.muted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    details,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: tone,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
