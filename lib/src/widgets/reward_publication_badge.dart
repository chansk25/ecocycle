import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class RewardPublicationBadge extends StatelessWidget {
  const RewardPublicationBadge({
    super.key,
    required this.active,
    this.activeLabel = 'Published',
  });
  final bool active;
  final String activeLabel;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
    decoration: BoxDecoration(
      color: active ? context.colors.greenSoft : context.colors.field,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: active
            ? context.colors.green.withValues(alpha: .14)
            : context.colors.lineSoft,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          active ? Icons.check_circle_outline : Icons.pause_circle_outline,
          size: 15,
          color: active ? context.colors.green : context.colors.muted,
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            active ? activeLabel : 'Inactive',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: active ? context.colors.green : context.colors.muted,
            ),
          ),
        ),
      ],
    ),
  );
}
