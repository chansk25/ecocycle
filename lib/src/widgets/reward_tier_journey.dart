import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Milestones use the authoritative server level, not the spendable balance.
/// Lifetime earnings come from the full server ledger, not available points.
class RewardTierJourney extends StatelessWidget {
  const RewardTierJourney({
    super.key,
    required this.currentTier,
    this.lifetimeEarnedPoints,
  });
  final String currentTier;
  final int? lifetimeEarnedPoints;
  static const _levels = [
    ('basic', 'Basic', '0–499 qualifying earned points'),
    ('silver', 'Silver', '500–1,999 qualifying earned points'),
    ('gold', 'Gold', '2,000 or more qualifying earned points'),
  ];

  @override
  Widget build(BuildContext context) {
    final current = _levels.indexWhere(
      (level) => level.$1 == currentTier.trim().toLowerCase(),
    );
    final vertical =
        MediaQuery.sizeOf(context).width < 420 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.colors.field,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: context.colors.lineSoft),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            current < 0
                ? 'Your reward journey'
                : 'Current level: ${_levels[current].$2}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Text(
            lifetimeEarnedPoints == null
                ? 'Total earned points: Not available yet'
                : 'Total earned points: $lifetimeEarnedPoints',
            key: const ValueKey('tier-lifetime-earned-points'),
            style: TextStyle(
              color: context.colors.green,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Text(switch (current) {
            0 => 'Next level: Silver at 500 qualifying earned points.',
            1 => 'Next level: Gold at 2,000 qualifying earned points.',
            2 => 'You have reached the highest level.',
            _ => 'Your current level is not listed in this guide.',
          }, style: TextStyle(color: context.colors.muted)),
          const SizedBox(height: 22),
          if (vertical)
            Column(
              children: [
                for (var i = 0; i < _levels.length; i++)
                  _verticalStop(context, i, current),
              ],
            )
          else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (var i = 0; i < _levels.length; i++)
                  Expanded(child: _horizontalStop(context, i, current)),
              ],
            ),
        ],
      ),
    );
  }

  String _state(int i, int current) => i == current
      ? 'You are here'
      : i < current
      ? 'Reached'
      : i == current + 1 && current >= 0
      ? 'Next level'
      : 'Not reached';

  Widget _node(BuildContext context, int i, int current) {
    final isCurrent = i == current;
    final reached = i < current;
    final color = isCurrent
        ? switch (i) {
            1 => context.colors.muted,
            2 => context.colors.amber,
            _ => context.colors.green,
          }
        : reached
        ? context.colors.green
        : context.colors.muted;
    return Container(
      key: ValueKey('tier-node-${_levels[i].$1}'),
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: isCurrent ? 0.16 : 0.08),
        border: Border.all(
          color: isCurrent ? color : context.colors.lineSoft,
          width: isCurrent ? 3 : 1,
        ),
      ),
      child: Icon(
        isCurrent
            ? Icons.workspace_premium
            : reached
            ? Icons.check
            : Icons.lock_outline,
        color: color,
        size: 25,
      ),
    );
  }

  Widget _label(
    BuildContext context,
    int i,
    int current, {
    bool centered = false,
  }) => Column(
    crossAxisAlignment: centered
        ? CrossAxisAlignment.center
        : CrossAxisAlignment.start,
    children: [
      Text(
        _levels[i].$2,
        textAlign: centered ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          fontWeight: i == current ? FontWeight.w900 : FontWeight.w700,
        ),
      ),
      const SizedBox(height: 4),
      Text(
        _levels[i].$3,
        textAlign: centered ? TextAlign.center : TextAlign.start,
        style: TextStyle(color: context.colors.muted, fontSize: 12),
      ),
      const SizedBox(height: 6),
      Text(
        _state(i, current),
        textAlign: centered ? TextAlign.center : TextAlign.start,
        style: TextStyle(
          color: i == current ? context.colors.green : context.colors.muted,
          fontWeight: i == current ? FontWeight.w800 : FontWeight.normal,
          fontSize: 12,
        ),
      ),
    ],
  );

  Widget _horizontalStop(BuildContext context, int i, int current) => Semantics(
    label: '${_levels[i].$2}, ${_levels[i].$3}, ${_state(i, current)}',
    selected: i == current,
    child: ExcludeSemantics(
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 3,
                  color: i == 0
                      ? Colors.transparent
                      : i <= current
                      ? context.colors.green
                      : context.colors.lineSoft,
                ),
              ),
              _node(context, i, current),
              Expanded(
                child: Container(
                  height: 3,
                  color: i == _levels.length - 1
                      ? Colors.transparent
                      : i < current
                      ? context.colors.green
                      : context.colors.lineSoft,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: _label(context, i, current, centered: true),
          ),
        ],
      ),
    ),
  );

  Widget _verticalStop(BuildContext context, int i, int current) => Semantics(
    label: '${_levels[i].$2}, ${_levels[i].$3}, ${_state(i, current)}',
    selected: i == current,
    child: ExcludeSemantics(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                _node(context, i, current),
                if (i < _levels.length - 1)
                  Expanded(
                    child: Container(
                      width: 3,
                      margin: const EdgeInsets.symmetric(vertical: 5),
                      color: i < current
                          ? context.colors.green
                          : context.colors.lineSoft,
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  bottom: i == _levels.length - 1 ? 0 : 24,
                ),
                child: _label(context, i, current),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
