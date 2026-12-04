import 'package:flutter/material.dart';
import '../models/reward_voucher_data.dart';
import '../models/service_flow_data.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

String ownedVoucherStatus(RewardVoucher voucher) =>
    voucher.displayStatus == 'issued' && !voucher.usable
    ? 'expired'
    : voucher.displayStatus;

class OwnedVoucherCard extends StatelessWidget {
  const OwnedVoucherCard({super.key, required this.voucher});
  final RewardVoucher voucher;

  @override
  Widget build(BuildContext context) {
    final displayStatus = ownedVoucherStatus(voucher);
    final status = switch (displayStatus) {
      'issued' => 'Available',
      'used' => 'Used',
      'expired' => 'Expired',
      'reserved' => 'Reserved',
      'cancelled' => 'Cancelled',
      _ => displayStatus,
    };
    final color = voucher.usable
        ? AppColors.green
        : ['expired', 'cancelled'].contains(displayStatus)
        ? AppColors.red
        : AppColors.blue;
    return SurfaceCard(
      padding: const EdgeInsets.all(14),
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
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: context.accentSoft,
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_offer_outlined,
                      size: 17,
                      color: context.accentDeep,
                    ),
                    const SizedBox(width: 9),
                    Text(
                      'RM ${(voucher.offer.discountCents / 100).toStringAsFixed(2)}',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: context.accentDeep,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'OFF',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: context.accentDeep,
                      ),
                    ),
                  ],
                ),
              ),
              StatusBadge(status, color: color),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            voucher.offer.title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 14,
            runSpacing: 5,
            children: [
              _VoucherLine(
                icon: Icons.shopping_bag_outlined,
                text:
                    'Min. order RM ${(voucher.offer.minimumSpendCents / 100).toStringAsFixed(2)}',
              ),
              _VoucherLine(
                icon: Icons.schedule_outlined,
                text: '${displayStatus == 'expired' ? 'Expired' : 'Expires'} ${formatMalaysiaDayTime(voucher.expiresAt)}',
              ),
            ],
          ),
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
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Icon(icon, size: 17, color: context.colors.muted),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: context.colors.muted),
        ),
      ),
    ],
  );
}
