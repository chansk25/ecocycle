import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../theme/app_theme.dart';

/// Keeps the operations palette on staff pages, including dialogs and routes
/// opened above the shell. Shared customer screens retain their own theme.
class StaffAppearance extends StatelessWidget {
  const StaffAppearance({super.key, required this.child, this.field = false});
  final Widget child;

  /// The collector's phone app. It shares the customer app's surfaces, type
  /// and controls; the administrator console keeps the classic staff look.
  final bool field;

  static bool active(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_StaffScope>() != null;

  /// Under the collector app's look.
  static bool inField(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_StaffScope>()?.field ?? false;

  /// Under the classic console look: staff, and not the collector app.
  static bool classic(BuildContext context) =>
      active(context) && !inField(context);

  static MaterialPageRoute<T> route<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    final staff = active(context);
    final field = inField(context);
    return MaterialPageRoute<T>(
      builder: staff
          ? (context) => StaffAppearance(
              field: field,
              child: Builder(builder: builder),
            )
          : builder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = context.colors;
    final duration = AppMotion.of(context, AppMotion.fast);
    final radius = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.sm),
    );
    ButtonStyle button(ButtonStyle? base, {bool filled = false}) {
      final style = base ?? const ButtonStyle();
      return style.copyWith(
        animationDuration: duration,
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return Colors.transparent;
          final color = filled ? theme.colorScheme.onPrimary : p.green;
          if (states.contains(WidgetState.pressed)) {
            return color.withValues(alpha: .18);
          }
          if (states.contains(WidgetState.focused)) {
            return color.withValues(alpha: .15);
          }
          if (states.contains(WidgetState.hovered)) {
            return color.withValues(alpha: .08);
          }
          return Colors.transparent;
        }),
        side: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.focused) &&
                  !states.contains(WidgetState.disabled)
              ? BorderSide(
                  color: filled ? theme.colorScheme.onPrimary : p.green,
                  width: 2,
                )
              : style.side?.resolve(states),
        ),
      );
    }

    return Theme(
      data: theme.copyWith(
        // Card titles in the console share the brand typeface.
        textTheme: field
            ? null
            : theme.textTheme.copyWith(
                titleLarge: AppType.heading(
                  size: 18,
                  weight: FontWeight.w800,
                  color: p.ink,
                  height: 1.25,
                ),
              ),
        hoverColor: p.green.withValues(alpha: .08),
        focusColor: p.green.withValues(alpha: .18),
        highlightColor: p.green.withValues(alpha: .12),
        listTileTheme: theme.listTileTheme.copyWith(shape: radius),
        expansionTileTheme: theme.expansionTileTheme.copyWith(
          expansionAnimationStyle: AnimationStyle(
            duration: AppMotion.of(context, const Duration(milliseconds: 180)),
            curve: AppMotion.curve,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: button(theme.filledButtonTheme.style, filled: true),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: button(theme.outlinedButtonTheme.style),
        ),
        textButtonTheme: TextButtonThemeData(
          style: button(theme.textButtonTheme.style),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: button(theme.iconButtonTheme.style),
        ),
        // A chosen answer is unmistakable at arm's length, outdoors.
        chipTheme: !field
            ? null
            : theme.chipTheme.copyWith(
                selectedColor: p.green,
                checkmarkColor: theme.colorScheme.onPrimary,
                labelStyle: theme.chipTheme.labelStyle?.copyWith(
                  color: WidgetStateColor.resolveWith(
                    (states) => states.contains(WidgetState.selected)
                        ? theme.colorScheme.onPrimary
                        : p.ink,
                  ),
                ),
              ),
      ),
      child: _StaffScope(field: field, child: child),
    );
  }
}

// Material captures inherited themes for dialogs and sheets above the shell.
class _StaffScope extends InheritedTheme {
  const _StaffScope({required super.child, this.field = false});
  final bool field;
  @override
  bool updateShouldNotify(_StaffScope oldWidget) => field != oldWidget.field;
  @override
  Widget wrap(BuildContext context, Widget child) =>
      _StaffScope(field: field, child: child);
}

/// A single hit target with a stable outline. Dense rows stay flat; only
/// standalone shortcut cards opt into the small hover elevation.
class StaffActionSurface extends StatefulWidget {
  const StaffActionSurface({
    super.key,
    required this.onTap,
    required this.child,
    this.fill,
    this.outline,
    this.radius = AppRadii.sm,
    this.lift = false,
    this.focusColor,
  });
  final VoidCallback? onTap;
  final Widget child;
  final Color? fill, outline, focusColor;
  final double radius;
  final bool lift;

  @override
  State<StaffActionSurface> createState() => _StaffActionSurfaceState();
}

class _StaffActionSurfaceState extends State<StaffActionSurface> {
  final states = WidgetStatesController();

  @override
  void initState() {
    super.initState();
    states.addListener(_onInteraction);
  }

  void _onInteraction() {
    // InkWell can add or remove the disabled state while building its parent.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ink = widget.focusColor ?? context.colors.green;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(widget.radius),
    );
    final duration = AppMotion.of(context, AppMotion.fast);
    final value = states.value;
    final enabled = widget.onTap != null;
    final focused = enabled && value.contains(WidgetState.focused);
    final raised =
        enabled &&
        widget.lift &&
        value.contains(WidgetState.hovered) &&
        !value.contains(WidgetState.pressed);
    return Material(
      color: widget.fill ?? Colors.transparent,
      elevation: raised ? 3 : 0,
      animationDuration: duration,
      shadowColor: const Color(0x40071B22),
      surfaceTintColor: Colors.transparent,
      shape: shape.copyWith(
        side: BorderSide(
          color: focused ? ink : widget.outline ?? Colors.transparent,
          width: focused ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        statesController: states,
        customBorder: shape,
        hoverDuration: duration,
        hoverColor: ink.withValues(alpha: .08),
        focusColor: ink.withValues(alpha: .12),
        highlightColor: ink.withValues(alpha: .16),
        onTap: widget.onTap,
        child: widget.child,
      ),
    );
  }
}
