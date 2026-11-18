import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Tappable surface with a press-down scale and a shadow that lifts on hover
/// and settles on press.
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    required this.onTap,
    this.borderRadius = const BorderRadius.all(Radius.circular(AppRadii.lg)),
    this.color,
    this.border,
    this.gradient,
    this.shadow = AppShadows.card,
    this.hoverShadow = AppShadows.raised,
    this.pressedShadow = AppShadows.pressed,
    this.pressedScale = 0.97,
    this.semanticLabel,
  });

  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius borderRadius;
  final Color? color;
  final BoxBorder? border;
  final Gradient? gradient;
  final List<BoxShadow> shadow;
  final List<BoxShadow> hoverShadow;
  final List<BoxShadow> pressedShadow;
  final double pressedScale;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _pressed = false;
  bool _hovered = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final duration = AppMotion.of(context, AppMotion.fast);
    final shadow = !enabled
        ? widget.shadow
        : _pressed
        ? widget.pressedShadow
        : _hovered
        ? widget.hoverShadow
        : widget.shadow;

    return Semantics(
      button: enabled,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1,
        duration: duration,
        curve: AppMotion.curve,
        child: AnimatedContainer(
          duration: duration,
          curve: AppMotion.curve,
          clipBehavior: Clip.antiAlias,
          foregroundDecoration: BoxDecoration(
            borderRadius: widget.borderRadius,
            color: enabled && _hovered
                ? Theme.of(context).hoverColor
                : Colors.transparent,
          ),
          decoration: BoxDecoration(
            color: widget.gradient == null
                ? (widget.color ?? context.colors.panel)
                : null,
            gradient: widget.gradient,
            borderRadius: widget.borderRadius,
            border: widget.border,
            boxShadow: shadow,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: widget.borderRadius,
              // Paint hover above photos as well as the card background.
              hoverColor: Colors.transparent,
              onHover: (value) => setState(() => _hovered = value),
              onTapDown: enabled ? (_) => _setPressed(true) : null,
              onTapUp: enabled ? (_) => _setPressed(false) : null,
              onTapCancel: enabled ? () => _setPressed(false) : null,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints Material interaction feedback above opaque artwork. The child is
/// the content of a single action, with no independent controls underneath.
class OverlayInkAction extends StatelessWidget {
  const OverlayInkAction({
    super.key,
    required this.child,
    required this.onTap,
    required this.shape,
  });
  final Widget child;
  final VoidCallback? onTap;
  final ShapeBorder shape;

  @override
  Widget build(BuildContext context) => MergeSemantics(
    child: Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        if (onTap != null)
          Positioned.fill(
            child: Material(
              type: MaterialType.transparency,
              shape: shape,
              clipBehavior: Clip.antiAlias,
              child: InkWell(customBorder: shape, onTap: onTap),
            ),
          ),
      ],
    ),
  );
}

/// Plays a single staggered fade-and-rise for the first children of a page.
///
/// One controller drives every item, so there are no timers to leak in tests
/// and items built later (scrolled into view) appear without delay.
class StaggeredEntrance extends StatefulWidget {
  const StaggeredEntrance({super.key, required this.builder});

  final Widget Function(BuildContext context, Animation<double> entrance)
  builder;

  @override
  State<StaggeredEntrance> createState() => _StaggeredEntranceState();
}

class _StaggeredEntranceState extends State<StaggeredEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 620),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1;
    } else if (_controller.status == AnimationStatus.dismissed) {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _controller);
}

class EntranceItem extends StatelessWidget {
  const EntranceItem({
    super.key,
    required this.entrance,
    required this.index,
    required this.child,
  });

  static const _maxStaggered = 7;

  final Animation<double> entrance;
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final slot = index.clamp(0, _maxStaggered);
    final start = slot * 0.07;
    final interval = Interval(
      start,
      (start + 0.5).clamp(0.0, 1.0),
      curve: AppMotion.curve,
    );
    // The tree shape stays the same when the animation ends so that stateful
    // children are never remounted.
    return AnimatedBuilder(
      animation: entrance,
      child: child,
      builder: (context, child) {
        final t = interval.transform(entrance.value);
        return Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, 14 * (1 - t)),
            child: child,
          ),
        );
      },
    );
  }
}

/// Keeps every tab alive (like [IndexedStack]) and fades the newly selected
/// tab in with a short rise when [index] changes.
class TabSwitchTransition extends StatefulWidget {
  const TabSwitchTransition({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<TabSwitchTransition> createState() => _TabSwitchTransitionState();
}

class _TabSwitchTransitionState extends State<TabSwitchTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.medium,
    value: 1,
  );
  late final Animation<double> _curve = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.curve,
  );

  @override
  void didUpdateWidget(TabSwitchTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _curve,
    child: widget.child,
    builder: (context, child) {
      final t = _curve.value;
      return Opacity(
        opacity: 0.25 + 0.75 * t,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - t)),
          child: child,
        ),
      );
    },
  );
}

/// Reveal only the new value; a previous session's QR or balance is never kept
/// in an outgoing animation.
class ValueReveal extends StatelessWidget {
  const ValueReveal({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.of(context, AppMotion.fast);
    if (duration == Duration.zero) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: duration,
      curve: AppMotion.curve,
      builder: (_, value, child) => Opacity(opacity: value, child: child),
      child: child,
    );
  }
}
