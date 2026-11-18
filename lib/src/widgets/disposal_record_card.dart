import 'package:flutter/material.dart';
import '../models/smart_bin_disposal_data.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

String disposalItemTitle(SmartBinDisposal record) => switch (record.itemType) {
  'usb_cable' => 'USB cable',
  'wired_earphones' => 'Wired earphones',
  'phone_charger' => 'Phone charger',
  'computer_mouse' => 'Computer mouse',
  _ => record.itemLabel,
};

Color disposalStatusColor(SmartBinDisposal record) =>
    switch (record.disposalStatus) {
      'accepted' => AppColors.green,
      'rejected' => AppColors.red,
      'pending' => AppColors.amber,
      _ => AppColors.blue,
    };

IconData _itemIcon(SmartBinDisposal record) => switch (record.itemType) {
  'usb_cable' => Icons.cable_outlined,
  'wired_earphones' => Icons.headphones_outlined,
  'phone_charger' => Icons.power_outlined,
  'computer_mouse' => Icons.mouse_outlined,
  _ => Icons.recycling,
};

class DisposalDemoLabel extends StatelessWidget {
  const DisposalDemoLabel({super.key});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: context.colors.field,
      border: Border.all(color: context.colors.lineSoft),
      borderRadius: BorderRadius.circular(AppRadii.pill),
    ),
    child: Text(
      'Demo',
      style: TextStyle(fontSize: 12, color: context.colors.muted),
    ),
  );
}

class DisposalHistoryCard extends StatelessWidget {
  const DisposalHistoryCard({
    super.key,
    required this.record,
    required this.recordedAt,
    required this.onTap,
  });
  final SmartBinDisposal record;
  final String recordedAt;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: EdgeInsets.zero,
    child: Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _ItemIcon(record: record),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          disposalItemTitle(record),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          record.binCode,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right,
                    color: context.colors.muted,
                    size: 22,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (record.isDemo) const DisposalDemoLabel(),
                    StatusBadge(
                      record.statusLabel,
                      color: disposalStatusColor(record),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(
                    Icons.schedule_outlined,
                    size: 15,
                    color: context.colors.muted,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      recordedAt,
                      style: TextStyle(
                        fontSize: 12,
                        color: context.colors.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class DisposalRecordDetails extends StatelessWidget {
  const DisposalRecordDetails({
    super.key,
    required this.record,
    required this.recordedAt,
    this.verifiedAt,
  });
  final SmartBinDisposal record;
  final String recordedAt;
  final String? verifiedAt;

  @override
  Widget build(BuildContext context) {
    final tone = context.colors.tone(disposalStatusColor(record));
    final message = switch (record.disposalStatus) {
      'rejected' => 'This item was not accepted. No points were awarded.',
      'accepted' =>
        'This item was accepted. View Rewards for the points recorded in your wallet.',
      'reviewed' =>
        'This disposal has been reviewed. View Rewards for any points recorded.',
      _ => 'Your item is waiting for a recognition result.',
    };
    return SurfaceCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _ItemIcon(record: record),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  disposalItemTitle(record),
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusBadge(
                record.statusLabel,
                color: disposalStatusColor(record),
              ),
              if (record.isDemo) const DisposalDemoLabel(),
            ],
          ),
          Divider(height: 32, color: context.colors.lineSoft),
          InfoRow(label: 'Smart Bin code', value: record.binCode),
          const SizedBox(height: 16),
          InfoRow(label: 'Recorded', value: recordedAt),
          if (verifiedAt != null) ...[
            const SizedBox(height: 16),
            InfoRow(label: 'Verified', value: verifiedAt!),
          ],
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: tone.withValues(alpha: .08),
              borderRadius: BorderRadius.circular(AppRadii.sm),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  record.disposalStatus == 'accepted'
                      ? Icons.check_circle_outline
                      : record.disposalStatus == 'rejected'
                      ? Icons.cancel_outlined
                      : Icons.info_outline,
                  color: tone,
                  size: 21,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSurface,
                      height: 1.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (record.isDemo)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'Demo disposal · Hardware checks were skipped.',
                style: TextStyle(fontSize: 12, color: context.colors.muted),
              ),
            ),
          const SizedBox(height: 12),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: Material(
              color: Colors.transparent,
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: 8),
                title: const Text(
                  'Reference details',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                children: [
                  _Reference(label: 'Disposal ID', value: record.disposalId),
                  const SizedBox(height: 14),
                  _Reference(label: 'QR session ID', value: record.qrSessionId),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemIcon extends StatelessWidget {
  const _ItemIcon({required this.record});
  final SmartBinDisposal record;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(11),
    decoration: BoxDecoration(
      color: context.colors.greenSoft,
      borderRadius: BorderRadius.circular(AppRadii.sm),
    ),
    child: Icon(_itemIcon(record), size: 23, color: context.colors.greenDeep),
  );
}

class _Reference extends StatelessWidget {
  const _Reference({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(label, style: TextStyle(fontSize: 12, color: context.colors.muted)),
      const SizedBox(height: 5),
      SelectableText(value, style: const TextStyle(fontSize: 12)),
    ],
  );
}
