import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/marketplace_order.dart';
import '../../services/marketplace_store.dart';
import '../../theme/app_icons.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/marketplace_order_card.dart';
import 'order_detail_page.dart';

/// Direct profile entry; does not require loading available marketplace stock.
class MyOrdersPage extends StatefulWidget {
  const MyOrdersPage({super.key, this.store});

  final MarketplaceStore? store;

  @override
  State<MyOrdersPage> createState() => _MyOrdersPageState();
}

class _MyOrdersPageState extends State<MyOrdersPage> {
  MarketplaceStore get _store =>
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);
  List<MarketplaceOrder> _orders = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    // Reconcile a recent Stripe checkout, but still show existing orders if
    // the payment service is temporarily unreachable.
    try {
      await _store.syncCheckout();
    } catch (_) {}
    try {
      final orders = await _store.loadOrders();
      if (mounted) setState(() => _orders = orders);
    } catch (error) {
      if (mounted) setState(() => _error = marketplaceErrorMessage(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('My orders'),
      actions: [
        IconButton(
          tooltip: 'Refresh orders',
          onPressed: _loading ? null : _load,
          icon: _loading
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(AppIcons.refresh),
        ),
      ],
    ),
    body: AppPage(
      maxWidth: 600,
      children: [
        const Text('Track purchases, deliveries and returns.'),
        const SizedBox(height: 16),
        if (_error != null)
          SurfaceCard(
            child: Column(
              children: [
                Text(_error!),
                TextButton.icon(
                  onPressed: _load,
                  icon: const Icon(AppIcons.refresh),
                  label: const Text('Try again'),
                ),
              ],
            ),
          )
        else if (!_loading && _orders.isEmpty)
          const SurfaceCard(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Column(
                children: [
                  Icon(AppIcons.package, size: 38),
                  SizedBox(height: 12),
                  Text('No paid orders yet.'),
                ],
              ),
            ),
          ),
        for (final order in _orders) ...[
          MarketplaceOrderCard(
            order: order,
            onOpen: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => OrderDetailPage(
                  order: order,
                  store: _store,
                  onChanged: _load,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
      ],
    ),
  );
}
