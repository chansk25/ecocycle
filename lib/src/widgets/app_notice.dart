import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'glass.dart';
import 'moments.dart';
import 'staff_interactions.dart';

/// Which look a dialog or sheet takes. Customer surfaces use frosted glass;
/// the staff consoles keep their solid panels. A dialog opened from another
/// dialog keeps the look of the one that opened it.
class EcoDialogSkin extends InheritedWidget {
  const EcoDialogSkin({super.key, required this.glass, required super.child});
  final bool glass;

  /// Decide from the widget that is opening the dialog.
  static bool resolve(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EcoDialogSkin>()?.glass ??
      !StaffAppearance.classic(context);

  /// Read inside a dialog or sheet.
  static bool of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<EcoDialogSkin>()?.glass ?? false;

  @override
  bool updateShouldNotify(EcoDialogSkin oldWidget) => glass != oldWidget.glass;
}

/// The round, inset close control used on glass dialogs and sheets.
ButtonStyle _closeWell(BuildContext context) => IconButton.styleFrom(
  backgroundColor: Theme.of(context).brightness == Brightness.dark
      ? Colors.white.withValues(alpha: .10)
      : context.colors.ink.withValues(alpha: .06),
  shape: const CircleBorder(),
  minimumSize: const Size(36, 36),
  padding: EdgeInsets.zero,
);

/// Lightweight pickers use the same top-right close control as compact dialogs.
class EcoSheetHeader extends StatelessWidget {
  const EcoSheetHeader(this.title, {super.key, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 0, 8, 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: EcoDialogSkin.of(context)
                      ? AppType.heading(size: 19, weight: FontWeight.w800)
                      : const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    style: TextStyle(color: context.colors.muted, fontSize: 13),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Close dialog',
          style: EcoDialogSkin.of(context) ? _closeWell(context) : null,
          onPressed: () => Navigator.of(context).maybePop(),
          icon: Icon(Icons.close, size: EcoDialogSkin.of(context) ? 19 : 22),
        ),
      ],
    ),
  );
}

/// Shared dialog layout: forms keep primary actions above a red Cancel button;
/// compact confirmations put their original dismiss action in the title bar.
class EcoDialog extends StatelessWidget {
  const EcoDialog({
    super.key,
    this.title,
    this.constraints,
    this.content,
    this.actions = const [],
    this.cancelAction,
    this.form = false,
    this.scrollable = false,
    this.icon,
    this.insetPadding = const EdgeInsets.symmetric(
      horizontal: 24,
      vertical: 24,
    ),
  });

  /// A dialog without its own width stays a readable column in a browser
  /// window instead of stretching one sentence across the screen. On a wide
  /// window a short form also gets a comfortable minimum width.
  static BoxConstraints defaultConstraints(BuildContext context) =>
      BoxConstraints(
        minWidth: MediaQuery.sizeOf(context).width >= 720 ? 420 : 280,
        maxWidth: 560,
      );

  /// Room for content laid out [contentWidth] wide.
  static BoxConstraints wide(double contentWidth) =>
      BoxConstraints(minWidth: 280, maxWidth: contentWidth + 48);

  final BoxConstraints? constraints;
  final Widget? title;
  final Widget? content;
  final List<Widget> actions;
  final ButtonStyleButton? cancelAction;
  final bool form;
  final bool scrollable;
  final Widget? icon;
  final EdgeInsets insetPadding;

