import '../../widgets/orders_route_refresh.dart';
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

class _MyOrdersPageState extends State<MyOrdersPage>
    with WidgetsBindingObserver, OrdersRouteRefresh<MyOrdersPage> {
  int _revision = 0;
  @override
  void refreshVisibleOrders() => _load(sync: false);
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true) {
      _load();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  MarketplaceStore get _store =>
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);
  List<MarketplaceOrder> _orders = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  Future<void> _load({bool sync = true}) async {
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
    });
    // Reconcile a recent Stripe checkout, but still show existing orders if
    // the payment service is temporarily unreachable.
    try {
      if (sync) await _store.syncCheckout();
    } catch (_) {}
    try {
      final orders = await _store.loadOrders();
      if (mounted && revision == _revision) setState(() => _orders = orders);
    } catch (error) {
      if (mounted && revision == _revision) {
        setState(() => _error = marketplaceErrorMessage(error));
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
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
      onRefresh: () async {
        if (!_loading) await _load();
      },
      maxWidth: 600,
      children: [
        const Text('Track purchases, deliveries and returns.'),
        const SizedBox(height: 16),
        CustomerOrderList(
          orders: _orders,
          loading: _loading,
          error: _error,
          onRetry: _load,
          onOpen: (order) => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => OrderDetailPage(
                order: order,
                store: _store,
                onChanged: _load,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}
