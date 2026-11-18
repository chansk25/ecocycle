import 'motion.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.size = 48,
    this.onTap,
    this.light = false,
    this.semanticLabel,
  });

  final String name;
  final String? imageUrl;
  final double size;
  final VoidCallback? onTap;
  final bool light;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty
        ? 'E'
        : name.trim().substring(0, 1).toUpperCase();
    final fallback = Center(
      child: Text(
        initial,
        style: TextStyle(
          color: light ? Colors.white : context.colors.green,
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    final url = imageUrl;
    return Semantics(
      button: onTap != null,
      label:
          semanticLabel ?? (onTap == null ? 'Profile photo' : 'Open profile'),
      child: Material(
        color: light ? Colors.white24 : context.colors.greenSoft,
        shape: const CircleBorder(),
        child: OverlayInkAction(
          onTap: onTap,
          shape: const CircleBorder(),
          child: SizedBox.square(
            dimension: size,
            child: ClipOval(
              child: url == null || url.isEmpty
                  ? fallback
                  : Image.network(
                      url,
                      fit: BoxFit.cover,
                      width: size,
                      height: size,
                      errorBuilder: (_, _, _) => fallback,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