  @override
  Widget build(BuildContext context) {
    final enabled = cancelAction == null || cancelAction!.onPressed != null;
    final dismiss = cancelAction == null
        ? () {
            Navigator.of(context).maybePop();
          }
        : cancelAction!.onPressed;
    final glass = EcoDialogSkin.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: enabled,
      child: AlertDialog(
        // A bright pane over the blurred, dimmed page behind it.
        backgroundColor: !glass
            ? null
            : dark
            ? context.colors.panel.withValues(alpha: .90)
            : Colors.white.withValues(alpha: .93),
        elevation: glass ? 0 : null,
        shape: glass
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.pane),
                side: BorderSide(color: GlassStyle.of(context).edge),
              )
            : null,
        titleTextStyle: glass
            ? AppType.heading(
                size: 20,
                weight: FontWeight.w800,
                color: context.colors.ink,
                height: 1.25,
              )
            : null,
        constraints: constraints ?? defaultConstraints(context),
        insetPadding: insetPadding,
        scrollable: scrollable,
        titlePadding: EdgeInsets.fromLTRB(24, 16, form ? 24 : 12, 12),
        title: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: title ?? const SizedBox.shrink(),
              ),
            ),
            if (!form) ...[
              const SizedBox(width: 4),
              IconButton(
                key: const Key('dialog-close'),
                tooltip: 'Close dialog',
                style: glass ? _closeWell(context) : null,
                onPressed: dismiss,
                icon: Icon(Icons.close, size: glass ? 19 : 22),
              ),
            ],
          ],
        ),
        content: icon == null
            ? content
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(child: icon),
                  const SizedBox(height: 16),
                  ?content,
                ],
              ),
        actions: actions.isEmpty && !form
            ? null
            : [
                SizedBox(
                  width: double.infinity,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < actions.length; i++) ...[
                        if (i > 0) const SizedBox(height: 10),
                        actions[i],
                      ],
                      if (form) ...[
                        if (actions.isNotEmpty) const SizedBox(height: 10),
                        OutlinedButton(
                          key: const Key('dialog-cancel'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: context.colors.red,
                            side: BorderSide(color: context.colors.red),
                            backgroundColor: context.colors.red.withValues(
                              alpha: .06,
                            ),
                          ),
                          onPressed: dismiss,
                          child: const Text('Cancel'),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
      ),
    );
  }
}

enum NoticeKind { info, success, warning, deadline, error }

/// All transient messages use the same accessible dialog surface as confirmations.
class AppNotice {
  AppNotice._();
  static final _open = <NavigatorState, ValueNotifier<_NoticeData>>{};

  static Future<void> show(
    BuildContext context,
    String? message, {
    String? title,
    NoticeKind kind = NoticeKind.info,
    String? actionLabel,
    VoidCallback? onAction,
    bool? centerMessage,
    bool compact = false,
    Widget? detail,
  }) async {
    if (!context.mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final existing = _open[navigator];
    final data = _NoticeData(
      message,
      title,
      kind,
      actionLabel,
      onAction,
      centerMessage ?? kind != NoticeKind.info,
      compact,
      detail,
    );
    if (existing != null) {
      existing.value = data;
      return;
    }
    final value = ValueNotifier(data);
    _open[navigator] = value;
    try {
      await showEcoDialog<void>(
        context: context,
        builder: (_) => ValueListenableBuilder(
          valueListenable: value,
          builder: (_, data, _) => _Notice(data: data),
        ),
      );
    } finally {
      _open.remove(navigator);
      // The closing route can still build during its reverse transition.
      // Its listener is removed by ValueListenableBuilder on disposal.
    }
  }
}

Future<T?> showEcoDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  RouteSettings? routeSettings,
}) {
  final glass = EcoDialogSkin.resolve(context);
  return showGeneralDialog<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    // The blur does part of the dimming on customer dialogs.
    barrierColor: Colors.black.withValues(alpha: glass ? 0.32 : 0.52),
    routeSettings: routeSettings,
    transitionDuration: AppMotion.of(context, AppMotion.medium),
    pageBuilder: (dialogContext, _, _) => SafeArea(
      child: EcoDialogSkin(
        glass: glass,
        child: glass
            ? Theme(
                data: AppTheme.customer(Theme.of(dialogContext)),
                child: Builder(builder: builder),
              )
            : Builder(builder: builder),
      ),
    ),
    transitionBuilder: (context, animation, secondary, child) {
      final curve = animation.drive(CurveTween(curve: AppMotion.curve));
      final dialog = FadeTransition(
        opacity: curve,
        child: ScaleTransition(
          scale: Tween<double>(
            begin: glass ? 0.94 : 0.96,
            end: 1,
          ).animate(curve),
          child: child,
        ),
      );
      if (!glass) return dialog;
      return Stack(
        fit: StackFit.expand,
        children: [
          // The page softens as the dialog arrives and sharpens as it leaves.
          IgnorePointer(
            child: AnimatedBuilder(
              animation: curve,
              builder: (context, _) {
                final sigma = 12 * curve.value;
                return sigma < .5
                    ? const SizedBox.expand()
                    : BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: const SizedBox.expand(),
                      );
              },
            ),
          ),
          dialog,
        ],
      );
    },
  );
}

