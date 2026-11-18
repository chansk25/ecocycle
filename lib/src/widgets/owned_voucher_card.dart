import 'package:flutter/material.dart';
import '../models/reward_voucher_data.dart';
import '../models/service_flow_data.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

class OwnedVoucherCard extends StatelessWidget {
  const OwnedVoucherCard({super.key, required this.voucher});
  final RewardVoucher voucher;

  @override
  Widget build(BuildContext context) {
    final status = switch (voucher.displayStatus) {
      'issued' => 'Available',
      'used' => 'Used',
      'expired' => 'Expired',
      'reserved' => 'Reserved',
      'cancelled' => 'Cancelled',
      _ => voucher.displayStatus,
    };
    final color = voucher.usable
        ? AppColors.green
        : ['expired', 'cancelled'].contains(voucher.displayStatus)
        ? AppColors.red
        : AppColors.blue;
    return SurfaceCard(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: context.colors.greenSoft,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_offer_outlined,
                      size: 21,
                      color: context.colors.greenDeep,
                    ),
                    const SizedBox(width: 9),
                    Text(
                      'RM ${(voucher.offer.discountCents / 100).toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        color: context.colors.greenDeep,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'OFF',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: context.colors.greenDeep,
                      ),
                    ),
                  ],
                ),
              ),
              StatusBadge(status, color: color),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            voucher.offer.title,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          _VoucherLine(
            icon: Icons.shopping_bag_outlined,
            text:
                'Minimum order RM ${(voucher.offer.minimumSpendCents / 100).toStringAsFixed(2)}',
          ),
          const SizedBox(height: 9),
          _VoucherLine(
            icon: Icons.schedule_outlined,
            text: 'Expires ${formatDayTime(voucher.expiresAt)}',
          ),
          if (voucher.usable) ...[
            Divider(height: 28, color: context.colors.lineSoft),
            Text(
              'Apply at Marketplace checkout.',
              style: TextStyle(fontSize: 12, color: context.colors.muted),
            ),
          ],
        ],
      ),
    );
  }
}

class _VoucherLine extends StatelessWidget {
  const _VoucherLine({required this.icon, required this.text});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 17, color: context.colors.muted),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
      ),
    ],
  );
}
