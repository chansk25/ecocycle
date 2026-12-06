import '../../widgets/orders_route_refresh.dart';
import 'dart:async';

import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/marketplace_data.dart';
import '../../models/reward_voucher_data.dart';
import '../../services/reward_voucher_store.dart';
import 'voucher_picker_page.dart';
import 'redeem_rewards_page.dart';
import '../../services/reward_store.dart';
import '../../models/reward_data.dart';
import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart' show formatRm, orderRef;
import '../../services/marketplace_store.dart';
import '../../services/marketplace_cart.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/glass.dart';
import '../../widgets/moments.dart';
import '../../widgets/motion.dart';
import '../../widgets/marketplace_product_image.dart';
import '../../widgets/marketplace_order_card.dart';
import 'order_detail_page.dart';
import '../../widgets/marketplace_detail.dart';

enum _MarketFilter { all, phone, tablet }

enum _MarketSort { newest, priceLow, priceHigh }

class MarketplacePage extends StatefulWidget {
  const MarketplacePage({
    super.key,
    this.active = true,
    this.requestedProductId,
    this.requestVersion = 0,
    this.store,
    this.voucherStore,
    this.rewardStore,
    this.onDetailChanged,
  });

  final ValueChanged<bool>? onDetailChanged;
  final bool active;
  final String? requestedProductId;
  final int requestVersion;
  final MarketplaceStore? store;
  final RewardVoucherStore? voucherStore;
  final RewardStore? rewardStore;

  @override
  State<MarketplacePage> createState() => _CustomerMarketSession();
}

class _CustomerMarketSession extends State<MarketplacePage> {
  Stream<String?>? _changes;
  MarketplaceAccountSource? _account;

  void _bind() {
    MarketplaceStore? source = widget.store;
    if (source == null) {
      try {
        source = SupabaseMarketplaceStore(Supabase.instance.client);
      } on AssertionError {
        // Standalone widget previews can run without Supabase.
      }
    }
    _account = source is MarketplaceAccountSource
        ? source as MarketplaceAccountSource
        : null;
    _changes = _account?.cartOwnerChanges;
  }

  @override
  void initState() {
    super.initState();
    _bind();
  }

  @override
  void didUpdateWidget(MarketplacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) _bind();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<String?>(
    stream: _changes,
    builder: (_, _) {
      final owner = _account?.cartOwner;
      return _AccountMarket(key: ValueKey(owner), page: widget, owner: owner);
    },
  );
}

class _AccountMarket extends StatefulWidget {
  const _AccountMarket({super.key, required this.page, required this.owner});
  final MarketplacePage page;
  final String? owner;
  @override
  State<_AccountMarket> createState() => _MarketplacePageState();
}

