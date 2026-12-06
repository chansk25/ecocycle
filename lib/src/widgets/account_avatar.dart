import 'motion.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.name,
    this.imageUrl,
    this.image,
    this.size = 48,
    this.onTap,
    this.light = false,
    this.semanticLabel,
  });

  final String name;
  final String? imageUrl;
  final ImageProvider? image;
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
          color: light ? Colors.white : context.accent,
          fontSize: size * 0.38,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    final url = imageUrl;
    final provider =
        image ?? (url == null || url.isEmpty ? null : NetworkImage(url));
    return Semantics(
      button: onTap != null,
      label:
          semanticLabel ?? (onTap == null ? 'Profile photo' : 'Open profile'),
      child: Material(
        color: light ? Colors.white24 : context.accentSoft,
        shape: const CircleBorder(),
        child: OverlayInkAction(
          onTap: onTap,
          shape: const CircleBorder(),
          child: SizedBox.square(
            dimension: size,
            child: ClipOval(
              child: provider == null
                  ? fallback
                  : Image(
                      image: provider,
                      fit: BoxFit.cover,
                      width: size,
                      height: size,
                      // The initial stays visible until the photo arrives.
                      frameBuilder: (_, child, frame, synchronous) =>
                          frame == null && !synchronous ? fallback : child,
                      errorBuilder: (_, _, _) => fallback,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
