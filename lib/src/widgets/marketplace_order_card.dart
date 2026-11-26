import 'package:flutter/material.dart';

import '../models/marketplace_order.dart';
import '../models/service_flow_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'app_loading_indicator.dart';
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
        Row(
          children: [
            Expanded(
              child: Text(
                'Order ${orderRef(order.orderId)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            OrderStatusBadge(order.status),
          ],
        ),
        const Divider(height: 22),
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
            Text(
              '${formatDay(malaysiaClock(order.createdAt))} · ${order.paymentStatus ?? 'Pending'}',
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
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: onOpen,
            icon: const Icon(AppIcons.receipt),
            label: Text(
              order.status == 'shipped'
                  ? 'Shipment details'
                  : 'Details & receipt',
            ),
          ),
        ),
      ],
    ),
  );
}

class CustomerOrderList extends StatefulWidget {
  const CustomerOrderList({
    super.key,
    required this.orders,
    required this.loading,
    required this.error,
    required this.onRetry,
    required this.onOpen,
    this.onBrowse,
  });
  final List<MarketplaceOrder> orders;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onBrowse;
  final ValueChanged<MarketplaceOrder> onOpen;
  @override
  State<CustomerOrderList> createState() => _CustomerOrderListState();
}

class _CustomerOrderListState extends State<CustomerOrderList> {
  String filter = 'All';
  bool matches(MarketplaceOrder o) => switch (filter) {
    'To ship' => o.status == 'processing',
    'In transit' => o.status == 'shipped',
    'Delivered' => o.status == 'completed',
    'After-sales' => o.returnRequest != null || o.status == 'refunded',
    _ => true,
  };
  @override
  Widget build(BuildContext context) {
    if (widget.loading) return const Center(child: AppLoadingIndicator());
    if (widget.error case final error?) {
      return SurfaceCard(
        child: Column(
          children: [
            Text(error),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: widget.onRetry,
              icon: const Icon(AppIcons.refresh),
              label: const Text('Try again'),
            ),
          ],
        ),
      );
    }
    final shown = widget.orders.where(matches);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.orders.isNotEmpty) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final name in const [
                'All',
                'To ship',
                'In transit',
                'Delivered',
                'After-sales',
              ])
                ChoiceChip(
                  key: ValueKey('my-orders-$name'),
                  label: Text(name),
                  selected: filter == name,
                  onSelected: (_) => setState(() => filter = name),
                ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (shown.isEmpty)
          SurfaceCard(
            child: Column(
              children: [
                const Icon(AppIcons.package, size: 32),
                const SizedBox(height: 10),
                Text(
                  widget.orders.isEmpty
                      ? 'No paid orders yet.'
                      : 'No orders in this view.',
                ),
                if (widget.orders.isEmpty && widget.onBrowse != null) ...[
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: widget.onBrowse,
                    child: const Text('Browse devices'),
                  ),
                ],
              ],
            ),
          ),
        for (final order in shown)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: MarketplaceOrderCard(
              order: order,
              onOpen: () => widget.onOpen(order),
            ),
          ),
      ],
    );
  }
}
