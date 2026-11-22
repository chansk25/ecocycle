import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart';
import '../../services/document_store.dart';
import '../../services/marketplace_store.dart';
import '../../services/receipt_pdf.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/order_item_thumbnail.dart';
import '../../widgets/marketplace_purchase_points.dart';
import '../../services/reward_store.dart';

/// Resolve a notification against the buyer's current order before showing actions.
class CustomerOrderByIdPage extends StatefulWidget {
  const CustomerOrderByIdPage({super.key, required this.orderId, this.store});
  final String orderId;
  final MarketplaceStore? store;

  @override
  State<CustomerOrderByIdPage> createState() => _CustomerOrderByIdPageState();
}

class _CustomerOrderByIdPageState extends State<CustomerOrderByIdPage> {
  late final store =
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);
  late Future<List<MarketplaceOrder>> orders = store.loadOrders(
    orderId: widget.orderId,
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<List<MarketplaceOrder>>(
    future: orders,
    builder: (context, snapshot) {
      final order = snapshot.data
          ?.where((o) => o.orderId == widget.orderId)
          .firstOrNull;
      if (order != null) return OrderDetailPage(order: order, store: store);
      return Scaffold(
        appBar: AppBar(title: const Text('Order details')),
        body: Center(
          child: snapshot.connectionState != ConnectionState.done
              ? const AppLoadingIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      snapshot.hasError
                          ? marketplaceErrorMessage(snapshot.error!)
                          : 'This order is no longer available to you.',
                    ),
                    TextButton(
                      onPressed: () => setState(() {
                        orders = store.loadOrders(orderId: widget.orderId);
                      }),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
        ),
      );
    },
  );
}

/// Project 1 Figure 4.26: a marketplace purchase, its delivery and any
/// cancellation or return request (Figure 4.27).
class OrderDetailPage extends StatefulWidget {
  const OrderDetailPage({
    super.key,
    required this.order,
    this.store,
    this.documents,
    this.onChanged,
    this.rewards,
  });

  final MarketplaceOrder order;
  final MarketplaceStore? store;
  final DocumentStore? documents;
  final RewardStore? rewards;

  /// Called after the customer sends a request, so the order list refreshes.
  final VoidCallback? onChanged;

  @override
  State<OrderDetailPage> createState() => _OrderDetailPageState();
}

class _OrderDetailPageState extends State<OrderDetailPage> {
  late MarketplaceOrder _order = widget.order;
  bool _sending = false;
  bool _requested = false;
  bool _demoReturnWindowEnded = false;