class _MarketplacePageState extends State<_AccountMarket>
    with WidgetsBindingObserver, OrdersRouteRefresh<_AccountMarket> {
  MarketplacePage get page => widget.page;
  MarketplaceStore get store =>
      page.store ?? SupabaseMarketplaceStore(Supabase.instance.client);

  final _search = TextEditingController();
  final _address = TextEditingController();
  final _recipientName = TextEditingController();
  final _recipientPhone = TextEditingController();
  final _postcode = TextEditingController();
  DeliveryRecipient get _recipient => DeliveryRecipient(
    _recipientName.text,
    _recipientPhone.text,
    _postcode.text,
  );
  String? _orderLoadError;
  late final _draft = MarketplaceCart(widget.owner);
  late final Future<void> _draftReady;
  Map<String, String> get _cart => _draft.items;
  Set<String> get _selectedCartIds => _draft.selected;
  String? _storageNotice;
  List<MarketplaceProduct> _products = [];

  /// One read per opened product; a reload of the catalogue starts again.
  final _refurbishment = <String, Future<RefurbishmentNotes?>>{};
  List<MarketplaceOrder> _orders = [];
  (String, String)? _lastPaymentNotice;
  String? _selectedId;
  String? _error;
  bool _loading = true;
  int _ordersVersion = 0;
  @override
  void refreshVisibleOrders() {
    if (page.active && _showOrders) _loadOrders(sync: false);
  }

  bool _ordersLoading = false;
  bool _busy = false;
  bool _checkingPayment = false;
  bool _showCart = false;
  bool _showReview = false;
  bool _showOrders = false;
  MarketplaceCheckoutLink? _checkoutLink;
  MarketplaceCheckoutState? _pendingCheckout;
  List<MarketplaceProduct> _checkoutProducts = [];
  String? _checkoutError;
  String _checkoutAddress = '';
  String? _directId;
  MarketplaceProduct? _removedDetail;
  String? _priceNotice;
  int _refreshVersion = 0;
  bool _detailReported = false;
  late final RewardStore? _rewards =
      page.rewardStore ??
      (store is SupabaseMarketplaceStore
          ? SupabaseRewardStore((store as SupabaseMarketplaceStore).client)
          : null);
  int _walletRevision = 0;
  void _reloadWallet() {
    _walletRevision++;
  }

  Future<void> _redeem() async {
    final rewards = _rewards;
    if (rewards == null || _busy || _checkingPayment || _checkoutLink != null) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          body: RedeemRewardsPage(
            rewards: rewards,
            vouchers:
                page.voucherStore ??
                SupabaseRewardVoucherStore(Supabase.instance.client),
          ),
        ),
      ),
    );
    if (mounted) setState(_reloadWallet);
  }

  RewardVoucher? _cartVoucher, _directVoucher;
  RewardVoucher? get _voucher =>
      _directId == null ? _cartVoucher : _directVoucher;
  set _voucher(RewardVoucher? value) {
    if (_directId == null) {
      _cartVoucher = value;
    } else {
      _directVoucher = value;
    }
  }

  List<MarketplaceProduct> get _purchaseEntries => _directId == null
      ? _selectedCartEntries
      : _products
            .where((p) => p.productId == _directId && p.available)
            .toList();
  double get _purchaseTotal => _directId == null
      ? _cartTotal
      : _purchaseEntries.fold(0.0, (a, p) => a + p.price);
  _MarketFilter _filter = _MarketFilter.all;
  _MarketSort _sort = _MarketSort.newest;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _search.addListener(_searchChanged);
    _selectedId = page.requestedProductId;
    _draftReady = _draft.restore().catchError((Object _) {
      if (mounted) {
        setState(
          () => _storageNotice = 'Could not restore the cart from this device.',
        );
      }
    });
    _refresh();
  }

  Future<void> _saveCart() async {
    try {
      if (!await _draft.save()) throw StateError('Storage unavailable');
    } catch (_) {
      if (mounted) {
        setState(
          () => _storageNotice = 'Your cart could not be saved on this device.',
        );
      }
    }
  }

  @override
  void didUpdateWidget(covariant _AccountMarket oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (page.requestVersion != oldWidget.page.requestVersion) {
      setState(() {
        _directId = null;
        _removedDetail = null;
        _priceNotice = null;
        _selectedId = page.requestedProductId;
        _showCart = false;
        _showReview = false;
        _showOrders = false;
        _checkoutError = null;
      });
      _refresh();
    } else if (page.active && !oldWidget.page.active) {
      if (_showOrders) {
        _loadOrders();
      } else {
        _refresh();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _search.removeListener(_searchChanged);
    _search.dispose();
    _address.dispose();
    _recipientName.dispose();
    _recipientPhone.dispose();
    _postcode.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && page.active) {
      if (_showOrders) {
        _loadOrders();
      } else {
        _checkPaymentStatus(silent: true);
      }
    }
  }

  void _searchChanged() => setState(() {});

  Future<void> _pullToRefresh() async {
    if (_loading || _busy || _ordersLoading) return;
    if (_showOrders) return _loadOrders();
    if (_showReview && _checkoutLink != null) return _checkPaymentStatus();
    if (_showReview) return _refreshReview();
    return _refresh();
  }

  Future<void> _refresh() async {
    final version = ++_refreshVersion;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
      unawaited(_syncCheckout(silent: true));
    }
    try {
      final products = await store.loadProducts();
      await _draftReady;
      if (!mounted || version != _refreshVersion) return;
      var soldOut = false;
      setState(() {
        final previous = _selected;
        final updated = products
            .where((p) => p.productId == _selectedId)
            .firstOrNull;
        _removedDetail = updated == null ? previous : null;
        if (updated != null &&
            previous != null &&
            previous.price != updated.price) {
          _priceNotice =
              'Price updated from ${previous.priceLabel} to ${updated.priceLabel}.';
        }
        _products = products;
        _refurbishment.clear();
        _loading = false;
        if (_selectedId != null &&
            _removedDetail == null &&
            !products.any((p) => p.productId == _selectedId)) {
          _selectedId = null;
          soldOut = true;
        }
      });
      if (soldOut) {
        _message('That device has been sold or is no longer listed.');
      }
    } catch (error) {
      if (mounted && version == _refreshVersion) {
        setState(() {
          _error = marketplaceErrorMessage(error);
          _loading = false;
        });
      }
    }
  }

  Future<void> _loadOrders({bool sync = true}) async {
    final version = ++_ordersVersion;
    setState(() {
      _showOrders = true;
      _showCart = false;
      _showReview = false;
      _selectedId = null;
      _ordersLoading = true;
      _orderLoadError = null;
    });
    try {
      if (sync) await _syncCheckout(silent: true);
      final orders = await store.loadOrders();
      if (mounted && version == _ordersVersion) {
        setState(() {
          _orders = orders;
          _ordersLoading = false;
          if (_checkoutLink != null &&
              orders.any(
                (order) => order.checkoutId == _checkoutLink!.checkoutId,
              )) {
            _forgetCheckout(
              paidProductIds: orders
                  .where((o) => o.checkoutId == _checkoutLink!.checkoutId)
                  .expand((o) => o.items.map((i) => i.productId)),
            );
          }
        });
      }
    } catch (error) {
      if (mounted && version == _ordersVersion) {
        setState(() {
          _ordersLoading = false;
          _orderLoadError = marketplaceErrorMessage(error);
        });
      }
    }
  }

  Future<void> _openCart() async {
    setState(() {
      if (_checkoutLink == null) _directId = null;
      _removedDetail = null;
      _priceNotice = null;
      _showCart = _checkoutLink == null;
      _showReview = _checkoutLink != null;
      _showOrders = false;
      _selectedId = null;
    });
    await Future.wait([_loadRecipientFields(), _refresh()]);
  }

  Future<void> _loadRecipientFields() async {
    await Future.wait([
      () async {
        try {
          final address = await store.loadDeliveryAddress();
          if (!mounted) return;
          if (_address.text.isEmpty) _address.text = address;
          if (_postcode.text.isEmpty) {
            _postcode.text =
                RegExp(r'\b\d{5}\b').firstMatch(_address.text)?.group(0) ?? '';
          }
        } catch (_) {
          /* Manual address entry remains available. */
        }
      }(),
      () async {
        try {
          final contact = await store.loadRecipient();
          if (!mounted) return;
          if (_recipientName.text.isEmpty) _recipientName.text = contact.name;
          if (_recipientPhone.text.isEmpty) {
            _recipientPhone.text = contact.phone;
          }
          if (_postcode.text.isEmpty) _postcode.text = contact.postcode;
        } catch (_) {
          /* The recipient can be entered manually. */
        }
      }(),
    ]);
    if (mounted) setState(() {});
  }

  void _message(String text) => AppNotice.show(context, text);

  void _forgetCheckout({Iterable<String> paidProductIds = const []}) {
    for (final id in paidProductIds) {
      _cart.remove(id);
      _selectedCartIds.remove(id);
    }
    _checkoutLink = null;
    _draft.checkoutId = null;
    unawaited(_saveCart());
    _pendingCheckout = null;
    _checkoutProducts = [];
    _checkoutAddress = '';
    _voucher = null;
    _directId = null;
  }

  Future<MarketplaceCheckoutState?> _syncCheckout({
    bool silent = false,
    bool beforePayment = false,
  }) async {
    await _draftReady;
    if (!mounted || _checkingPayment || (_busy && !beforePayment)) return null;
    setState(() => _checkingPayment = true);
    try {
      final state = await store
          .syncCheckout(
            checkoutId:
                _checkoutLink?.checkoutId ??
                _pendingCheckout?.checkoutId ??
                _draft.checkoutId,
          )
          .timeout(const Duration(seconds: 20));
      if (!mounted) return null;
      // Keep the checkout reference even if the following order read is offline.
      if (state.checkoutId != null && state.checkoutId != _draft.checkoutId) {
        _draft.checkoutId = state.checkoutId;
        await _saveCart();
        if (!mounted) return null;
      }
      // A recovered checkout may not have an in-memory selection. Read the
      // paid order so only its products are removed from this cart.
      final paidIds = state.kind == MarketplaceCheckoutStateKind.paid
          ? (await store.loadOrders())
                .where((o) => o.checkoutId == state.checkoutId)
                .expand((o) => o.items.map((i) => i.productId))
                .toSet()
          : <String>{};
      if (state.kind == MarketplaceCheckoutStateKind.paid &&
          state.checkoutId == _checkoutLink?.checkoutId) {
        paidIds.addAll(_checkoutProducts.map((p) => p.productId));
      }
      if (!mounted) return null;
      setState(() {
        _checkoutError = null;
        switch (state.kind) {
          case MarketplaceCheckoutStateKind.none:
            _pendingCheckout = null;
          case MarketplaceCheckoutStateKind.open:
          case MarketplaceCheckoutStateKind.processing:
            _pendingCheckout = state;
            if (_checkoutLink != null && state.url != null) {
              _checkoutLink = MarketplaceCheckoutLink(
                _checkoutLink!.checkoutId,
                state.url!,
              );
            }
          case MarketplaceCheckoutStateKind.paid:
          case MarketplaceCheckoutStateKind.expired:
            _forgetCheckout(paidProductIds: paidIds);
            _showReview = false;
        }
      });
      return state;
    } catch (error) {
      if (mounted && !silent) {
        setState(() => _checkoutError = marketplaceErrorMessage(error));
      }
      return null;
    } finally {
      if (mounted) setState(() => _checkingPayment = false);
    }
  }

  Future<void> _checkPaymentStatus({bool silent = false}) async {
    final state = await _syncCheckout(silent: silent);
    if (!mounted || state == null) return;
    switch (state.kind) {
      case MarketplaceCheckoutStateKind.paid:
        await _showReconciledOrder(state.checkoutId);
      case MarketplaceCheckoutStateKind.expired:
        await _refresh();
        if (mounted) _message('Checkout expired. No payment was recorded.');
      case MarketplaceCheckoutStateKind.processing:
        if (!silent) {
          _message(
            state.needsReview
                ? 'EcoCycle is verifying your checkout. Keep your reference.'
                : 'Stripe is still processing your payment. Check again shortly.',
          );
        }
      case MarketplaceCheckoutStateKind.open:
        if (!silent) _message('Payment has not been completed yet.');
      case MarketplaceCheckoutStateKind.none:
        if (!silent) {
          _message('No pending checkout. Check My orders for past payments.');
        }
    }
  }

  Future<void> _showReconciledOrder(String? checkoutId) async {
    await _loadOrders(sync: false);
    if (!mounted ||
        _orderLoadError != null ||
        checkoutId == null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final order = _orders.where((o) => o.checkoutId == checkoutId).firstOrNull;
    if (order == null) return;
    final status = order.payment?.paymentStatus == 'refunded'
        ? 'refunded'
        : order.status;
    if (_lastPaymentNotice == (order.orderId, status)) return;
    _lastPaymentNotice = (order.orderId, status);
    final reference = orderRef(order.orderId);
    _message(switch (status) {
      'refunded' => '$reference has been refunded.',
      'shipped' => '$reference has shipped.',
      'completed' => '$reference has been delivered.',
      'cancelled' => '$reference has been cancelled.',
      'processing' => 'Payment confirmed for $reference.',
      _ => 'Payment status updated. See $reference in My orders.',
    });
  }

  void _back() {
    if (_busy) return;
    setState(() {
      if (_showReview && _checkoutLink == null) {
        _showReview = false;
        _showCart = _directId == null;
        _directId = null;
      } else {
        _removedDetail = null;
        _priceNotice = null;
        if (_checkoutLink == null) _directId = null;
        _showCart = false;
        _showReview = false;
        _showOrders = false;
        _selectedId = null;
      }
      _checkoutError = null;
    });
  }

  MarketplaceProduct? get _selected {
    for (final product in _products) {
      if (product.productId == _selectedId) return product;
    }
    return _removedDetail?.productId == _selectedId ? _removedDetail : null;
  }

  int get _cartCount => _cart.length;
  List<MarketplaceProduct> get _cartEntries => _products
      .where(
        (product) => product.available && _cart.containsKey(product.productId),
      )
      .toList();
  List<MarketplaceProduct> get _selectedCartEntries => _cartEntries
      .where((p) => _selectedCartIds.contains(p.productId))
      .toList();
  double get _cartTotal =>
      _selectedCartEntries.fold(0, (sum, product) => sum + product.price);

  List<MarketplaceProduct> get _visibleProducts {
    final query = _search.text.trim().toLowerCase();
    final result = _products.where((p) {
      final category = switch (_filter) {
        _MarketFilter.all => true,
        _MarketFilter.phone => p.category == 'Smartphone',
        _MarketFilter.tablet => p.category == 'Tablet',
      };
      return category &&
          (query.isEmpty ||
              p.productName.toLowerCase().contains(query) ||
              p.brand.toLowerCase().contains(query));
    }).toList();
    if (_sort == _MarketSort.priceLow) {
      result.sort((a, b) => a.price.compareTo(b.price));
    }
    if (_sort == _MarketSort.priceHigh) {
      result.sort((a, b) => b.price.compareTo(a.price));
    }
    return result;
  }

  void _changeCart(MarketplaceProduct product, int delta) {
    if (delta > 0 &&
        (!product.available || _cart.containsKey(product.productId))) {
      return;
    }
    setState(() {
      if (delta < 0) {
        _cart.remove(product.productId);
        _selectedCartIds.remove(product.productId);
      } else {
        _cart[product.productId] = product.productName;
        _selectedCartIds.add(product.productId);
      }
    });
    unawaited(_saveCart());
  }

  Future<void> _buyNow(MarketplaceProduct product) async {
    if (_busy ||
        _loading ||
        _error != null ||
        !product.available ||
        _removedDetail != null) {
      return;
    }
    if (_checkoutLink != null || _pendingCheckout != null) {
      _message(
        'Finish or cancel your pending checkout before buying another device.',
      );
      return;
    }
    setState(() {
      _directId = product.productId;
      _directVoucher = null;
      _showCart = false;
      _showReview = true;
      _checkoutError = null;
    });
    await _loadRecipientFields();
  }

  void _reviewOrder() {
    if (_selectedCartEntries.isEmpty || _busy) return;
    setState(() {
      _directId = null;
      _showCart = false;
      _showReview = true;
      _checkoutError = null;
    });
  }

  Future<void> _refreshReview() async {
    if (_showReview && _rewards != null) setState(_reloadWallet);
    await _refresh();
    if (mounted) setState(() => _checkoutError = null);
  }

  Future<void> _chooseVoucher() async {
    final selected = await Navigator.of(context).push<RewardVoucher>(
      MaterialPageRoute(
        builder: (_) => VoucherPickerPage(
          selectedId: _voucher?.redemptionId,
          store:
              page.voucherStore ??
              SupabaseRewardVoucherStore(Supabase.instance.client),
          subtotalCents: (_purchaseTotal * 100).round(),
        ),
      ),
    );
    if (selected != null && mounted) {
      setState(() {
        _voucher = selected;
        _checkoutError = null;
      });
    }
  }

  Future<void> _checkout() async {
    if (_purchaseEntries.isEmpty ||
        _loading ||
        _error != null ||
        _busy ||
        _checkingPayment ||
        _checkoutLink != null) {
      return;
    }
    if (_pendingCheckout?.kind == MarketplaceCheckoutStateKind.open ||
        _pendingCheckout?.kind == MarketplaceCheckoutStateKind.processing) {
      setState(
        () => _checkoutError =
            'Check or cancel your earlier checkout before starting another payment.',
      );
      return;
    }
    if (_address.text.trim().length < 10) {
      setState(
        () => _checkoutError = 'Enter a delivery address before payment.',
      );
      return;
    }
    if (_recipient.validationError case final error?) {
      setState(() => _checkoutError = error);
      return;
    }
    final voucher = _voucher;
    if (voucher != null &&
        (!voucher.usable ||
            (_purchaseTotal * 100).round() < voucher.offer.minimumSpendCents ||
            (_purchaseTotal * 100).round() - voucher.offer.discountCents <
                200)) {
      setState(
        () => _checkoutError =
            'This voucher cannot be used for this order. Choose another or remove it.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _checkoutError = null;
    });
    final cart = {for (final p in _purchaseEntries) p.productId: 1};
    final reviewedProducts = List<MarketplaceProduct>.from(_purchaseEntries);
    final reviewedAddress = _address.text.trim();
    final reviewedRecipient = _recipient;
    final reviewedTotalCents =
        (_purchaseTotal * 100).round() - (_voucher?.offer.discountCents ?? 0);
    try {
      final paymentState = await _syncCheckout(beforePayment: true);
      if (!mounted ||
          !_showReview ||
          paymentState?.kind != MarketplaceCheckoutStateKind.none) {
        return;
      }
      if (store case MarketplaceAccountSource account
          when account.cartOwner != widget.owner) {
        return;
      }
      // The server also verifies stock and this reviewed total when reserving.
      final link = await store.startCheckout(
        cart,
        reviewedAddress,
        recipient: reviewedRecipient,
        expectedTotalCents: reviewedTotalCents,
        rewardRedemptionId: voucher?.redemptionId,
      );
      if (!mounted) return;
      setState(() {
        _checkoutLink = link;
        _draft.checkoutId = link.checkoutId;
        _pendingCheckout = MarketplaceCheckoutState(
          kind: MarketplaceCheckoutStateKind.open,
          checkoutId: link.checkoutId,
          url: link.url,
        );
        _checkoutProducts = reviewedProducts;
        _checkoutAddress = [
          reviewedRecipient.name,
          reviewedRecipient.phone,
          reviewedAddress,
          reviewedRecipient.postcode,
        ].join('\n');
      });
      await _saveCart();
      if (!mounted) return;
      if (!await launchUrl(link.url, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not open Stripe Checkout. Use Resume payment.');
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          if (error is MarketplaceCheckoutException &&
              error.checkoutId != null) {
            _draft.checkoutId = error.checkoutId;
            unawaited(_saveCart());
            _pendingCheckout = MarketplaceCheckoutState(
              kind: MarketplaceCheckoutStateKind.processing,
              checkoutId: error.checkoutId,
              needsReview: true,
            );
          }
          _checkoutError = switch (error) {
            MarketplaceCheckoutException(:final message) => message,
            StateError(:final message) => message,
            _ => 'Could not start secure payment. Please try again.',
          };
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelCheckout() async {
    final checkoutId =
        _checkoutLink?.checkoutId ?? _pendingCheckout?.checkoutId;
    if (checkoutId == null || _busy || _checkingPayment) return;
    setState(() => _busy = true);
    try {
      final state = await store.cancelCheckout(checkoutId);
      if (!mounted) return;
      if (state.kind == MarketplaceCheckoutStateKind.paid) {
        final paidIds =
            (await store.loadOrders())
                .where((o) => o.checkoutId == checkoutId)
                .expand((o) => o.items.map((i) => i.productId))
                .toSet()
              ..addAll(_checkoutProducts.map((p) => p.productId));
        if (!mounted) return;
        setState(() => _forgetCheckout(paidProductIds: paidIds));
        await _showReconciledOrder(checkoutId);
      } else if (state.kind == MarketplaceCheckoutStateKind.expired) {
        setState(() {
          _forgetCheckout();
          _showCart = false;
          _showReview = false;
          _checkoutError = null;
        });
        await _refresh();
        if (mounted) _message('Checkout cancelled. Stock is available again.');
      } else if (state.kind == MarketplaceCheckoutStateKind.processing) {
        _message(
          'Stripe is still processing this payment, so it cannot be '
          'cancelled. Check again shortly.',
        );
      } else if (state.kind == MarketplaceCheckoutStateKind.open) {
        _message('Checkout could not be cancelled yet. Try again shortly.');
      } else {
        setState(_forgetCheckout);
        _message('No pending checkout. Check My orders for past payments.');
      }
    } catch (error) {
      if (mounted) _message(marketplaceErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final visible =
        _showReview || (!_showCart && !_showOrders && _selected != null);
    if (visible != _detailReported) {
      _detailReported = visible;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _detailReported == visible) {
          page.onDetailChanged?.call(visible);
        }
      });
    }
    return PopScope(
      canPop:
          !page.active ||
          (!_showCart && !_showReview && !_showOrders && _selected == null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && page.active) _back();
      },
      child: TabSwitchTransition(
        index: _showOrders
            ? 4
            : _showReview
            ? 3
            : _showCart
            ? 2
            : _selected != null
            ? 1
            : 0,
        child: _showOrders
            ? _ordersView()
            : _showReview
            ? _reviewView()
            : _showCart
            ? _cartView()
            : _selected != null
            ? ZoomIn(
                key: ValueKey('market-zoom-${_selected!.productId}'),
                child: _detailView(_selected!),
              )
            : _catalogView(),
      ),
    );
  }

  Widget _cartButton() => TweenAnimationBuilder<double>(
    key: ValueKey(_cartCount),
    tween: Tween(begin: .90, end: 1),
    duration: AppMotion.of(context, AppMotion.medium),
    curve: Curves.easeOutBack,
    builder: (context, scale, child) =>
        Transform.scale(scale: scale, child: child),
    child: Badge(
      key: const Key('market-cart-badge'),
      isLabelVisible: _cartCount > 0,
      label: Text('$_cartCount'),
      child: IconButton(
        key: const Key('market-open-cart'),
        tooltip: 'Open cart',
        onPressed: _openCart,
        icon: const Icon(AppIcons.shoppingBag),
      ),
    ),
  );

  Widget _catalogHeader() => LayoutBuilder(
    builder: (context, constraints) {
      final textScaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      const labelStyle = TextStyle(
        fontFamily: 'Roboto',
        fontSize: 13,
        fontWeight: FontWeight.w800,
      );
      final descriptionStyle = TextStyle(
        fontFamily: 'Roboto',
        color: context.colors.muted,
        fontSize: 14,
        height: 1.34,
        fontWeight: FontWeight.w500,
      );
      double textWidth(String text, TextStyle style) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: direction,
          textScaler: textScaler,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      final titleStyle = TextStyle(
        color: context.colors.ink,
        fontFamily: 'Roboto',
        fontSize: 28,
        fontWeight: FontWeight.w900,
        height: 1.18,
        letterSpacing: -0.4,
      );
      // Keep the two actions beside the title, including on ordinary narrow
      // phones. Use a slightly smaller heading only when the word needs it.
      final headingStyle =
          textWidth('Refurbished', titleStyle) > constraints.maxWidth - 108
          ? titleStyle.copyWith(fontSize: 24)
          : titleStyle;
      final orders = Tooltip(
        message: 'My orders',
        child: FilledButton(
          key: const Key('market-orders'),
          onPressed: _loadOrders,
          style: FilledButton.styleFrom(
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            textStyle: labelStyle,
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(AppIcons.package, size: 20),
              SizedBox(width: 8),
              Text('My orders'),
              SizedBox(width: 4),
              Icon(AppIcons.chevronRight, size: 18),
            ],
          ),
        ),
      );
      final description = Text(
        'Inspected devices ready for a new home',
        style: descriptionStyle,
      );
      // Reserve the button's actual text/icon/padding width and enough room
      // for an unbroken description word, instead of a device-width cutoff.
      final inline =
          constraints.maxWidth >=
          textWidth('My orders', labelStyle) +
              74 +
              12 +
              textWidth('Inspected', descriptionStyle) +
              12;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text('Refurbished Market', style: headingStyle),
                ),
                const SizedBox(width: 12),
                _cartButton(),
                IconButton(
                  tooltip: 'Refresh products',
                  onPressed: _refresh,
                  icon: const Icon(AppIcons.refresh),
                ),
              ],
            ),
          ),
          if (inline)
            Row(
              children: [
                Expanded(child: description),
                const SizedBox(width: 12),
                orders,
              ],
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                description,
                const SizedBox(height: 12),
                Align(alignment: Alignment.centerRight, child: orders),
              ],
            ),
        ],
      );
    },
  );

  Widget _paymentActions(
    MarketplaceCheckoutState state, {
    required bool catalog,
  }) {
    final canResume =
        state.kind == MarketplaceCheckoutStateKind.open && state.url != null;
    final checkLabel = !catalog && _checkoutLink == null
        ? 'Check previous payment'
        : 'Check payment status';
    final checkKey = Key(
      catalog ? 'market-recover-payment' : 'market-check-payment',
    );
    final canCheck = !_busy && !_checkingPayment;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            catalog ? 'Previous checkout' : 'Payment status',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            state.needsReview
                ? 'EcoCycle is verifying your checkout. Keep this reference and check back before paying again.'
                : canResume
                ? 'Your checkout is open. Resume it to finish paying.'
                : 'Waiting for Stripe to confirm your payment.',
          ),
          if (state.needsReview && state.checkoutId != null)
            SelectableText(state.checkoutId!),
          if (catalog && _checkoutError != null)
            Text(_checkoutError!, style: TextStyle(color: context.colors.red)),
          const SizedBox(height: 12),
          if (canResume) ...[
            FilledButton.icon(
              onPressed: canCheck
                  ? () async {
                      try {
                        if (!await launchUrl(
                          state.url!,
                          mode: LaunchMode.externalApplication,
                        )) {
                          throw StateError('Could not open Stripe');
                        }
                      } catch (_) {
                        if (mounted) {
                          _message(
                            'Could not open Stripe. Check payment status and try again.',
                          );
                        }
                      }
                    }
                  : null,
              icon: const Icon(AppIcons.openExternal),
              label: const Text('Resume secure payment'),
            ),
            TextButton(
              key: checkKey,
              onPressed: canCheck ? _checkPaymentStatus : null,
              child: Text(checkLabel),
            ),
          ] else
            FilledButton.icon(
              key: checkKey,
              onPressed: canCheck ? _checkPaymentStatus : null,
              icon: const Icon(AppIcons.refresh),
              label: Text(checkLabel),
            ),
          if (state.kind == MarketplaceCheckoutStateKind.open)
            TextButton(
              onPressed: canCheck ? _cancelCheckout : null,
              child: const Text('Cancel unpaid checkout'),
            ),
        ],
      ),
    );
  }

  Widget _catalogView() => AppPage(
    onRefresh: _pullToRefresh,
    key: const ValueKey('market-catalog'),
    maxWidth: 600,
    children: [
      _catalogHeader(),
      const SizedBox(height: 18),
      if (_pendingCheckout != null &&
          _pendingCheckout!.kind != MarketplaceCheckoutStateKind.none) ...[
        _paymentActions(_pendingCheckout!, catalog: true),
        const SizedBox(height: 14),
      ],
      TextField(
        key: const Key('market-search'),
        controller: _search,
        decoration: InputDecoration(
          hintText: 'Search devices',
          prefixIcon: const Icon(AppIcons.search),
          suffixIcon: _search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  onPressed: _search.clear,
                  icon: const Icon(AppIcons.close),
                ),
        ),
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (filter, label) in [
                    (_MarketFilter.all, 'All'),
                    (_MarketFilter.phone, 'Phones'),
                    (_MarketFilter.tablet, 'Tablets'),
                  ]) ...[
                    ChoiceChip(
                      label: Text(label),
                      selected: _filter == filter,
                      onSelected: (_) => setState(() => _filter = filter),
                    ),
                    const SizedBox(width: 7),
                  ],
                ],
              ),
            ),
          ),
          PopupMenuButton<_MarketSort>(
            tooltip: 'Sort products',
            icon: const Icon(AppIcons.sort),
            initialValue: _sort,
            onSelected: (sort) => setState(() => _sort = sort),
            itemBuilder: (_) => const [
              PopupMenuItem(value: _MarketSort.newest, child: Text('Newest')),
              PopupMenuItem(
                value: _MarketSort.priceLow,
                child: Text('Price: low to high'),
              ),
              PopupMenuItem(
                value: _MarketSort.priceHigh,
                child: Text('Price: high to low'),
              ),
            ],
          ),
        ],
      ),
      const SizedBox(height: 14),
      if (_loading)
        const SkeletonCards(columns: 2, height: 250)
      else if (_error != null)
        _MarketEmpty(
          icon: AppIcons.offline,
          message: 'Could not load products.',
          onRetry: _refresh,
          actionLabel: 'Try again',
        )
      else if (_visibleProducts.isEmpty)
        _MarketEmpty(
          icon: AppIcons.store,
          message: _products.isEmpty
              ? 'No refurbished devices are listed yet.'
              : 'No devices match your search.',
          onRetry: _products.isEmpty
              ? _refresh
              : () {
                  _search.clear();
                  setState(() => _filter = _MarketFilter.all);
                },
          actionLabel: _products.isEmpty ? 'Refresh' : 'Clear filters',
          actionIcon: _products.isEmpty ? AppIcons.refresh : AppIcons.close,
        )
      else ...[
        Text(
          '${_visibleProducts.length} available ${_visibleProducts.length == 1 ? 'device' : 'devices'}',
          style: TextStyle(
            color: context.colors.muted,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 10),
        _ProductGrid(
          products: _visibleProducts,
          onOpen: (product) => setState(() {
            _selectedId = product.productId;
            _removedDetail = null;
            _priceNotice = null;
          }),
        ),
      ],
    ],
  );

  Widget _detailView(MarketplaceProduct product) => MarketplaceDetail(
    key: ValueKey('market-detail-${product.productId}'),
    product: product,
    // Optional detail: the page is complete without it.
    refurbishment: _refurbishment[product.productId] ??= Future.sync(
      () => store.loadRefurbishmentNotes(product.productId),
    ).then<RefurbishmentNotes?>((notes) => notes, onError: (_) => null),
    header: _MarketSubHeader(
      title: 'Product detail',
      onBack: _back,
      trailing: _cartButton(),
    ),
    loading: _loading || _busy,
    failed: _error != null,
    unavailable: _removedDetail != null || !product.available,
    priceNotice: _priceNotice,
    inCart: _cart.containsKey(product.productId),
    onRefresh: _pullToRefresh,
    onBack: _back,
    onBuy: () => _buyNow(product),
    onCart: _openCart,
    onAdd: () {
      _changeCart(product, 1);
      AppNotice.show(
        context,
        'Your device is in the cart. You can keep browsing or review your selected items.',
        title: 'Added to cart',
        kind: NoticeKind.success,
        actionLabel: 'View cart',
        onAction: _openCart,
      );
    },
  );

  Widget _cartView() {
    final entries = _cartEntries;
    final availableIds = entries.map((p) => p.productId).toSet();
    final unavailable = _cart.entries.where(
      (item) => !availableIds.contains(item.key),
    );
    return AppPage(
      onRefresh: _pullToRefresh,
      key: const ValueKey('market-cart'),
      maxWidth: 600,
      children: [
        _MarketSubHeader(title: 'Cart', onBack: _back),
        const SizedBox(height: 16),
        if (_storageNotice case final message?)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(message),
          ),
        if (_pendingCheckout case final payment?)
          _paymentActions(payment, catalog: false),
        if (_loading)
          const Center(child: AppLoadingIndicator())
        else if (_error != null)
          _MarketEmpty(
            icon: AppIcons.error,
            message: 'Could not check prices and availability.',
            onRetry: _refresh,
          )
        else ...[
          for (final item in unavailable)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(item.value),
              subtitle: const Text(
                'Currently unavailable · excluded from checkout',
              ),
              trailing: IconButton(
                tooltip: 'Remove unavailable item',
                icon: const Icon(AppIcons.trash),
                onPressed: () {
                  setState(() {
                    _cart.remove(item.key);
                    _selectedCartIds.remove(item.key);
                  });
                  unawaited(_saveCart());
                },
              ),
            ),
          if (_cart.isEmpty && _pendingCheckout == null)
            _MarketEmpty(
              icon: AppIcons.shoppingBag,
              message: 'Your cart is empty.',
              onRetry: _back,
              actionLabel: 'Browse devices',
              actionIcon: AppIcons.store,
            ),
          if (entries.isNotEmpty) ...[
            CheckboxListTile(
              key: const Key('market-select-all'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text('Select all (${entries.length})'),
              subtitle: Text('${_selectedCartEntries.length} selected'),
              tristate: true,
              value: _selectedCartEntries.isEmpty
                  ? false
                  : _selectedCartEntries.length == entries.length
                  ? true
                  : null,
              onChanged: _busy
                  ? null
                  : (_) => setState(() {
                      if (_selectedCartEntries.length == entries.length) {
                        _selectedCartIds.clear();
                      } else {
                        _selectedCartIds.addAll(
                          entries.map((p) => p.productId),
                        );
                      }
                      unawaited(_saveCart());
                    }),
            ),
            for (final product in entries) ...[
              Row(
                children: [
                  Checkbox(
                    key: ValueKey('market-select-${product.productId}'),
                    semanticLabel: 'Select ${product.productName}',
                    value: _selectedCartIds.contains(product.productId),
                    onChanged: _busy
                        ? null
                        : (selected) => setState(() {
                            if (selected == true) {
                              _selectedCartIds.add(product.productId);
                            } else {
                              _selectedCartIds.remove(product.productId);
                            }
                            unawaited(_saveCart());
                          }),
                  ),
                  SizedBox(
                    width: 72,
                    height: 72,
                    child: MarketplaceProductImage(product: product),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          product.productName,
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text(
                          product.priceLabel,
                          style: TextStyle(
                            color: context.colors.green,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove product',
                    onPressed: () => _changeCart(product, -1),
                    icon: const Icon(AppIcons.trash),
                  ),
                ],
              ),
              const Divider(height: 24),
            ],
            AmountRow(
              label: 'Selected subtotal',
              value: formatRm(_cartTotal),
              emphasized: true,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('market-checkout'),
              onPressed: _busy || _selectedCartEntries.isEmpty
                  ? null
                  : _reviewOrder,
              icon: const Icon(AppIcons.arrowRight),
              label: const Text('Review order'),
            ),
          ],
        ],
      ],
    );
  }

  Widget _reviewView() {
    final entries = _checkoutLink == null
        ? _purchaseEntries
        : _checkoutProducts;
    final total = entries.fold<double>(0, (sum, item) => sum + item.price);
    return AppPage(
      onRefresh: _pullToRefresh,
      key: const ValueKey('market-review'),
      maxWidth: 600,
      children: [
        _MarketSubHeader(
          title: 'Review order',
          onBack: _back,
          trailing: _checkoutLink == null
              ? IconButton(
                  tooltip: 'Refresh prices and availability',
                  onPressed: _busy ? null : _refreshReview,
                  icon: const Icon(AppIcons.refresh),
                )
              : null,
        ),
        const SizedBox(height: 20),
        if (entries.isEmpty)
          _MarketEmpty(
            icon: AppIcons.shoppingBag,
            message: 'Your cart has changed. Choose a product again.',
            onRetry: _back,
            actionLabel: 'Back to market',
            actionIcon: AppIcons.store,
          )
        else ...[
          const Text(
            'Items',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 12),
          for (final product in entries) ...[
            Row(
              children: [
                SizedBox(
                  width: 60,
                  height: 60,
                  child: MarketplaceProductImage(product: product),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        product.productName,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Qty 1  ·  ${product.priceLabel}',
                        style: TextStyle(color: context.colors.muted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Delivery address',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                ),
              ),
              if (_checkoutLink == null && _directId == null)
                IconButton(
                  tooltip: 'Edit cart',
                  onPressed: _back,
                  icon: const Icon(AppIcons.edit),
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (_checkoutLink == null) ...[
            for (final field in [
              (
                'Recipient name',
                _recipientName,
                TextInputType.name,
                'recipient-name',
              ),
              (
                'Contact number',
                _recipientPhone,
                TextInputType.phone,
                'recipient-phone',
              ),
              (
                'Postcode',
                _postcode,
                TextInputType.number,
                'recipient-postcode',
              ),
            ]) ...[
              TextField(
                key: Key(field.$4),
                controller: field.$2,
                keyboardType: field.$3,
                enabled: !_busy,
                maxLength: field.$4 == 'recipient-postcode' ? 5 : null,
                decoration: InputDecoration(
                  labelText: field.$1,
                  counterText: '',
                ),
                onChanged: (_) => setState(() => _checkoutError = null),
              ),
              const SizedBox(height: 16),
            ],
            TextField(
              enabled: !_busy,
              key: const Key('market-delivery-address'),
              controller: _address,
              maxLines: 3,
              minLines: 2,
              maxLength: 255,
              onChanged: (_) => setState(() => _checkoutError = null),
              decoration: const InputDecoration(
                labelText: 'Full delivery address',
                prefixIcon: Icon(AppIcons.mapPin),
              ),
            ),
          ] else if (_checkoutAddress.isNotEmpty)
            Text(_checkoutAddress)
          else
            const Text('Delivery details saved with this checkout.'),
          const SizedBox(height: 12),
          const Text(
            'Payment',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 9),
          Row(
            children: [
              Icon(AppIcons.wallet, color: context.colors.green),
              SizedBox(width: 10),
              Expanded(child: Text('Secure checkout with Stripe')),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'If Stripe asks for a Link phone number, choose Pay without Link to use a card. After paying, return to My orders.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const SizedBox(height: 16),
          if (_rewards case final rewards?)
            SurfaceCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(Icons.stars_outlined, color: context.colors.green),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _CheckoutBalance(
                          key: ValueKey(_walletRevision),
                          store: rewards,
                        ),
                      ),
                    ],
                  ),
                  if (_checkoutLink == null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed:
                            _busy ||
                                _checkingPayment ||
                                _pendingCheckout != null
                            ? null
                            : _redeem,
                        icon: const Icon(Icons.card_giftcard_outlined),
                        label: const Text('Redeem rewards'),
                      ),
                    ),
                ],
              ),
            ),
          const Divider(height: 24),
          AmountRow(label: 'Subtotal', value: formatRm(total)),
          const AmountRow(label: 'Shipping', value: 'RM 0.00'),
          if (_checkoutLink == null)
            TextButton.icon(
              onPressed: _busy || _checkingPayment || _pendingCheckout != null
                  ? null
                  : _chooseVoucher,
              icon: const Icon(Icons.local_offer_outlined),
              label: Text(
                _voucher == null
                    ? 'Choose reward voucher'
                    : 'Change reward voucher',
              ),
            ),
          if (_voucher != null) ...[
            AmountRow(
              label: _voucher!.offer.title,
              value: '-${formatRm((_voucher!.offer.discountCents / 100))}',
            ),
            if (_checkoutLink == null)
              TextButton(
                onPressed: _busy || _checkingPayment || _pendingCheckout != null
                    ? null
                    : () => setState(() => _voucher = null),
                child: const Text('Remove voucher'),
              ),
          ],
          const Divider(height: 26),
          AmountRow(
            label: 'Total',
            value: formatRm(
              (total - (_voucher?.offer.discountCents ?? 0) / 100),
            ),
            emphasized: true,
          ),
          const SizedBox(height: 12),
          Text(
            'Shipping is free. One reward voucher per order. After paying on Stripe, return here to check payment status.',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          if (_error != null && _checkoutLink == null)
            TextButton.icon(
              onPressed: _refreshReview,
              icon: const Icon(Icons.refresh),
              label: const Text('Couldn’t update prices. Retry'),
            ),
          if (_checkoutError != null) ...[
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(AppIcons.error, color: context.colors.red),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _checkoutError!,
                    key: const Key('market-payment-error'),
                    style: TextStyle(color: context.colors.red),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          if (_pendingCheckout case final state?)
            _paymentActions(state, catalog: false)
          else
            FilledButton.icon(
              key: const Key('market-confirm-payment'),
              onPressed:
                  _busy ||
                      _loading ||
                      _error != null ||
                      _checkingPayment ||
                      _address.text.trim().length < 10
                  ? null
                  : _checkout,
              icon: _busy || _checkingPayment
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: AppLoadingIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.lock),
              label: Text(
                _checkingPayment
                    ? 'Checking payment status…'
                    : 'Continue to secure payment',
              ),
            ),
        ],
      ],
    );
  }

  Widget _ordersView() => AppPage(
    onRefresh: _pullToRefresh,
    maxWidth: 600,
    children: [
      _MarketSubHeader(
        title: 'My orders',
        onBack: _back,
        trailing: IconButton(
          tooltip: 'Refresh orders',
          onPressed: _loadOrders,
          icon: const Icon(AppIcons.refresh),
        ),
      ),
      const SizedBox(height: 12),
      CustomerOrderList(
        orders: _orders,
        loading: _ordersLoading,
        error: _orderLoadError,
        onRetry: _loadOrders,
        onBrowse: _back,
        onOpen: (order) => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => OrderDetailPage(
              order: order,
              store: store,
              onChanged: _loadOrders,
            ),
          ),
        ),
      ),
    ],
  );
}

