import 'package:flutter/material.dart';

import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'order_item_thumbnail.dart';

/// Shared by Market and the profile's order history.
class MarketplaceOrderCard extends StatelessWidget {
  const MarketplaceOrderCard({
    super.key,
    required this.order,
    required this.onOpen,
  });

  final MarketplaceOrder order;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final item in order.items)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OrderItemThumbnail(item: item),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.productName,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'Qty ${item.quantity}',
                        style: TextStyle(
                          color: context.colors.muted,
                          fontSize: 12,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        formatRm(item.subtotal),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        const Divider(height: 18),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OrderStatusBadge(order.status),
            Text(
              '${formatDay(order.createdAt)} · ${order.paymentStatus ?? 'Pending'}',
              style: TextStyle(color: context.colors.muted, fontSize: 13),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          'Total RM ${order.totalAmount.toStringAsFixed(2)}',
          style: TextStyle(
            color: context.colors.green,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          order.deliveryAddress,
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        if (order.courierName != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${order.courierName} · ${order.trackingNo ?? '-'}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        if (order.returnRequest case final request?)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${request.typeLabel}: ${request.statusLabel}',
              style: TextStyle(
                color: context.colors.amber,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        const SizedBox(height: 8),
        Text(
          'Order ${orderRef(order.orderId)}',
          style: TextStyle(color: context.colors.muted, fontSize: 12),
        ),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(AppIcons.receipt),
            label: const Text('Details & receipt'),
          ),
        ),
      ],
    ),
  );
}
