import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'app_notice.dart';

/// One review step: selected item, consequence, explicit action, then Cancel.
Future<bool?> showEcoConfirmation({
  required BuildContext context,
  required String title,
  String? target,
  String? subtitle,
  required String message,
  required String confirmLabel,
  bool destructive = false,
  bool Function()? canConfirm,
  Listenable? changes,
}) => showEcoDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (context) {
    Widget dialog() {
      final available = canConfirm?.call() ?? true;
      return EcoDialog(
        form: true,
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: available
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (target != null) ...[
                      EcoConfirmationTarget(title: target, subtitle: subtitle),
                      const SizedBox(height: 16),
                    ],
                    Text(message),
                  ],
                )
              : const Text(
                  'This action is no longer available. Close this window and try again.',
                ),
        ),
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        actions: [
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(backgroundColor: context.colors.red)
                : null,
            onPressed: !available
                ? null
                : () {
                    // Recheck at the actual click, even without a rebuild notification.
                    Navigator.pop(context, canConfirm?.call() ?? true);
                  },
            child: Text(confirmLabel),
          ),
        ],
      );
    }

    return changes == null
        ? dialog()
        : AnimatedBuilder(animation: changes, builder: (_, _) => dialog());
  },
);

class EcoConfirmationTarget extends StatelessWidget {
  const EcoConfirmationTarget({super.key, required this.title, this.subtitle});
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    // On a glass dialog the subject sits in an inset well, not a boxed panel.
    decoration: EcoDialogSkin.of(context)
        ? BoxDecoration(
            color: Theme.of(context).brightness == Brightness.dark
                ? Colors.white.withValues(alpha: .07)
                : context.colors.ink.withValues(alpha: .05),
            borderRadius: BorderRadius.circular(AppRadii.lg),
          )
        : BoxDecoration(
            color: context.colors.field,
            border: Border.all(color: context.colors.lineSoft),
            borderRadius: BorderRadius.circular(14),
          ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: context.colors.ink,
            height: 1.3,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 6),
          Text(
            subtitle!,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              letterSpacing: .7,
              fontWeight: FontWeight.w500,
              color: context.colors.muted,
            ),
          ),
        ],
      ],
    ),
  );
}