class MarketplacePreview extends StatefulWidget {
  const MarketplacePreview({
    super.key,
    required this.onOpen,
    this.store,
    this.listings,
    this.refreshKey = 0,
    this.glass = false,
  });

  /// Frosted cards for the home page, which shows only two of them.
  final bool glass;
  final ValueChanged<MarketplaceProduct> onOpen;
  final MarketplaceStore? store;
  final Future<List<MarketplaceProduct>>? listings;

  /// Changing this reloads the listings (the home tab bumps it on each visit
  /// so sold devices drop out).
  final int refreshKey;

  @override
  State<MarketplacePreview> createState() => _MarketplacePreviewState();
}

class _MarketplacePreviewState extends State<MarketplacePreview> {
  late Future<List<MarketplaceProduct>> products = _load();

  Future<List<MarketplaceProduct>> _load() async =>
      (widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client))
          .loadProducts();

  @override
  void didUpdateWidget(covariant MarketplacePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    // FutureBuilder keeps showing the previous listings while this loads.
    if (widget.refreshKey != oldWidget.refreshKey) products = _load();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<MarketplaceProduct>>(
    future: widget.listings ?? products,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Text(
          'Marketplace is temporarily unavailable.',
          style: TextStyle(color: context.colors.muted),
        );
      }
      if (!snapshot.hasData) {
        return const SkeletonCards(columns: 2, height: 250);
      }
      final visible = snapshot.data!.take(2).toList();
      if (visible.isEmpty) {
        return Text(
          'No refurbished devices listed yet.',
          style: TextStyle(color: context.colors.muted),
        );
      }
      return _ProductGrid(
        products: visible,
        onOpen: widget.onOpen,
        glass: widget.glass,
      );
    },
  );
}

