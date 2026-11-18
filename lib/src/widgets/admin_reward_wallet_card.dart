import 'package:flutter/material.dart';
import '../models/reward_data.dart';
import '../theme/app_theme.dart';

/// A compact directory row; the surrounding section owns its shared surface.
class AdminRewardWalletCard extends StatelessWidget {
  const AdminRewardWalletCard({
    super.key,
    required this.account,
    required this.onTap,
  });
  final RewardAccount account;
  final VoidCallback? onTap;

  String get _level => switch (account.tierLevel) {
    'basic' => 'Basic',
    'silver' => 'Silver',
    'gold' => 'Gold',
    _ => account.tierLevel,
  };

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadii.md),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact =
                constraints.maxWidth < 520 ||
                MediaQuery.textScalerOf(context).scale(1) > 1.2;
            final identity = Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: context.colors.field,
                  child: Icon(
                    Icons.person_outline,
                    size: 21,
                    color: context.colors.muted,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    account.displayName,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: context.colors.ink,
                    ),
                  ),
                ),
              ],
            );
            final points = Text(
              '${account.totalPoints} points',
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: context.colors.ink,
              ),
            );
            return compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: identity),
                          const SizedBox(width: 10),
                          Icon(
                            Icons.chevron_right,
                            color: context.colors.muted,
                            size: 21,
                          ),
                        ],
                      ),
                      Padding(
                        padding: const EdgeInsets.only(left: 48, top: 8),
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 14,
                          runSpacing: 5,
                          children: [
                            Text(
                              '$_level level',
                              style: TextStyle(
                                fontSize: 13,
                                color: context.colors.muted,
                              ),
                            ),
                            points,
                          ],
                        ),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: identity),
                      SizedBox(
                        width: 110,
                        child: Text(
                          _level,
                          style: TextStyle(
                            fontSize: 13,
                            color: context.colors.muted,
                          ),
                        ),
                      ),
                      SizedBox(width: 150, child: points),
                      const SizedBox(width: 15),
                      Icon(
                        Icons.chevron_right,
                        color: context.colors.muted,
                        size: 21,
                      ),
                    ],
                  );
          },
        ),
      ),
    ),
  );
}