/// A modal bottom sheet in the look of the page that opens it: a frosted pane
/// on customer pages, the standard solid sheet on the staff consoles.
Future<T?> showEcoSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool? showDragHandle,
}) {
  final glass = EcoDialogSkin.resolve(context);
  if (!glass) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      showDragHandle: showDragHandle,
      builder: (context) =>
          EcoDialogSkin(glass: false, child: Builder(builder: builder)),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    // The pane draws its own handle, so the grip sits on the glass.
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    barrierColor: Colors.black.withValues(alpha: .32),
    builder: (context) => EcoDialogSkin(
      glass: true,
      child: Theme(
        data: AppTheme.customer(Theme.of(context)),
        child: _GlassSheet(
          handle: showDragHandle ?? true,
          child: Builder(builder: builder),
        ),
      ),
    ),
  );
}

class _GlassSheet extends StatelessWidget {
  const _GlassSheet({required this.handle, required this.child});
  final bool handle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const shape = BorderRadius.vertical(top: Radius.circular(AppRadii.pane));
    return ClipRRect(
      borderRadius: shape,
      child: GlassBlur(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: shape,
            color: dark
                ? context.colors.panel.withValues(alpha: .88)
                : Colors.white.withValues(alpha: .90),
            border: Border(top: BorderSide(color: GlassStyle.of(context).edge)),
          ),
          // List tiles and ink inside the sheet paint on this Material.
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (handle)
                  Center(
                    child: Container(
                      width: 38,
                      height: 5,
                      margin: const EdgeInsets.only(top: 10, bottom: 12),
                      decoration: BoxDecoration(
                        color: context.colors.muted.withValues(alpha: .38),
                        borderRadius: BorderRadius.circular(AppRadii.pill),
                      ),
                    ),
                  )
                else
                  const SizedBox(height: 14),
                Flexible(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoticeData {
  const _NoticeData(
    this.message,
    this.title,
    this.kind,
    this.actionLabel,
    this.onAction,
    this.centerMessage,
    this.compact,
    this.detail,
  );
  final String? message;
  final String? title;
  final NoticeKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool centerMessage;
  final bool compact;
  final Widget? detail;
}

class _Notice extends StatelessWidget {
  const _Notice({required this.data});
  final _NoticeData data;

  @override
  Widget build(BuildContext context) {
    final (icon, color, title) = switch (data.kind) {
      NoticeKind.success => (
        Icons.check_circle_outline,
        context.colors.green,
        'Successful!',
      ),
      NoticeKind.error => (
        Icons.error_outline,
        context.colors.red,
        'Unable to complete',
      ),
      NoticeKind.warning => (
        Icons.schedule_outlined,
        context.colors.amber,
        'Reminder',
      ),
      NoticeKind.deadline => (
        Icons.schedule_outlined,
        context.colors.red,
        'Time is up',
      ),
      NoticeKind.info => (Icons.info_outline, context.colors.blue, 'EcoCycle'),
    };
    final badge = CircleAvatar(
      radius: data.compact ? 16 : 28,
      backgroundColor: switch (data.kind) {
        NoticeKind.warning => context.colors.amberSoft,
        NoticeKind.deadline => context.colors.redSoft,
        _ => color.withValues(alpha: .12),
      },
      child: Icon(
        icon,
        color: context.colors.tone(color),
        size: data.compact ? 20 : 30,
      ),
    );
    final mark = data.kind == NoticeKind.success && !data.compact
        ? CelebrateIn(color: context.colors.tone(color), child: badge)
        : badge;
    final heading = Text(data.title ?? title);
    final message = switch (data.message) {
      final body? => Text(
        body,
        textAlign: data.centerMessage ? TextAlign.center : null,
      ),
      null => null,
    };
    final action = data.onAction;
    final actionButton = action == null
        ? null
        : TextButton(
            style: data.compact
                ? TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    textStyle: Theme.of(context).textTheme.labelMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  )
                : null,
            onPressed: () {
              Navigator.of(context).pop();
              action();
            },
            child: Text(data.actionLabel ?? 'View'),
          );
    return EcoDialog(
      key: const Key('app-notice'),
      scrollable: true,
      constraints: data.compact ? const BoxConstraints(maxWidth: 400) : null,
      icon: data.compact ? null : mark,
      title: data.compact
          ? Row(
              children: [
                badge,
                const SizedBox(width: 10),
                Flexible(child: heading),
              ],
            )
          : heading,
      content: Semantics(
        liveRegion: true,
        child: message != null && data.detail != null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [message, const SizedBox(height: 12), data.detail!],
              )
            : message ?? data.detail,
      ),
      actions: [
        if (actionButton != null)
          if (data.compact)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: actionButton,
            )
          else
            actionButton,
        FilledButton(
          key: const Key('notice-dismiss'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Got it'),
        ),
      ],
    );
  }
}