class _ProductGrid extends StatelessWidget {
  const _ProductGrid({
    required this.products,
    required this.onOpen,
    this.glass = false,
  });
  final List<MarketplaceProduct> products;
  final ValueChanged<MarketplaceProduct> onOpen;

  /// Blur is costly per card, so the full market grid keeps solid cards.
  final bool glass;

  static const _shape = BorderRadius.all(Radius.circular(AppRadii.xl));

  Widget _card(
    BuildContext context,
    Widget content,
    VoidCallback onTap,
    Key key,
  ) {
    final pane = GlassStyle.of(context);
    if (!glass) {
      // The same pane without the blur, which a long grid cannot afford.
      return Pressable(
        key: key,
        onTap: onTap,
        borderRadius: _shape,
        gradient: pane.gradient,
        border: Border.all(color: pane.edge),
        shadow: pane.shadow,
        child: content,
      );
    }
    return Pressable(
      key: key,
      onTap: onTap,
      borderRadius: _shape,
      color: pane.fill,
      border: Border.all(color: pane.edge),
      shadow: pane.shadow,
      child: GlassBlur(child: content),
    );
  }

  Widget _content(
    BuildContext context,
    MarketplaceProduct product,
    bool twoColumns,
    double scaledTitle,
  ) {
    final colors = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // "RM" steps back so the figure is what the eye lands on.
    final amount = product.priceLabel.startsWith('RM ')
        ? product.priceLabel.substring(3)
        : product.priceLabel;
    // The photo runs to the card edge; the card's own clip rounds it.
    final photo = Stack(
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: MarketplaceProductImage(product: product),
        ),
        // A soft shade under the photo seats it on the card body
        // without a hard dividing line.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 36,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    AppColors.ink.withValues(alpha: 0),
                    AppColors.ink.withValues(alpha: dark ? .22 : .07),
                  ],
                ),
              ),
            ),
          ),
        ),
        PositionedDirectional(
          top: 10,
          start: 10,
          child: Container(
            padding: const EdgeInsets.fromLTRB(7, 4, 10, 4),
            decoration: BoxDecoration(
              color: colors.panel.withValues(alpha: .94),
              borderRadius: BorderRadius.circular(AppRadii.pill),
              boxShadow: AppShadows.pressed,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  AppIcons.shieldCheckSolid,
                  size: 14,
                  color: context.accent,
                ),
                const SizedBox(width: 4),
                EcoLabel('Grade ${product.grade}', size: 12),
              ],
            ),
          ),
        ),
      ],
    );
    final details = Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: twoColumns ? scaledTitle * 1.35 * 2 : 0,
            ),
            child: Text(
              product.productName,
              maxLines: twoColumns ? 2 : null,
              overflow: twoColumns ? TextOverflow.ellipsis : null,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.35,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${product.warrantyMonths}-month warranty',
            style: TextStyle(color: colors.muted, fontSize: 12.5, height: 1.3),
          ),
          const SizedBox(height: 12),
          // The figure closes the card on its own line, so a longer
          // price never has to share the width.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: Text.rich(
              TextSpan(
                children: [
                  if (amount != product.priceLabel)
                    TextSpan(
                      text: 'RM ',
                      style: TextStyle(
                        fontFamily: 'Roboto',
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.2,
                        color: colors.muted,
                      ),
                    ),
                  TextSpan(text: amount),
                ],
              ),
              maxLines: 1,
              style: AppType.heading(
                size: 21,
                weight: FontWeight.w800,
                color: context.accentDeep,
                height: 1.1,
              ),
            ),
          ),
        ],
      ),
    );
    if (twoColumns) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [photo, details],
      );
    }
    // One card per row (very large text): photo beside the details, so the
    // card stays compact instead of becoming a screen-high picture.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(width: 132, child: photo),
        Expanded(child: details),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final scaledTitle = MediaQuery.textScalerOf(context).scale(14);
      final twoColumns = constraints.maxWidth >= (scaledTitle / 14) * 244 + gap;
      final width = twoColumns
          ? (constraints.maxWidth - gap) / 2
          : constraints.maxWidth;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final product in products)
            SizedBox(
              width: width,
              child: _card(
                context,
                _content(context, product, twoColumns, scaledTitle),
                () => onOpen(product),
                Key('market-product-${product.productId}'),
              ),
            ),
        ],
      );
    },
  );
}

