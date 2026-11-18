import 'package:flutter/material.dart';

import '../theme/app_icons.dart';
import '../theme/app_theme.dart';

/// A consistent, accessible rating for both a submitted review and its editor.
class CollectionRating extends StatelessWidget {
  const CollectionRating({
    super.key,
    required this.label,
    required this.value,
    this.onChanged,
    this.enabled = true,
  });

  final String label;
  final int? value;
  final ValueChanged<int>? onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final score = (value ?? 0).clamp(0, 5);
    final editable = onChanged != null;
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            textAlign: TextAlign.start,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: context.colors.muted,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Wrap(
                spacing: editable ? 0 : 4,
                children: [
                  for (var star = 1; star <= 5; star++)
                    if (editable)
                      IconButton(
                        tooltip: '$label: $star stars',
                        onPressed: enabled ? () => onChanged!(star) : null,
                        icon: Icon(
                          star <= score ? AppIcons.starSolid : AppIcons.star,
                          color: context.colors.amber,
                          size: 26,
                        ),
                      )
                    else
                      Icon(
                        star <= score ? AppIcons.starSolid : AppIcons.star,
                        color: context.colors.amber,
                        size: 24,
                      ),
                ],
              ),
              Text(
                value == null || score == 0 ? 'Not rated' : '$score/5',
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ],
      ),
    );
    return editable
        ? content
        : Semantics(
            label: label,
            value: value == null ? 'Not rated' : '$score out of 5 stars',
            child: ExcludeSemantics(child: content),
          );
  }
}