  MarketplaceStore get _store =>
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);

  void _message(String text) => AppNotice.show(context, text);

  Future<void> _request(String type) async {
    final result = await showEcoDialog<(String, String)>(
      context: context,
      builder: (_) => _ReturnRequestDialog(type: type),
    );
    if (result == null || !mounted) return;
    setState(() => _sending = true);
    try {
      await _store.requestReturn(_order.orderId, result.$1, result.$2);
      try {
        final orders = await _store.loadOrders(orderId: _order.orderId);
        if (mounted) {
          setState(() {
            _order = orders.firstWhere(
              (order) => order.orderId == _order.orderId,
              orElse: () => _order,
            );
          });
        }
      } catch (_) {
        // The request is saved; hide the button until the page reloads.
        if (mounted) setState(() => _requested = true);
      }
      if (!mounted) return;
      widget.onChanged?.call();
      _message(
        type == 'cancel'
            ? 'Cancellation requested. EcoCycle will reply in your notifications.'
            : 'Return requested. EcoCycle will reply in your notifications.',
      );
    } catch (error) {
      if (mounted) _message(marketplaceErrorMessage(error));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    final payment = order.payment;
    final request = order.returnRequest;
    final delivered = order.status == 'completed' ? order.completedAt : null;
    final available = _requested || _demoReturnWindowEnded
        ? null
        : order.requestTypeAvailable();
    final marketplaceStore = widget.store;
    final rewards =
        widget.rewards ??
        (marketplaceStore is SupabaseMarketplaceStore
            ? SupabaseRewardStore(marketplaceStore.client)
            : null);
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
          if (rewards != null)
            MarketplacePurchasePointsCard(
              key: ValueKey('${order.orderId}:${request?.status}'),
              orderId: order.orderId,
              store: rewards,
              onDemoWindowEnded: () {
                if (mounted && !_demoReturnWindowEnded) {
                  setState(() => _demoReturnWindowEnded = true);
                }
              },
            ),
          for (final item in order.items) ...[
            SurfaceCard(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  OrderItemThumbnail(item: item, size: 84),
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
                          style: TextStyle(color: context.colors.muted),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Qty ${item.quantity}',
                          style: TextStyle(
                            color: context.colors.muted,
                            fontSize: 12,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          formatRm(item.subtotal),
                          style: TextStyle(
                            color: context.colors.green,
                            fontSize: 17,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if (delivered != null && item.warrantyMonths > 0)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Warranty until ${formatDay(_addMonths(delivered, item.warrantyMonths))}',
                              style: TextStyle(
                                color: context.colors.muted,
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
                Divider(height: 20, color: context.colors.line),
                InfoRow(label: 'Placed', value: formatDayTime(order.createdAt)),
                if (order.discountCents > 0)
                  InfoRow(
                    label: 'Reward voucher',
                    value: '-${formatRm(order.discountCents / 100)}',
                  ),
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
          if (order.courierName != null) ...[
            const SizedBox(height: 12),
            _TrackingCard(order: order),
          ],
          if (request != null) ...[
            const SizedBox(height: 12),
            _RequestStatusCard(request: request),
          ],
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
                ? order.status == 'refunded'
                      ? 'Cancelled before shipping.'
                      : 'EcoCycle is preparing your device.'
                : 'On its way · ${formatDayTime(order.shippedAt!)}'
                      '${order.courierName == null ? '' : ' · ${order.courierName}'}',
            active: order.shippedAt != null,
          ),
          TimelineStep(
            title: 'Delivered',
            subtitle: order.completedAt == null
                ? 'Delivery is confirmed by EcoCycle.'
                : 'Delivered · ${formatDayTime(order.completedAt!)}',
            active: order.completedAt != null,
          ),
          if (order.status == 'refunded')
            TimelineStep(
              title: 'Refunded',
              subtitle: request?.refundedAt == null
                  ? 'Refunded to your original payment method.'
                  : '${formatRm(request!.refundAmount ?? order.totalAmount)} · '
                        '${formatDayTime(request.refundedAt!)}',
              active: true,
            ),
          if (payment != null) ...[
            const SizedBox(height: 6),
            FilledButton.icon(
              key: const Key('view-receipt'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PaymentReceiptPage(
                    order: order,
                    documents: widget.documents,
                  ),
                ),
              ),
              icon: const Icon(AppIcons.receipt),
              label: const Text('View receipt'),
            ),
          ],
          if (available != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('request-return'),
              onPressed: _sending ? null : () => _request(available),
              icon: const Icon(AppIcons.undo),
              label: Text(
                available == 'cancel'
                    ? 'Cancel order and get a refund'
                    : 'Request a return',
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                available == 'cancel'
                    ? 'Possible until EcoCycle ships the order.'
                    : 'Possible until ${formatDayTime(order.completedAt!.add(returnWindow))}.',
                textAlign: TextAlign.center,
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _TrackingCard extends StatelessWidget {
  const _TrackingCard({required this.order});

  final MarketplaceOrder order;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Row(
      children: [
        const SoftIcon(icon: AppIcons.truck, color: AppColors.purple, size: 44),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                order.courierName!,
                style: const TextStyle(fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 3),
              SelectableText(
                order.trackingNo ?? '-',
                key: const Key('tracking-number'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Copy tracking number',
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(text: order.trackingNo ?? ''),
            );
            if (context.mounted) {
              AppNotice.show(
                context,
                'Tracking number copied. Paste it on the courier website.',
              );
            }
          },
          icon: const Icon(AppIcons.clipboard),
        ),
      ],
    ),
  );
}

class _RequestStatusCard extends StatelessWidget {
  const _RequestStatusCard({required this.request});

  final ReturnRequest request;

  @override
  Widget build(BuildContext context) {
    final color = switch (request.status) {
      'requested' => AppColors.amber,
      'approved' => AppColors.blue,
      'rejected' => AppColors.red,
      _ => AppColors.green,
    };
    final next = switch (request.status) {
      'requested' => 'EcoCycle will review it and reply in your notifications.',
      'approved' =>
        request.isCancel
            ? 'Your order will not ship. The refund is being sent.'
            : 'EcoCycle will arrange collection of the device and send the refund.',
      'rejected' =>
        request.adminNote == null
            ? 'Contact EcoCycle if you have questions.'
            : 'Reason: ${request.adminNote}',
      _ =>
        '${formatRm(request.refundAmount ?? 0)} refunded to your original '
            'payment method. Banks can take 5-10 working days to show it.',
    };
    return SurfaceCard(
      key: const Key('request-status'),
      color: color.withValues(alpha: 0.06),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(AppIcons.undo, color: context.colors.tone(color)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${request.typeLabel} request',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          StatusBadge(request.statusLabel, color: color),
          Divider(height: 20, color: context.colors.line),
          InfoRow(label: 'Reason', value: request.reasonLabel),
          InfoRow(label: 'Sent', value: formatDayTime(request.requestedAt)),
          if (request.refundRef != null)
            InfoRow(label: 'Refund reference', value: request.refundRef!),
          const SizedBox(height: 6),
          Text(next, style: const TextStyle(height: 1.35)),
        ],
      ),
    );
  }
}

class _ReturnRequestDialog extends StatefulWidget {
  const _ReturnRequestDialog({required this.type});

  final String type;

  @override
  State<_ReturnRequestDialog> createState() => _ReturnRequestDialogState();
}

class _ReturnRequestDialogState extends State<_ReturnRequestDialog> {
  final _details = TextEditingController();
  late String _reason = widget.type == 'cancel' ? 'changed_mind' : 'defective';
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  void _send() {
    final details = _details.text.trim();
    if (details.length < 10 || details.length > 1000) {
      setState(() => _error = 'Describe the problem (10-1000 characters).');
      return;
    }
    Navigator.pop(context, (_reason, details));
  }

  @override
  Widget build(BuildContext context) {
    final cancel = widget.type == 'cancel';
    final reasons = returnReasons.entries.where(
      (entry) => !cancel || const {'changed_mind', 'other'}.contains(entry.key),
    );
    return EcoDialog(
      form: true,
      cancelAction: TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Keep order'),
      ),
      title: Text(cancel ? 'Cancel this order?' : 'Request a return'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              cancel
                  ? 'If EcoCycle approves before shipping, the full amount is '
                        'refunded to your original payment method.'
                  : 'Returns are accepted within 7 days of delivery. Keep the '
                        'device and accessories together; EcoCycle arranges '
                        'collection after approval.',
              style: TextStyle(color: context.colors.muted, height: 1.35),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('return-reason'),
              initialValue: _reason,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Reason'),
              items: [
                for (final entry in reasons)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) => setState(() => _reason = value ?? _reason),
            ),
            const SizedBox(height: 16),
            TextField(
              key: const Key('return-details'),
              controller: _details,
              minLines: 3,
              maxLines: 5,
              maxLength: 1000,
              decoration: InputDecoration(
                labelText: cancel ? 'Tell us why' : 'What is wrong?',
                alignLabelWithHint: true,
                errorText: _error,
              ),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const Key('send-return'),
          onPressed: _send,
          child: Text(cancel ? 'Request cancellation' : 'Send request'),
        ),
      ],
    );
  }
}

/// Project 1 Figure 4.24: the payment receipt for one order.
class PaymentReceiptPage extends StatefulWidget {
  const PaymentReceiptPage({super.key, required this.order, this.documents});

  final MarketplaceOrder order;
  final DocumentStore? documents;

  @override
  State<PaymentReceiptPage> createState() => _PaymentReceiptPageState();
}

class _PaymentReceiptPageState extends State<PaymentReceiptPage> {
  bool _saving = false;

  MarketplaceOrder get order => widget.order;

  Future<void> _downloadPdf(MarketplacePayment payment) async {
    setState(() => _saving = true);
    try {
      final bytes = await buildReceiptPdf(order);
      await (widget.documents ??
              SupabaseDocumentStore(Supabase.instance.client))
          .saveAndOpen(
            'receipts/${receiptRef(payment.paymentId)}.pdf',
            bytes,
            'application/pdf',
          );
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          documentErrorMessage(error),
          kind: NoticeKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _receiptText(MarketplacePayment payment) => [
    'EcoCycle payment receipt',
    'Receipt: ${receiptRef(payment.paymentId)}',
    'Order: ${orderRef(order.orderId)}',
    for (final item in order.items)
      '${item.productName} x ${item.quantity}: ${formatRm(item.subtotal)}',
    if (order.discountCents > 0)
      'Reward voucher: -${formatRm(order.discountCents / 100)}',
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
                        style: TextStyle(
                          color: context.colors.muted,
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
                Divider(height: 22, color: context.colors.line),
                for (final item in order.items)
                  AmountRow(
                    label: '${item.productName} × ${item.quantity}',
                    value: formatRm(item.subtotal),
                  ),
                AmountRow(label: 'Subtotal', value: formatRm(subtotal)),
                if (order.discountCents > 0)
                  AmountRow(
                    label: 'Reward voucher',
                    value: '-${formatRm(order.discountCents / 100)}',
                  ),
                AmountRow(
                  label: 'Amount paid',
                  value: formatRm(payment.amount),
                  emphasized: true,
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
                Divider(height: 22, color: context.colors.line),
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
          FilledButton.icon(
            key: const Key('download-receipt'),
            onPressed: _saving ? null : () => _downloadPdf(payment),
            icon: _saving
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: AppLoadingIndicator(
                      strokeWidth: 2.2,
                      color: context.colors.muted,
                    ),
                  )
                : const Icon(AppIcons.download),
            label: Text(_saving ? 'Preparing PDF...' : 'Download PDF receipt'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('copy-receipt'),
            onPressed: () async {
              await Clipboard.setData(
                ClipboardData(text: _receiptText(payment)),
              );
              if (context.mounted) {
                AppNotice.show(context, 'Receipt copied.');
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