class _MarketSubHeader extends StatelessWidget {
  const _MarketSubHeader({
    required this.title,
    required this.onBack,
    this.trailing,
  });
  final String title;
  final VoidCallback onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      IconButton(
        key: const Key('market-back'),
        tooltip: 'Back to market',
        onPressed: onBack,
        icon: const Icon(AppIcons.arrowLeft),
      ),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
        ),
      ),
      ?trailing,
    ],
  );
}

class _MarketEmpty extends StatelessWidget {
  const _MarketEmpty({
    required this.icon,
    required this.message,
    this.onRetry,
    this.actionLabel = 'Refresh',
    this.actionIcon = AppIcons.refresh,
  });
  final IconData icon;
  final String message;
  final VoidCallback? onRetry;
  final String actionLabel;
  final IconData actionIcon;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 32),
    child: Center(
      child: Column(
        children: [
          SoftIcon(icon: icon, color: context.colors.muted, size: 64),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.colors.muted),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: onRetry,
              icon: Icon(actionIcon),
              label: Text(actionLabel),
            ),
          ],
        ],
      ),
    ),
  );
}

class _CheckoutBalance extends StatefulWidget {
  const _CheckoutBalance({super.key, required this.store});
  final RewardStore store;
  @override
  State<_CheckoutBalance> createState() => _CheckoutBalanceState();
}

class _CheckoutBalanceState extends State<_CheckoutBalance> {
  late Future<RewardAccount> _wallet = widget.store.wallet();
  @override
  Widget build(BuildContext context) => FutureBuilder<RewardAccount>(
    future: _wallet,
    builder: (context, snapshot) => snapshot.hasError
        ? TextButton(
            onPressed: () => setState(() {
              _wallet = widget.store.wallet();
            }),
            child: const Text('Points unavailable · Retry'),
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Available reward points',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              Text(
                snapshot.hasData
                    ? '${snapshot.data!.totalPoints} points'
                    : 'Loading points…',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ],
          ),
  );
}
