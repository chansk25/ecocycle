import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

String paymentMethodLabel(String method) => switch (method) {
  'stripe_checkout' => 'Stripe Checkout',
  '' => 'Online payment',
  _ => method,
};

/// Project 1 Figure 4.26: a marketplace purchase and its progress.
class OrderDetailPage extends StatelessWidget {
  const OrderDetailPage({super.key, required this.order});

  final MarketplaceOrder order;

  @override
  Widget build(BuildContext context) {
    final payment = order.payment;
    final delivered = order.status == 'completed' ? order.completedAt : null;
    return Scaffold(
      appBar: AppBar(),
      body: AppPage(
        maxWidth: 540,
        children: [
          ScreenTitle(
            title: 'Order Detail',
            subtitle: 'Marketplace purchase · ${orderRef(order.orderId)}',
            trailing: OrderStatusBadge(order.status),
          ),
          const SizedBox(height: 10),
          for (final item in order.items) ...[
            SurfaceCard(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SoftIcon(
                    icon: AppIcons.mobile,
                    color: AppColors.green,
                    size: 52,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.productName,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          [
                            if (item.grade != null) 'Grade ${item.grade}',
                            ?item.capacity,
                            item.warrantyMonths == 0
                                ? 'No warranty'
                                : '${item.warrantyMonths}-month warranty',
                          ].join(' · '),
                          style: const TextStyle(color: AppColors.muted),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatRm(item.subtotal),
                          style: const TextStyle(
                            color: AppColors.green,
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if (delivered != null && item.warrantyMonths > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Warranty until ${formatDay(_addMonths(delivered, item.warrantyMonths))}',
                              style: const TextStyle(
                                color: AppColors.muted,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          SurfaceCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Order ${orderRef(order.orderId)}',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    Text(
                      payment?.paymentStatus == 'refunded'
                          ? 'Refunded'
                          : payment == null
                          ? 'Pending'
                          : 'Paid',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const Divider(height: 20, color: AppColors.line),
                InfoRow(label: 'Placed', value: formatDayTime(order.createdAt)),
                InfoRow(label: 'Total', value: formatRm(order.totalAmount)),
                if (payment != null)
                  InfoRow(
                    label: 'Payment',
                    value: paymentMethodLabel(payment.paymentMethod),
                  ),
                InfoRow(label: 'Delivery', value: order.deliveryAddress),
              ],
            ),
          ),
          const SizedBox(height: 16),
          TimelineStep(
            title: 'Payment confirmed',
            subtitle: payment?.paidAt == null
                ? 'Awaiting payment record.'
                : 'Receipt saved · ${formatDayTime(payment!.paidAt!)}',
            active: payment != null,
          ),
          TimelineStep(
            title: 'Shipped',
            subtitle: order.shippedAt == null
                ? 'EcoCycle is preparing your device.'
                : 'On its way · ${formatDayTime(order.shippedAt!)}',
            active: order.shippedAt != null,
          ),
          TimelineStep(
            title: 'Delivered',
            subtitle: order.completedAt == null
                ? 'Delivery is confirmed by EcoCycle.'
                : 'Delivered · ${formatDayTime(order.completedAt!)}',
            active: order.completedAt != null,
          ),
          if (payment != null) ...[
            const SizedBox(height: 6),
            FilledButton.icon(
              key: const Key('view-receipt'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PaymentReceiptPage(order: order),
                ),
              ),
              icon: const Icon(AppIcons.receipt),
              label: const Text('View receipt'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Project 1 Figure 4.24: the payment receipt for one order.
class PaymentReceiptPage extends StatelessWidget {
  const PaymentReceiptPage({super.key, required this.order});

  final MarketplaceOrder order;

  String _receiptText(MarketplacePayment payment) => [
    'EcoCycle payment receipt',
    'Receipt: ${receiptRef(payment.paymentId)}',
    'Order: ${orderRef(order.orderId)}',
    for (final item in order.items)
      '${item.productName} x ${item.quantity}: ${formatRm(item.subtotal)}',
    'Amount paid: ${formatRm(payment.amount)}',
    'Method: ${paymentMethodLabel(payment.paymentMethod)}',
    if (payment.paidAt != null) 'Paid: ${formatDayTime(payment.paidAt!)}',
    'Reference: ${payment.transactionRef}',
  ].join('\n');

  @override
  Widget build(BuildContext context) {
    final payment = order.payment!;
    final refunded = payment.paymentStatus == 'refunded';
    final warranty = order.items
        .where((item) => item.warrantyMonths > 0)
        .map((item) => item.warrantyMonths)
        .fold<int>(0, (longest, months) => months > longest ? months : longest);
    final subtotal = order.items.fold<double>(
      0,
      (sum, item) => sum + item.subtotal,
    );
    return Scaffold(
      appBar: AppBar(),
      body: AppPage(
        maxWidth: 480,
        children: [
          ScreenTitle(
            title: 'Payment Receipt',
            subtitle: 'Order ${orderRef(order.orderId)} transaction summary',
            trailing: StatusBadge(
              refunded ? 'Refunded' : 'Paid',
              color: refunded ? AppColors.red : AppColors.green,
            ),
          ),
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 92,
              height: 92,
              decoration: BoxDecoration(
                gradient: AppGradients.brand,
                shape: BoxShape.circle,
                boxShadow: AppShadows.glow(AppColors.green),
              ),
              child: const Icon(AppIcons.check, color: Colors.white, size: 50),
            ),
          ),
          const SizedBox(height: 18),
          SurfaceCard(
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Receipt ${receiptRef(payment.paymentId)}',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 15,
                        ),
                      ),
                    ),
                    Text(
                      paymentMethodLabel(payment.paymentMethod),
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                const Divider(height: 22, color: AppColors.line),
                for (final item in order.items)
                  InfoRow(
                    label: '${item.productName} × ${item.quantity}',
                    value: formatRm(item.subtotal),
                  ),
                InfoRow(label: 'Subtotal', value: formatRm(subtotal)),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Amount paid',
                          style: TextStyle(color: AppColors.muted),
                        ),
                      ),
                      Text(
                        formatRm(payment.amount),
                        style: const TextStyle(
                          color: AppColors.green,
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
                if (payment.paidAt != null)
                  InfoRow(label: 'Paid', value: formatDayTime(payment.paidAt!)),
                InfoRow(
                  label: 'Payment reference',
                  value: payment.transactionRef,
                ),
                InfoRow(
                  label: 'Warranty record',
                  value: warranty == 0
                      ? 'Not included'
                      : 'Linked · $warranty months',
                ),
                const Divider(height: 22, color: AppColors.line),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Status',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    Text(
                      refunded ? 'Payment refunded' : 'Payment confirmed',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            key: const Key('copy-receipt'),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: _receiptText(payment)),
              );
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Receipt copied.')),
                );
              }
            },
            icon: const Icon(AppIcons.clipboard),
            label: const Text('Copy receipt'),
          ),
        ],
      ),
    );
  }
}

DateTime _addMonths(DateTime start, int months) {
  final month = start.month + months;
  final year = start.year + (month - 1) ~/ 12;
  final normalized = (month - 1) % 12 + 1;
  final lastDay = DateTime(year, normalized + 1, 0).day;
  return DateTime(year, normalized, start.day > lastDay ? lastDay : start.day);
}
