import 'package:flutter/material.dart';
import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

/// The carrier website supplies live scans. This view only projects EcoCycle records.
class ParcelProgress extends StatelessWidget {
  const ParcelProgress({super.key, required this.order});
  final MarketplaceOrder order;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final cancelled =
        order.status == 'refunded' &&
        order.shippedAt == null &&
        order.completedAt == null;
    final paid = order.isPaid || order.paymentStatus == 'refunded';
    final step = order.completedAt != null || order.status == 'completed'
        ? 2
        : order.shippedAt != null || order.status == 'shipped'
        ? 1
        : paid
        ? 0
        : -1;
    final headline = cancelled
        ? 'Cancelled before shipping'
        : switch (step) {
            2 => 'Parcel delivered',
            1 => 'Parcel shipped',
            0 => 'Preparing your parcel',
            _ => 'Awaiting payment',
          };
    final events = <({DateTime? time, String label})>[
      if (cancelled)
        (
          time: order.returnRequest?.refundedAt,
          label: 'Order refunded before dispatch',
        ),
      if (!cancelled && step >= 2)
        (
          time: order.completedAt,
          label: switch (order.deliveryBasis) {
            'courier' => 'Delivery confirmed by the courier',
            'customer' => 'Delivery confirmed by the customer',
            _ => 'Delivery recorded',
          },
        ),
      if (!cancelled && step >= 1)
        (
          time: order.shippedAt,
          label: order.courierName == null
              ? 'Parcel dispatched'
              : 'Dispatched with ${order.courierName}',
        ),
      if (paid)
        (
          time: order.payment?.paidAt ?? order.createdAt,
          label: 'Paid order received for processing',
        ),
    ];
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Delivery progress',
                  style: Theme.of(
                    context,
                  ).textTheme.labelLarge?.copyWith(color: c.muted),
                ),
              ),
              Text(
                'Malaysia time (MYT)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            headline,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
          ),
          if (!cancelled) ...[
            const SizedBox(height: 18),
            LayoutBuilder(
              builder: (context, box) => Stack(
                children: [
                  Positioned(
                    top: 17,
                    left: box.maxWidth / 6,
                    right: box.maxWidth / 6,
                    child: Container(height: 2, color: c.line),
                  ),
                  if (step > 0)
                    Positioned(
                      top: 17,
                      left: box.maxWidth / 6,
                      width: box.maxWidth / 3 * step,
                      child: Container(height: 2, color: c.green),
                    ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final (i, (icon, label)) in const [
                        (Icons.inventory_2_outlined, 'Processing'),
                        (Icons.local_shipping_outlined, 'Shipped'),
                        (Icons.task_alt, 'Delivered'),
                      ].indexed)
                        Expanded(
                          child: Semantics(
                            label:
                                '$label, ${i == step
                                    ? 'current'
                                    : i < step
                                    ? 'complete'
                                    : 'upcoming'}',
                            excludeSemantics: true,
                            child: Column(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: i <= step ? c.greenSoft : c.panel,
                                    border: Border.all(
                                      color: i <= step ? c.green : c.line,
                                    ),
                                  ),
                                  child: Icon(
                                    icon,
                                    size: 19,
                                    color: i <= step ? c.green : c.muted,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  label,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: i <= step ? c.ink : c.muted,
                                    fontWeight: i == step
                                        ? FontWeight.w800
                                        : FontWeight.w500,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (events.isNotEmpty) ...[
            const Divider(height: 26),
            for (final (i, e) in events.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 5),
                      child: Icon(
                        Icons.circle,
                        size: 9,
                        color: i == 0 ? c.green : c.line,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.label,
                            style: TextStyle(
                              color: i == 0 ? c.ink : c.muted,
                              fontWeight: i == 0
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                          Text(
                            e.time == null
                                ? 'Time not recorded'
                                : formatMalaysiaDayTime(
                                    e.time!,
                                    showZone: false,
                                  ),
                            style: TextStyle(fontSize: 12, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
