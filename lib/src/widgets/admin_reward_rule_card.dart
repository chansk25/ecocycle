import 'package:flutter/material.dart';
import '../theme/app_icons.dart';
import '../models/reward_data.dart';
import '../models/service_flow_data.dart' show formatDayTime;
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'reward_publication_badge.dart';

const smartBinRewardItems = {
  'usb_cable': 'USB cable',
  'phone_charger': 'Phone charger',
  'wired_earphones': 'Wired earphones',
  'computer_mouse': 'Computer mouse',
};

String rewardRuleItemLabel(String category) {
  final text = smartBinRewardItems[category] ?? category.replaceAll('_', ' ');
  return text.isEmpty
      ? 'Reward rule'
      : '${text[0].toUpperCase()}${text.substring(1)}';
}

class AdminRewardRuleCard extends StatelessWidget {
  const AdminRewardRuleCard({
    super.key,
    required this.rule,
    required this.onEdit,
    required this.onDelete,
    this.onToggle,
  });

  final RewardRule rule;
  final VoidCallback? onEdit, onDelete, onToggle;
  bool get marketplace => rule.sourceType == 'marketplace_order';
  Color _accent(BuildContext context) =>
      marketplace ? context.colors.blue : context.colors.green;
  Color _accentSoft(BuildContext context) =>
      marketplace ? context.colors.blueSoft : context.colors.greenSoft;

  Widget _heading(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: _accentSoft(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(
          rule.sourceType == 'marketplace_order'
              ? Icons.shopping_bag_outlined
              : smartBinItemIcon(rule.itemCategory),
          color: _accent(context),
          size: 25,
        ),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              rule.sourceType == 'marketplace_order'
                  ? 'Marketplace purchases'
                  : rewardRuleItemLabel(rule.itemCategory),
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: context.colors.ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              rewardSourceLabel(rule.sourceType),
              style: TextStyle(fontSize: 13, color: context.colors.muted),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _status(BuildContext context) =>
      RewardPublicationBadge(active: rule.isActive, activeLabel: 'Active');

  Widget _points(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: _accentSoft(context).withValues(alpha: .45),
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: Text(
            '${rule.basePoints} ${rule.basePoints == 1 ? 'point' : 'points'}',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: _accent(context),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          switch (rule.sourceType) {
            'smart_bin_disposal' => 'per accepted item',
            'marketplace_order' => 'per RM10 spent',
            _ => 'base points',
          },
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
      ],
    ),
  );

  Widget _actions(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      IconButton(
        tooltip: 'Edit rule',
        onPressed: onEdit,
        icon: const Icon(Icons.edit_outlined, size: 22),
        color: context.colors.ink,
      ),
      PopupMenuButton<String>(
        tooltip: 'More rule actions',
        enabled: onToggle != null || onDelete != null,
        icon: Icon(Icons.more_vert, color: context.colors.ink, size: 24),
        onSelected: (action) =>
            action == 'state' ? onToggle?.call() : onDelete?.call(),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'state',
            enabled: onToggle != null,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  rule.isActive
                      ? Icons.pause_circle_outline
                      : Icons.play_circle_outline,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    rule.isActive ? 'Deactivate rule' : 'Activate rule',
                  ),
                ),
              ],
            ),
          ),
          if (rule.sourceType != 'marketplace_order')
            PopupMenuItem(
              value: 'delete',
              enabled: onDelete != null,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.delete_outline,
                    color: context.colors.red,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Delete rule',
                    style: TextStyle(color: context.colors.red),
                  ),
                ],
              ),
            ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(20),
    child: LayoutBuilder(
      builder: (context, constraints) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (constraints.maxWidth >= 820 &&
              MediaQuery.textScalerOf(context).scale(1) <= 1.2)
            Row(
              children: [
                Expanded(child: _heading(context)),
                const SizedBox(width: 24),
                SizedBox(width: 180, child: _points(context)),
                const SizedBox(width: 24),
                SizedBox(
                  width: 124,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _actions(context),
                      const SizedBox(height: 10),
                      _status(context),
                    ],
                  ),
                ),
              ],
            )
          else ...[
            Row(
              children: [_status(context), const Spacer(), _actions(context)],
            ),
            const SizedBox(height: 14),
            _heading(context),
            const SizedBox(height: 14),
            _points(context),
          ],
          if (rule.sourceType != 'smart_bin_disposal' && !marketplace) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: context.colors.lineSoft),
            const SizedBox(height: 12),
            Text(
              '${rule.weightPointsPerKg} points/kg · Maximum ${rule.maxPoints} points',
              style: TextStyle(fontSize: 13, color: context.colors.muted),
            ),
            Text(
              'Campaign bonus: ${rule.campaignBonusPoints} · rounding: ${rule.roundingMode}',
              style: TextStyle(fontSize: 13, color: context.colors.muted),
            ),
            if (rule.campaignStartAt != null)
              Text(
                'Campaign: ${rule.campaignStartAt!.toLocal()} — ${rule.campaignEndAt!.toLocal()}',
                style: TextStyle(fontSize: 13, color: context.colors.muted),
              ),
            Text(
              'From ${formatDayTime(rule.effectiveFrom)}${rule.effectiveTo == null ? '' : ' to ${formatDayTime(rule.effectiveTo!)}'}',
              style: TextStyle(fontSize: 13, color: context.colors.muted),
            ),
          ],
        ],
      ),
    ),
  );
}
