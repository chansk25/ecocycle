import 'package:flutter/material.dart';
import '../models/reward_data.dart';
import '../models/service_flow_data.dart' show formatDayTime;
import '../theme/app_theme.dart';
import 'app_widgets.dart';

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
  });

  final RewardRule rule;
  final VoidCallback? onEdit, onDelete;

  IconData get _itemIcon => switch (rule.itemCategory) {
    'usb_cable' => Icons.cable_rounded,
    'phone_charger' => Icons.power_outlined,
    'wired_earphones' => Icons.headphones_outlined,
    'computer_mouse' => Icons.mouse_outlined,
    _ => Icons.recycling_rounded,
  };

  Widget _heading(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(
          color: context.colors.greenSoft,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(_itemIcon, color: context.colors.green, size: 25),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              rewardRuleItemLabel(rule.itemCategory),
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

  Widget _status(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
    decoration: BoxDecoration(
      color: rule.isActive ? context.colors.greenSoft : context.colors.field,
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: rule.isActive
            ? context.colors.green.withValues(alpha: .14)
            : context.colors.lineSoft,
      ),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          rule.isActive
              ? Icons.check_circle_outline
              : Icons.pause_circle_outline,
          size: 15,
          color: rule.isActive ? context.colors.green : context.colors.muted,
        ),
        const SizedBox(width: 6),
        Text(
          rule.isActive ? 'Published' : 'Inactive',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: rule.isActive ? context.colors.green : context.colors.muted,
          ),
        ),
      ],
    ),
  );

  Widget _points(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    decoration: BoxDecoration(
      color: context.colors.greenSoft.withValues(alpha: .45),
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
            '${rule.basePoints} points',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 25,
              fontWeight: FontWeight.w800,
              color: context.colors.green,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          rule.sourceType == 'smart_bin_disposal'
              ? 'per accepted item'
              : 'base points',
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
        enabled: onDelete != null,
        icon: Icon(Icons.more_vert, color: context.colors.ink, size: 24),
        onSelected: (_) => onDelete?.call(),
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'delete',
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.delete_outline, color: context.colors.red, size: 20),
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
          if (rule.sourceType != 'smart_bin_disposal') ...[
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
