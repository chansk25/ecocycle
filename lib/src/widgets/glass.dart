import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'staff_interactions.dart';

/// Frosted-glass material values for the current brightness.
class GlassStyle {
  const GlassStyle._(this.fill, this.fillTop, this.edge, this.shadow);

  factory GlassStyle.of(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The collector works outdoors: near-opaque panes keep text legible in
    // sunlight while sharing the customer app's shape and edge.
    if (StaffAppearance.inField(context)) {
      return dark
          ? const GlassStyle._(
              Color(0x1AFFFFFF),
              Color(0x26FFFFFF),
              Color(0x2EFFFFFF),
              [],
            )
          : const GlassStyle._(
              Color(0xEBFFFFFF),
              Color(0xFAFFFFFF),
              Color(0xFFFFFFFF),
              [
                BoxShadow(
                  color: Color(0x14071B22),
                  blurRadius: 28,
                  spreadRadius: -12,
                  offset: Offset(0, 14),
                ),
                BoxShadow(
                  color: Color(0x0A071B22),
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
            );
    }
    return _customer(dark);
  }

  static GlassStyle _customer(bool dark) => dark
      ? const GlassStyle._(
          Color(0x12FFFFFF),
          Color(0x1FFFFFFF),
          Color(0x24FFFFFF),
          [],
        )
      : const GlassStyle._(
          Color(0x9EFFFFFF),
          Color(0xD1FFFFFF),
          Color(0xE6FFFFFF),
          [
            BoxShadow(
              color: Color(0x12071B22),
              blurRadius: 32,
              spreadRadius: -12,
              offset: Offset(0, 16),
            ),
            BoxShadow(
              color: Color(0x08071B22),
              blurRadius: 3,
              offset: Offset(0, 1),
            ),
          ],
        );

  /// Body of the pane.
  final Color fill;

  /// Brighter top-left edge of the pane, where light would catch it.
  final Color fillTop;

  /// Hairline highlight around the pane.
  final Color edge;
  final List<BoxShadow> shadow;

  static const double blur = 22;

  LinearGradient get gradient => LinearGradient(
    colors: [fillTop, fill],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// Blurs whatever is painted behind [child]. The parent must clip.
class GlassBlur extends StatelessWidget {
  const GlassBlur({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => BackdropFilter(
    filter: ImageFilter.blur(sigmaX: GlassStyle.blur, sigmaY: GlassStyle.blur),
    child: child,
  );
}

/// A translucent pane that frosts the page behind it. Meant for a handful of
/// surfaces per screen over an [EcoBackdrop]; long lists should stay solid.
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = AppRadii.xl,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final glass = GlassStyle.of(context);
    final shape = BorderRadius.circular(radius);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: shape, boxShadow: glass.shadow),
      child: ClipRRect(
        borderRadius: shape,
        child: GlassBlur(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: shape,
              gradient: glass.gradient,
              border: Border.all(color: glass.edge),
            ),
            // Ink and list tiles inside the pane paint on this Material.
            child: Material(
              type: MaterialType.transparency,
              child: Padding(padding: padding, child: child),
            ),
          ),
        ),
      ),
    );
  }
}

/// Soft colour field that gives glass something to refract. Static and cheap:
/// three radial washes in the brand greens, no filters.
class EcoBackdrop extends StatelessWidget {
  const EcoBackdrop({super.key, this.child, this.quietTop = false});
  final Widget? child;

  /// Keep the top edge near the plain background, for a page that sits
  /// directly under an opaque app bar.
  final bool quietTop;

  /// Whether an ancestor already paints the backdrop. A shell paints one
  /// continuous field behind every tab; pages inside it add nothing.
  static bool provided(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_BackdropScope>() != null;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [colors.bgTop, colors.bg],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: CustomPaint(
        painter: _BackdropPainter(
          primary: colors.green,
          secondary: dark ? const Color(0xFF2FA98A) : const Color(0xFF7FDCC0),
          // Quieter behind the collector's working screens.
          strength:
              (dark ? .20 : .26) * (StaffAppearance.inField(context) ? .7 : 1),
          quietTop: quietTop,
        ),
        child: child == null ? null : _BackdropScope(child: child!),
      ),
    );
  }
}

class _BackdropScope extends InheritedWidget {
  const _BackdropScope({required super.child});

  @override
  bool updateShouldNotify(_BackdropScope oldWidget) => false;
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({
    required this.primary,
    required this.secondary,
    required this.strength,
    required this.quietTop,
  });

  final Color primary;
  final Color secondary;
  final double strength;
  final bool quietTop;

  void _wash(Canvas canvas, Offset centre, double radius, Color color) {
    final rect = Rect.fromCircle(center: centre, radius: radius);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
        ).createShader(rect),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final reach = size.shortestSide;
    _wash(
      canvas,
      Offset(size.width * .02, size.height * (quietTop ? .30 : .04)),
      reach * (quietTop ? .75 : .95),
      secondary.withValues(alpha: strength * (quietTop ? .8 : 1)),
    );
    _wash(
      canvas,
      Offset(size.width * 1.02, size.height * .42),
      reach * .85,
      primary.withValues(alpha: strength * .62),
    );
    _wash(
      canvas,
      Offset(size.width * .12, size.height * .98),
      reach * .9,
      secondary.withValues(alpha: strength * .7),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BackdropPainter old) =>
      old.primary != primary ||
      old.secondary != secondary ||
      old.strength != strength ||
      old.quietTop != quietTop;
}

/// Gradient fill and coloured glow behind a primary [FilledButton]. Give the
/// button a transparent background; the decoration disappears while disabled.
class GlowAction extends StatelessWidget {
  const GlowAction({
    super.key,
    required this.child,
    this.color,
    this.enabled = true,
    this.radius = AppRadii.lg,
  });

  final Widget child;
  final Color? color;
  final bool enabled;
  final double radius;

  /// Style for the button placed inside.
  static ButtonStyle style(
    BuildContext context, {
    double radius = AppRadii.lg,
  }) => ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size.fromHeight(56)),
    backgroundColor: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.disabled)
          ? context.colors.lineSoft
          : Colors.transparent,
    ),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final base = color ?? context.accent;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          colors: [
            Color.lerp(base, Colors.white, .10)!,
            Color.lerp(base, Colors.black, dark ? .10 : .14)!,
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
        boxShadow: dark ? null : AppShadows.glow(base, strength: .6),
      ),
      child: child,
    );
  }
}
