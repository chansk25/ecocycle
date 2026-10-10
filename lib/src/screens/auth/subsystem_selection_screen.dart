import 'package:flutter/material.dart';

import '../../models/app_models.dart';
import '../../services/auth_service.dart';
import '../../theme/app_theme.dart';
import '../customer/customer_shell.dart';
import 'auth_navigation.dart';
import 'auth_widgets.dart';

class SubsystemSelectionScreen extends StatelessWidget {
  const SubsystemSelectionScreen({super.key});

  void _open(BuildContext context, Subsystem subsystem) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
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
        details: 'Appraise  ·  Book pickup  ·  Marketplace',
        icon: Icons.local_shipping_outlined,
        color: AppColors.green,
        softColor: AppColors.greenSoft,
        onTap: () => _open(context, Subsystem.homeCollection),
      ),
      const SizedBox(height: 14),
      _ServiceChoice(
        title: 'Smart Bin Reward',
        subtitle: 'Smart Bin Collection & Rewards',
        details: 'Find bins  ·  Scan QR  ·  Earn rewards',
        icon: Icons.recycling_outlined,
        color: AppColors.blue,
        softColor: AppColors.blueSoft,
        onTap: () => _open(context, Subsystem.smartBin),
      ),
      const SizedBox(height: 20),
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

class _ServiceChoice extends StatefulWidget {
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
  State<_ServiceChoice> createState() => _ServiceChoiceState();
}

class _ServiceChoiceState extends State<_ServiceChoice> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    return AnimatedScale(
      scale: _pressed && !reducedMotion ? 0.985 : 1,
      duration: reducedMotion
          ? Duration.zero
          : const Duration(milliseconds: 140),
      curve: Curves.easeOut,
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: _pressed ? widget.color : AppColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          hoverColor: widget.softColor.withValues(alpha: 0.45),
          onTap: widget.onTap,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 4, color: widget.color),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: widget.softColor,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(widget.icon, color: widget.color),
                            ),
                            const Spacer(),
                            Icon(
                              Icons.arrow_forward,
                              color: widget.color,
                              size: 21,
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Text(
                          widget.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 19,
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          widget.subtitle,
                          style: const TextStyle(
                            fontSize: 13,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          widget.details,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: widget.color,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
