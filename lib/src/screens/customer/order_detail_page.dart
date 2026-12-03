import '../../widgets/app_confirmation.dart';
import '../../widgets/parcel_progress.dart';
import '../../widgets/return_parcel.dart';
import 'package:url_launcher/url_launcher.dart';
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

  Future<void> _reload() {
    setState(() => orders = store.loadOrders(orderId: widget.orderId));
    return waitForPageRead(orders);
  }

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
        body: AppPage(
          onRefresh: _reload,
          children: [
            if (snapshot.connectionState != ConnectionState.done)
              const Center(child: AppLoadingIndicator())
            else ...[
              Text(
                snapshot.hasError
                    ? marketplaceErrorMessage(snapshot.error!)
                    : 'This order is no longer available to you.',
              ),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ],
          ],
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

  bool _refreshing = false;
  bool _unavailable = false;
  int _refreshVersion = 0;
  late RewardStore? _rewards = _resolveRewards();

  RewardStore? _resolveRewards() {
    final store = widget.store;
    return widget.rewards ??
        (store is SupabaseMarketplaceStore
            ? SupabaseRewardStore(store.client)
            : null);
  }

  @override
  void didUpdateWidget(OrderDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rewards != widget.rewards ||
        oldWidget.store != widget.store) {
      _rewards = _resolveRewards();
    }
  }

  Future<void> _refreshOrder() async {
    if (_refreshing || _sending) return;
    setState(() => _refreshing = true);
    try {
      final rows = await _store.loadOrders(orderId: _order.orderId);
      if (!mounted) return;
      final updated = rows
          .where((row) => row.orderId == _order.orderId)
          .firstOrNull;
      setState(() {
        _unavailable = updated == null;
        if (updated != null) {
          _order = updated;
          _refreshVersion++;
          _requested = false;
        }
      });
    } catch (e) {
      if (mounted) _message(marketplaceErrorMessage(e));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _message(String text) => AppNotice.show(context, text);

  Future<void> _customerAction({ReturnRequest? withdraw}) async {
    if (_sending || _refreshing) return;
    final accepted = await showEcoConfirmation(
      context: context,
      title: withdraw == null
          ? 'Have you received your order?'
          : 'Withdraw this return?',
      target: orderRef(_order.orderId),
      message: withdraw == null
          ? 'Confirm after you have the parcel. Your original return deadline still applies.'
          : 'EcoCycle will stop reviewing this request. You can apply again within the original return window.',
      confirmLabel: withdraw == null ? 'Confirm receipt' : 'Withdraw return',
      destructive: withdraw != null,
    );
    if (accepted != true || !mounted || _sending || _refreshing) return;
    setState(() => _sending = true);
    late String message;
    try {
      if (withdraw == null) {
        await _store.acknowledgeDelivery(_order.orderId);
        message = 'Receipt confirmed.';
      } else {
        await _store.withdrawReturn(withdraw.returnId);
        message = 'Return request withdrawn.';
      }
      widget.onChanged?.call();
    } catch (error) {
      message = marketplaceErrorMessage(error);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (!mounted) return;
    await _refreshOrder();
    if (mounted) _message(message);
  }

  Future<void> _parcelMissing() async {
    if (_sending || _refreshing) return;
    final ok = await showEcoConfirmation(
      context: context,
      title: 'Report a missing parcel?',
      target: orderRef(_order.orderId),
      message:
          'EcoCycle will check the delivery with the courier. Any pending automatic confirmation will be paused.',
      confirmLabel: 'Report missing parcel',
    );
    if (ok != true || !mounted || _sending) return;
    setState(() => _sending = true);
    try {
      await (_store as ParcelIssueStore).reviewParcel(_order.orderId);
      widget.onChanged?.call();
    } catch (e) {
      if (mounted) _message(marketplaceErrorMessage(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (mounted) await _refreshOrder();
  }

  Future<void> _request(String type) async {
    final result = await showEcoDialog<(String, String)>(
      context: context,
      builder: (_) => _ReturnRequestDialog(type: type),
    );
    if (result == null || !mounted || _refreshing) return;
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
    if (_unavailable) {
      return Scaffold(
        appBar: AppBar(title: const Text('Order details')),
        body: AppPage(
          onRefresh: _refreshOrder,
          children: const [Text('This order is no longer available to you.')],
        ),
      );
    }
    final order = _order;
    final payment = order.payment;
    final hasReceipt =
        payment?.paymentStatus == 'paid' ||
        payment?.paymentStatus == 'refunded';
    final paymentLabel = switch (payment?.paymentStatus) {
      'refunded' => 'Refunded',
      'paid' => 'Paid',
      'failed' => 'Payment failed',
      _ => 'Pending',
    };
    final request = order.returnRequest;
    final delivered = order.status == 'completed' ? order.completedAt : null;
    final available = _requested || _demoReturnWindowEnded
        ? null
        : order.requestTypeAvailable();
    final rewards = _rewards;
    final delivery = <Widget>[
      ParcelProgress(order: order),
      if (order.courierName != null) ...[
        const SizedBox(height: 12),
        _TrackingCard(order: order),
      ],
    ];
    return Scaffold(
      appBar: AppBar(),
      body: AppPage(
        onRefresh: _refreshOrder,
        maxWidth: 540,
        children: [
          ScreenTitle(
            title: 'Order Detail',
            subtitle: 'Marketplace purchase · ${orderRef(order.orderId)}',
            trailing: OrderStatusBadge(order.status),
          ),
          const SizedBox(height: 10),
          if (request != null) ...[
            const SizedBox(height: 12),
            _RequestStatusCard(
              request: request,
              store: () => _store,
              onWithdraw: _sending || _refreshing
                  ? null
                  : () => _customerAction(withdraw: request),
              onChanged: () async {
                await _refreshOrder();
                widget.onChanged?.call();
              },
            ),
          ],
          if (request != null &&
              (delivered != null ||
                  order.completedAt != null ||
                  order.status == 'refunded'))
            // A plain disclosure row: the delivery cards it reveals are
            // cards already and must not sit inside another one.
            PlainExpansion(
              child: ExpansionTile(
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                childrenPadding: const EdgeInsets.only(top: 4, bottom: 8),
                title: const Text(
                  'Original delivery',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                ),
                children: delivery,
              ),
            )
          else
            ...delivery,
          if (order.customerReceivedAt case final time?) ...[
            const SizedBox(height: 10),
            InfoRow(
              label: 'Receipt confirmed by you',
              value: formatMalaysiaDayTime(time),
            ),
          ] else if (order.autoReceivedAt case final time?) ...[
            InfoRow(
              label: 'Receipt automatically confirmed',
              value: formatMalaysiaDayTime(time),
            ),
          ] else if (delivered != null &&
              order.isPaid &&
              !order.parcelIssueOpen) ...[
            if (order.receiptDueAt != null && !(request?.isOpen ?? false))
              InfoRow(
                label: 'Automatic confirmation',
                value: formatMalaysiaDayTime(order.receiptDueAt!),
              ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _sending || _refreshing
                  ? null
                  : () => _customerAction(),
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('I have received my order'),
            ),
          ],
          const SizedBox(height: 16),
          if (order.parcelIssueOpen)
            const InfoRow(
              label: 'Parcel enquiry',
              value: 'Under review by EcoCycle',
            ),
          if (order.parcelResolution case final String resolution)
            InfoRow(label: 'Delivery investigation', value: resolution),
          if (delivered != null &&
              order.isPaid &&
              !order.parcelIssueOpen &&
              order.customerReceivedAt == null &&
              (widget.store == null || widget.store is ParcelIssueStore))
            OutlinedButton.icon(
              onPressed: _sending || _refreshing ? null : _parcelMissing,
              icon: const Icon(Icons.local_shipping_outlined),
              label: const Text('Parcel not received'),
            ),
          if (rewards != null)
            MarketplacePurchasePointsCard(
              key: ValueKey('${order.orderId}:${request?.status}'),
              orderId: order.orderId,
              store: rewards,
              refreshVersion: _refreshVersion,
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
                              'Warranty until ${formatDay(_addMonths(malaysiaClock(delivered), item.warrantyMonths))}',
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
                      paymentLabel,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ],
                ),
                Divider(height: 20, color: context.colors.line),
                InfoRow(
                  label: 'Placed',
                  value: formatMalaysiaDayTime(order.createdAt),
                ),
                if (order.discountCents > 0)
                  InfoRow(
                    label: 'Reward voucher',
                    value: '-${formatRm(order.discountCents / 100)}',
                  ),
                if (order.refundVoucherOutcome case final outcome?)
                  InfoRow(
                    label: 'Voucher after refund',
                    value: outcome == 'restored'
                        ? 'Returned to My vouchers at refund'
                        : 'Expired before refund',
                  ),
                InfoRow(label: 'Total', value: formatRm(order.totalAmount)),
                if (payment != null)
                  InfoRow(
                    label: 'Payment',
                    value: paymentMethodLabel(payment.paymentMethod),
                  ),
                if (order.recipient case final recipient?) ...[
                  InfoRow(label: 'Recipient', value: recipient.name),
                  InfoRow(label: 'Contact number', value: recipient.phone),
                  InfoRow(label: 'Postcode', value: recipient.postcode),
                ],
                InfoRow(label: 'Delivery', value: order.deliveryAddress),
              ],
            ),
          ),
          if (hasReceipt) ...[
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
                    : 'Possible until ${formatMalaysiaDayTime(order.completedAt!.add(returnWindow))}.',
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
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const SoftIcon(
              icon: AppIcons.truck,
              color: AppColors.purple,
              size: 44,
            ),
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
              onPressed: (order.trackingNo ?? '').isEmpty
                  ? null
                  : () async {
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
        if (trackingSiteFor(order.courierName) case final site?) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const Key('track-parcel'),
            onPressed: () async {
              try {
                if (await launchUrl(
                  site,
                  mode: LaunchMode.externalApplication,
                )) {
                  return;
                }
              } catch (_) {}
              if (context.mounted) {
                AppNotice.show(
                  context,
                  'Could not open the courier website. Copy the tracking number and try again.',
                );
              }
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Track parcel'),
          ),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Copy the tracking number to check with this courier.'),
          ),
      ],
    ),
  );
}

class _RequestStatusCard extends StatelessWidget {
  const _RequestStatusCard({
    required this.request,
    required this.store,
    required this.onChanged,
    required this.onWithdraw,
  });
  final MarketplaceStore Function() store;
  final VoidCallback onChanged;
  final VoidCallback? onWithdraw;

  final ReturnRequest request;

  @override
  Widget build(BuildContext context) {
    final color = switch (request.status) {
      'withdrawn' => context.colors.muted,
      'requested' => AppColors.amber,
      'approved' => AppColors.blue,
      'rejected' => AppColors.red,
      _ => AppColors.green,
    };
    final next = switch (request.status) {
      'withdrawn' => 'You withdrew this return before review.',
      'requested' => 'EcoCycle will review it and reply in your notifications.',
      'approved' => switch (request.refundState) {
        'failed' || 'error' || 'requires_action' || 'canceled' =>
          'EcoCycle is reviewing a refund issue. You can follow its progress here.',
        'pending' || 'processing' =>
          'Your refund is processing. Check here for confirmation.',
        'succeeded' => 'Refund confirmed. Your order record is updating.',
        _ =>
          request.isCancel
              ? 'Cancellation approved. Your refund is awaiting submission.'
              : request.inspectionPassed == true
              ? 'EcoCycle will submit the refund to your original payment method.'
              : request.inspectionPassed == false
              ? 'EcoCycle will follow up on the inspection findings.'
              : request.receivedAt != null
              ? 'EcoCycle will inspect the returned devices.'
              : request.returnSentAt != null
              ? 'EcoCycle will update this order when your parcel arrives.'
              : 'Follow the posting instructions below.',
      },
      'rejected' =>
        request.adminNote == null
            ? 'Contact EcoCycle if you have questions.'
            : 'Reason: ${request.adminNote}',
      _ =>
        '${request.refundAmount == null ? 'Payment' : formatRm(request.refundAmount!)} refunded to your original '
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
          StatusBadge(
            request.statusLabel,
            color:
                request.status == 'approved' &&
                    const {
                      'failed',
                      'error',
                      'requires_action',
                      'canceled',
                    }.contains(request.refundState)
                ? AppColors.amber
                : color,
          ),
          Divider(height: 20, color: context.colors.line),
          if (request.status == 'refunded') ...[
            if (request.refundAmount != null)
              InfoRow(
                label: 'Refunded to original payment method',
                value: formatRm(request.refundAmount!),
              ),
            if (request.refundedAt != null)
              InfoRow(
                label: 'Refunded at',
                value: formatMalaysiaDayTime(request.refundedAt!),
              ),
          ],
          InfoRow(label: 'Reason', value: request.reasonLabel),
          InfoRow(
            label: 'Sent',
            value: formatMalaysiaDayTime(request.requestedAt),
          ),
          if (request.refundRef != null)
            InfoRow(label: 'Refund reference', value: request.refundRef!),
          const SizedBox(height: 6),
          Text(next, style: const TextStyle(height: 1.35)),
          if (!request.isCancel && request.status == 'requested') ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: onWithdraw,
              icon: const Icon(Icons.undo),
              label: const Text('Withdraw return request'),
            ),
          ],
          ReturnParcelDetails(
            request: request,
            store: store,
            onChanged: onChanged,
          ),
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
                        'device and accessories together. After approval, open this order for the return address and post-by date.',
              style: TextStyle(color: context.colors.muted, height: 1.35),
            ),
            const SizedBox(height: 12),
            ecoSelectField<String>(
              context,
              key: const Key('return-reason'),
              initialValue: _reason,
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
    if (order.refundedAmount case final amount?) ...[
      'Status: Refunded',
      'Amount refunded: ${formatRm(amount)}',
      'Net paid: ${formatRm(order.netPaid)}',
      if (order.returnRequest?.refundedAt case final moment?)
        'Refunded at: ${formatMalaysiaDayTime(moment)}',
      if (order.returnRequest?.refundRef case final ref?)
        'Refund reference: $ref',
    ],
    'Method: ${paymentMethodLabel(payment.paymentMethod)}',
    if (payment.paidAt != null)
      'Paid: ${formatMalaysiaDayTime(payment.paidAt!)}',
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
                gradient: refunded ? null : AppGradients.brand,
                color: refunded ? context.colors.blueSoft : null,
                shape: BoxShape.circle,
                boxShadow: refunded ? null : AppShadows.glow(AppColors.green),
              ),
              child: Icon(
                refunded ? Icons.undo_rounded : AppIcons.check,
                color: refunded ? context.colors.blue : Colors.white,
                size: 50,
              ),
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
                  emphasized: !refunded,
                ),
                if (order.refundedAmount case final amount?) ...[
                  AmountRow(
                    label: 'Amount refunded',
                    value: formatRm(amount),
                    emphasized: true,
                  ),
                  AmountRow(label: 'Net paid', value: formatRm(order.netPaid)),
                  if (order.returnRequest?.refundedAt case final moment?)
                    InfoRow(
                      label: 'Refunded at',
                      value: formatMalaysiaDayTime(moment),
                    ),
                  if (order.returnRequest?.refundRef case final ref?)
                    InfoRow(label: 'Refund reference', value: ref),
                ],
                const SizedBox(height: 4),
                if (payment.paidAt != null)
                  InfoRow(
                    label: 'Paid',
                    value: formatMalaysiaDayTime(payment.paidAt!),
                  ),
                InfoRow(
                  label: 'Payment reference',
                  value: payment.transactionRef,
                ),
                InfoRow(
                  label: 'Warranty record',
                  value: warranty == 0
                      ? 'Not included'
                      : "Linked · $warranty month${warranty == 1 ? '' : 's'}",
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
