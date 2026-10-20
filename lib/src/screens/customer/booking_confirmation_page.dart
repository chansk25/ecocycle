import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/service_flow_data.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

/// Shown right after a pickup request, with the booking reference.
class BookingConfirmationPage extends StatelessWidget {
  const BookingConfirmationPage({
    super.key,
    required this.bookingId,
    required this.deviceName,
    required this.pickupAddress,
    required this.pickupDate,
    required this.pickupTime,
    required this.payout,
    required this.certificateRequested,
    this.estimatedPrice,
  });

  final String bookingId;
  final String deviceName;
  final String pickupAddress;
  final DateTime pickupDate;
  final String pickupTime;
  final PayoutDetails payout;
  final bool certificateRequested;
  final double? estimatedPrice;

  @override
  Widget build(BuildContext context) {
    final reference = bookingRef(bookingId);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
          icon: const Icon(AppIcons.close),
        ),
      ),
      body: AppPage(
        maxWidth: 480,
        children: [
          Center(
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                gradient: AppGradients.brand,
                shape: BoxShape.circle,
                boxShadow: AppShadows.glow(AppColors.green),
              ),
              child: const Icon(AppIcons.check, color: Colors.white, size: 52),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'Pickup requested',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          const Text(
            'We will confirm your slot and assign a collector.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.muted),
          ),
          const SizedBox(height: 18),
          SurfaceCard(
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Booking reference',
                        style: TextStyle(color: AppColors.muted),
                      ),
                    ),
                    Text(
                      reference,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy reference',
                      visualDensity: VisualDensity.compact,
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: reference));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('$reference copied.')),
                          );
                        }
                      },
                      icon: const Icon(AppIcons.clipboard, size: 18),
                    ),
                  ],
                ),
                const Divider(height: 18, color: AppColors.line),
                InfoRow(label: 'Device', value: deviceName),
                if (estimatedPrice != null)
                  InfoRow(
                    label: 'Estimated value',
                    value: formatRm(estimatedPrice!),
                  ),
                InfoRow(
                  label: 'Pickup',
                  value:
                      '${formatDay(pickupDate)} · ${pickupTime.replaceAll('-', ' - ')}',
                ),
                InfoRow(label: 'Address', value: pickupAddress),
                InfoRow(
                  label: 'Payout',
                  value: switch (payout.method) {
                    PayoutMethod.cash => payout.method.label,
                    PayoutMethod.duitnow =>
                      'DuitNow · ${maskAccount(payout.accountRef)}',
                    PayoutMethod.bankTransfer =>
                      '${payout.bankName} · ${maskAccount(payout.accountRef)}',
                  },
                ),
                InfoRow(
                  label: 'Data wipe',
                  value: certificateRequested
                      ? 'Consent given · certificate requested'
                      : 'Consent given',
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            'What happens next',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          const TimelineStep(
            title: 'Request received',
            subtitle: 'You will get a notification when the slot is confirmed.',
            active: true,
          ),
          const TimelineStep(
            title: 'Collector assigned',
            subtitle: 'Track the collector live on the pickup day.',
          ),
          const TimelineStep(
            title: 'Handover check',
            subtitle:
                'Show the 6-digit handover code in Activity to your collector.',
          ),
          const TimelineStep(
            title: 'Final offer and payout',
            subtitle:
                'Accept the inspected price; you are paid by your chosen method.',
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('booking-confirmation-done'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(AppIcons.history),
            label: const Text('View in Activity'),
          ),
        ],
      ),
    );
  }
}
