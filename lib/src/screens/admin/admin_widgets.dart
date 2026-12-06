import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Title row used at the top of admin cards.
class AdminCardTitle extends StatelessWidget {
  const AdminCardTitle(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: AppType.heading(
                  size: 17,
                  weight: FontWeight.w800,
                  color: context.colors.ink,
                  height: 1.25,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: TextStyle(
                    color: context.colors.muted,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

class AdminPanelMessage extends StatelessWidget {
  const AdminPanelMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(22),
    child: Text(text, style: TextStyle(color: context.colors.muted)),
  );
}

class AdminLoading extends StatelessWidget {
  const AdminLoading({super.key});

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(24),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// Asks the admin to confirm an action. Returns true only on confirm.
Future<bool> confirmAdminAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
}) async =>
    await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        title: Text(title),
        content: Text(message),
        actions: [
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: context.colors.red,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    ) ==
    true;

/// A filter's name followed by a small pill holding how many records it
/// lists, for the label of a chip or a segment. [count] is null while the
/// list is still loading, and the name then stands alone.
///
/// The pill has three looks so the eye lands on work first: solid on the
/// selected filter, tinted where there are records, an outline at zero.
class FilterCountLabel extends StatelessWidget {
  const FilterCountLabel(
    this.label,
    this.count, {
    super.key,
    required this.selected,
  });

  final String label;
  final int? count;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final count = this.count;
    if (count == null) return Text(label);
    final c = context.colors;
    final (fill, ink, edge) = selected
        ? (c.green, Theme.of(context).colorScheme.onPrimary, c.green)
        : count == 0
        ? (c.field, c.muted, c.lineSoft)
        : (context.accentSoft, context.accentDeep, context.accentSoft);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 24, minHeight: 20),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: fill,
              shape: StadiumBorder(side: BorderSide(color: edge)),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: ink,
                    fontSize: 11.5,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// [FilterCountLabel] counting a list that is still being read. It listens
/// to the page's own future, so it adds no read.
class FilterListCount extends StatelessWidget {
  const FilterListCount(
    this.label,
    this.list, {
    super.key,
    required this.selected,
  });

  final String label;
  final Future<List<Object?>> list;
  final bool selected;

  @override
  Widget build(BuildContext context) => FutureBuilder<List<Object?>>(
    future: list,
    builder: (context, snapshot) =>
        FilterCountLabel(label, snapshot.data?.length, selected: selected),
  );
}
