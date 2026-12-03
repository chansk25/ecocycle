import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'glass.dart';

/// Counts up to [value] once, then rests on the final figure.
///
/// The final text is laid out from the first frame (invisible while the
/// figure runs), so the row never changes size and assistive technology and
/// widget finders only ever meet the real value.
class CountUpText extends StatelessWidget {
  const CountUpText({
    super.key,
    required this.value,
    required this.format,
    this.style,
    this.duration = const Duration(milliseconds: 900),
  });

  final num value;
  final String Function(num value) format;
  final TextStyle? style;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final target = Text(format(value), style: style);
    final time = AppMotion.of(context, duration);
    if (time == Duration.zero) return target;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: time,
      curve: Curves.easeOutCubic,
      builder: (context, shown, _) {
        if (shown == value.toDouble()) return target;
        return Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            Opacity(opacity: 0, child: target),
            ExcludeSemantics(
              child: RichText(
                textScaler: MediaQuery.textScalerOf(context),
                text: TextSpan(
                  text: format(shown),
                  style: DefaultTextStyle.of(context).style.merge(style),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Pops [child] in and sends one ring outward: the mark of something that
/// just succeeded. Plays once.
class CelebrateIn extends StatelessWidget {
  const CelebrateIn({super.key, required this.child, required this.color});

  final Widget child;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final time = AppMotion.of(context, const Duration(milliseconds: 900));
    if (time == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: time,
      builder: (context, t, child) {
        final pop = Curves.easeOutBack.transform((t / .55).clamp(0.0, 1.0));
        return CustomPaint(
          painter: _BurstPainter(progress: t, color: color),
          child: Transform.scale(scale: .55 + .45 * pop, child: child),
        );
      },
      child: child,
    );
  }
}

class _BurstPainter extends CustomPainter {
  const _BurstPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    // The ring leaves as the mark lands.
    final t = ((progress - .25) / .75).clamp(0.0, 1.0);
    if (t <= 0 || t >= 1) return;
    final eased = Curves.easeOutCubic.transform(t);
    final radius = size.shortestSide / 2 * (1 + .75 * eased);
    canvas.drawCircle(
      size.center(Offset.zero),
      radius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * (1 - eased) + .5
        ..color = color.withValues(alpha: .45 * (1 - eased)),
    );
  }

  @override
  bool shouldRepaint(_BurstPainter old) =>
      old.progress != progress || old.color != color;
}

/// A page section arriving from slightly smaller and transparent. Plays once.
class ZoomIn extends StatelessWidget {
  const ZoomIn({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final time = AppMotion.of(context, AppMotion.medium);
    if (time == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: time,
      curve: AppMotion.curve,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(
          scale: .965 + .035 * t,
          alignment: Alignment.topCenter,
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// A ring that fills to [fraction] around a short [label], such as a grade.
class FillRing extends StatelessWidget {
  const FillRing({
    super.key,
    required this.fraction,
    required this.label,
    this.size = 64,
    this.semanticLabel,
  });

  final double fraction;
  final String label;
  final double size;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final target = fraction.clamp(0.0, 1.0);
    final time = AppMotion.of(context, const Duration(milliseconds: 1000));
    Widget ring(double shown) => CustomPaint(
      painter: _RingPainter(
        fraction: shown,
        track: context.colors.lineSoft,
        color: context.accent,
      ),
      child: Center(
        child: Text(
          label,
          textScaler: TextScaler.noScaling,
          style: AppType.heading(
            size: size * .36,
            weight: FontWeight.w800,
            color: context.accentDeep,
            height: 1,
          ),
        ),
      ),
    );
    return Semantics(
      label: semanticLabel,
      excludeSemantics: semanticLabel != null,
      child: SizedBox.square(
        dimension: size,
        child: time == Duration.zero
            ? ring(target)
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: target),
                duration: time,
                curve: Curves.easeOutCubic,
                builder: (context, shown, _) => ring(shown),
              ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.fraction,
    required this.track,
    required this.color,
  });
  final double fraction;
  final Color track;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 5.5;
    final rect = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track);
    if (fraction > 0) {
      canvas.drawArc(
        rect,
        -math.pi / 2,
        math.pi * 2 * fraction,
        false,
        paint..color = color,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.fraction != fraction || old.track != track || old.color != color;
}

/// Placeholder cards with a slow sweep of light, shown while a list loads.
/// It stands where the content will, so the page does not jump when it lands.
class SkeletonCards extends StatefulWidget {
  const SkeletonCards({
    super.key,
    this.count = 2,
    this.height = 132,
    this.columns = 1,
  });

  final int count;
  final double height;
  final int columns;

  @override
  State<SkeletonCards> createState() => _SkeletonCardsState();
}

class _SkeletonCardsState extends State<SkeletonCards>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pane = GlassStyle.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bone = dark
        ? Colors.white.withValues(alpha: .08)
        : context.colors.ink.withValues(alpha: .06);
    final light = dark
        ? Colors.white.withValues(alpha: .16)
        : Colors.white.withValues(alpha: .85);
    Widget bar(double widthFactor, double height) => FractionallySizedBox(
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: bone,
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
      ),
    );
    Widget card() => Container(
      height: widget.height,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: pane.gradient,
        border: Border.all(color: pane.edge),
        borderRadius: BorderRadius.circular(AppRadii.xl),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          bar(.62, 14),
          const SizedBox(height: 12),
          bar(.9, 10),
          const SizedBox(height: 8),
          bar(.74, 10),
        ],
      ),
    );
    final cards = widget.columns <= 1
        ? Column(
            children: [
              for (var i = 0; i < widget.count; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                card(),
              ],
            ],
          )
        : Row(
            children: [
              for (var i = 0; i < widget.columns; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Expanded(child: card()),
              ],
            ],
          );
    return Semantics(
      label: 'Loading',
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _sweep,
          builder: (context, child) => ShaderMask(
            blendMode: BlendMode.srcATop,
            shaderCallback: (rect) => LinearGradient(
              begin: Alignment(-2 + 4 * _sweep.value, 0),
              end: Alignment(-1 + 4 * _sweep.value, 0),
              colors: [
                light.withValues(alpha: 0),
                light,
                light.withValues(alpha: 0),
              ],
            ).createShader(rect),
            child: child,
          ),
          child: cards,
        ),
      ),
    );
  }
}

/// Three rings that leave a map marker each time its position updates, then
/// stop: a fresh fix reads as fresh, a stale one sits still.
class MapPulse extends StatefulWidget {
  const MapPulse({super.key, required this.color});
  final Color color;

  @override
  State<MapPulse> createState() => _MapPulseState();
}

class _MapPulseState extends State<MapPulse>
    with SingleTickerProviderStateMixin {
  late final _ring = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!(MediaQuery.maybeDisableAnimationsOf(context) ?? false)) {
      _ring.repeat(count: 3);
    }
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: _ring,
      builder: (context, _) => CustomPaint(
        painter: _PulsePainter(
          progress: _ring.isAnimating ? _ring.value : 1,
          color: widget.color,
        ),
        size: Size.infinite,
      ),
    ),
  );
}

class _PulsePainter extends CustomPainter {
  const _PulsePainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress >= 1) return;
    final eased = Curves.easeOutCubic.transform(progress);
    canvas.drawCircle(
      size.center(Offset.zero),
      size.shortestSide / 2 * (.3 + .7 * eased),
      Paint()..color = color.withValues(alpha: .34 * (1 - eased)),
    );
  }

  @override
  bool shouldRepaint(_PulsePainter old) =>
      old.progress != progress || old.color != color;
}
