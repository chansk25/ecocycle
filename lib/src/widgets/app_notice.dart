import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum NoticeKind { info, success, error }

/// All transient messages use the same accessible dialog surface as confirmations.
class AppNotice {
  AppNotice._();
  static final _open = <NavigatorState, ValueNotifier<_NoticeData>>{};

  static Future<void> show(
    BuildContext context,
    String message, {
    String? title,
    NoticeKind kind = NoticeKind.info,
    String? actionLabel,
    VoidCallback? onAction,
  }) async {
    if (!context.mounted) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    final existing = _open[navigator];
    final data = _NoticeData(message, title, kind, actionLabel, onAction);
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
}) => showGeneralDialog<T>(
  context: context,
  useRootNavigator: useRootNavigator,
  barrierDismissible: barrierDismissible,
  barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
  barrierColor: Colors.black.withValues(alpha: 0.52),
  routeSettings: routeSettings,
  transitionDuration: AppMotion.of(context, AppMotion.medium),
  pageBuilder: (dialogContext, _, _) => SafeArea(child: builder(dialogContext)),
  transitionBuilder: (context, animation, secondary, child) {
    final curve = animation.drive(CurveTween(curve: AppMotion.curve));
    return FadeTransition(
      opacity: curve,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1).animate(curve),
        child: child,
      ),
    );
  },
);

class _NoticeData {
  const _NoticeData(
    this.message,
    this.title,
    this.kind,
    this.actionLabel,
    this.onAction,
  );
  final String message;
  final String? title;
  final NoticeKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;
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
        'All done',
      ),
      NoticeKind.error => (
        Icons.error_outline,
        context.colors.red,
        'Unable to complete',
      ),
      NoticeKind.info => (Icons.info_outline, context.colors.blue, 'EcoCycle'),
    };
    return AlertDialog(
      key: const Key('app-notice'),
      scrollable: true,
      icon: CircleAvatar(
        radius: 28,
        backgroundColor: color.withValues(alpha: .12),
        child: Icon(icon, color: context.colors.tone(color), size: 30),
      ),
      title: Text(data.title ?? title),
      content: Semantics(liveRegion: true, child: Text(data.message)),
      actions: [
        if (data.onAction != null)
          TextButton(
            onPressed: () {
              final action = data.onAction!;
              Navigator.of(context).pop();
              action();
            },
            child: Text(data.actionLabel ?? 'View'),
          ),
        FilledButton(
          key: const Key('notice-dismiss'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Got it'),
        ),
      ],
    );
  }
}
