import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/notice_helpers.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';
import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/services/reward_voucher_store.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/models/marketplace_order.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const products = [
  MarketplaceProduct(
    productId: 'p1',
    itemId: 'i1',
    refurbishmentId: 'r1',
    productName: 'Apple iPhone 13 128GB',
    price: 1199,
    productStatus: 'available',
    stockQuantity: 1,
    category: 'Smartphone',
    brand: 'Apple',
    grade: 'A',
    capacity: '128GB',
    warrantyMonths: 3,
    batteryHealth: 90,
    diagnostics: 'All basic checks passed',
  ),
  MarketplaceProduct(
    productId: 'p2',
    itemId: 'i2',
    refurbishmentId: 'r2',
    productName: 'Samsung Galaxy Tab S7',
    price: 899,
    productStatus: 'available',
    stockQuantity: 1,
    category: 'Tablet',
    brand: 'Samsung',
    grade: 'B',
    capacity: '128GB',
    warrantyMonths: 3,
    batteryHealth: 85,
    diagnostics: 'Screen and battery checked',
  ),
];

class FakeMarketplaceStore implements MarketplaceStore {
  FakeMarketplaceStore({
    this.listings = products,
    this.checkoutFailure,
    this.syncState = const MarketplaceCheckoutState(
      kind: MarketplaceCheckoutStateKind.none,
    ),
    this.cancelState = const MarketplaceCheckoutState(
      kind: MarketplaceCheckoutStateKind.expired,
    ),
    this.orders = const [],
  });
  final List<MarketplaceProduct> listings;
  final Object? checkoutFailure;
  MarketplaceCheckoutState syncState;
  MarketplaceCheckoutState cancelState;
  final List<MarketplaceOrder> orders;
  int checkoutCalls = 0;
  int cancelCalls = 0;
  RefurbishmentNotes? notes;
  int noteReads = 0;

  @override
  Future<RefurbishmentNotes?> loadRefurbishmentNotes(String productId) async {
    noteReads++;
    return notes;
  }

  int? lastExpectedTotalCents;
  String? lastVoucher;
  Map<String, int>? lastCart;

  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async =>
      listings;

  @override
  Future<DeliveryRecipient> loadRecipient() async =>
      const DeliveryRecipient('Aina Tan', '0123456789', '85000');

  @override
  Future<String> loadDeliveryAddress() async => '33 Jalan Setia Jaya';

  @override
  Future<List<MarketplaceOrder>> loadOrders({
    bool admin = false,
    String? orderId,
    String? returnId,
  }) async => orders;

  @override
  Future<MarketplaceCheckoutState> syncCheckout({String? checkoutId}) async =>
      syncState;

  @override
  Future<MarketplaceCheckoutState> cancelCheckout(String checkoutId) async {
    cancelCalls++;
    return cancelState;
  }

  @override
  Future<MarketplaceCheckoutLink> startCheckout(
    Map<String, int> cart,
    String deliveryAddress, {
    required DeliveryRecipient recipient,
    required int expectedTotalCents,
    String? rewardRedemptionId,
  }) async {
    checkoutCalls++;
    lastCart = Map.of(cart);
    lastExpectedTotalCents = expectedTotalCents;
    lastVoucher = rewardRedemptionId;
    if (checkoutFailure != null) throw checkoutFailure!;
    return MarketplaceCheckoutLink(
      'checkout-1',
      Uri.parse('https://checkout.stripe.com/test'),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> showMarket(
  WidgetTester tester,
  FakeMarketplaceStore store, {
  String? requestedProductId,
  RewardVoucherStore? voucherStore,
  MemoryRewardStore? rewardStore,
  ValueChanged<bool>? onDetailChanged,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: MarketplacePage(
          store: store,
          voucherStore: voucherStore,
          rewardStore: rewardStore,
          onDetailChanged: onDetailChanged,
          requestedProductId: requestedProductId,
          requestVersion: 1,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await dismissNotice(tester);
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tapAfterNotice(tester, finder);
  await tester.pumpAndSettle();
}

Future<void> addBothToCart(WidgetTester tester) async {
  await tapVisible(tester, find.byKey(const Key('market-product-p1')));
  expect(find.text('Stock'), findsNothing);
  await tapVisible(tester, find.byKey(const Key('market-add-cart')));
  await dismissNotice(tester);
  await tester.scrollUntilVisible(
    find.byTooltip('Open cart'),
    -180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  expect(
    tester.widget<Badge>(find.byKey(const Key('market-cart-badge'))).label,
    isA<Text>(),
  );
  expect(
    (tester.widget<Badge>(find.byKey(const Key('market-cart-badge'))).label
            as Text)
        .data,
    '1',
  );
  await tapVisible(tester, find.byKey(const Key('market-back')));
  expect(
    (tester.widget<Badge>(find.byKey(const Key('market-cart-badge'))).label
            as Text)
        .data,
    '1',
  );
  await tapVisible(tester, find.byKey(const Key('market-product-p2')));
  await tapVisible(tester, find.byKey(const Key('market-add-cart')));
  await dismissNotice(tester);
  await tester.scrollUntilVisible(
    find.byTooltip('Open cart'),
    -180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tapVisible(tester, find.byKey(const Key('market-open-cart')));
}

class _OfflineCatalogue extends FakeMarketplaceStore {
  bool offline = false;
  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async {
    if (offline) throw StateError('Offline');
    return listings;
  }
}

class _AccountCatalogue extends FakeMarketplaceStore
    implements MarketplaceAccountSource {
  _AccountCatalogue({super.orders});
  @override
  String cartOwner = 'customer-a';
  final changes = StreamController<String?>.broadcast();
  @override
  Stream<String?> get cartOwnerChanges => changes.stream;
  List<MarketplaceProduct> current = products;
  Completer<MarketplaceCheckoutState>? delayed;
  bool syncFails = false;
  String? lastChecked;
  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async =>
      current;
  @override
  Future<MarketplaceCheckoutState> syncCheckout({String? checkoutId}) async {
    lastChecked = checkoutId;
    if (syncFails) {
      throw const MarketplaceCheckoutException(
        'Cannot verify payment right now.',
      );
    }
    return delayed == null ? syncState : await delayed!.future;
  }
}

void main() {
  testWidgets(
    'a slow payment check leaves the catalogue browsable and blocks only payment',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final store = _AccountCatalogue()
        ..delayed = Completer<MarketplaceCheckoutState>();
      addTearDown(store.changes.close);
      await showMarket(t, store);
      await t.pump(const Duration(seconds: 5));
      await t.enterText(find.byKey(const Key('market-search')), 'Apple');
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('market-product-p1')));
      await t.ensureVisible(find.text('Buy now'));
      await t.tap(find.text('Buy now'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      await t.scrollUntilVisible(
        find.byKey(const Key('market-confirm-payment')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        t
            .widget<FilledButton>(
              find.byKey(const Key('market-confirm-payment')),
            )
            .onPressed,
        isNull,
      );
      store.delayed!.complete(store.syncState);
      store.delayed = null;
      await t.pumpAndSettle();
      store.syncFails = true;
      await tapVisible(t, find.byKey(const Key('market-confirm-payment')));
      expect(find.text('Cannot verify payment right now.'), findsOneWidget);
      expect(store.checkoutCalls, 0);
      store.syncFails = false;
      store.syncState = const MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.processing,
        checkoutId: 'older',
      );
      await tapVisible(t, find.byKey(const Key('market-confirm-payment')));
      expect(store.checkoutCalls, 0);
      expect(find.byKey(const Key('market-confirm-payment')), findsNothing);
    },
  );

  testWidgets(
    'review survives a page restart as a saved cart, rechecks stock, and is isolated by account',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final store = _AccountCatalogue();
      addTearDown(store.changes.close);
      await showMarket(t, store);
      await addBothToCart(t);
      await tapAfterNotice(t, find.byKey(const Key('market-select-p2')));
      await tapVisible(t, find.byKey(const Key('market-checkout')));
      await t.pumpWidget(const SizedBox());
      await showMarket(t, store);
      await tapVisible(t, find.byKey(const Key('market-open-cart')));
      expect(find.text('1 selected'), findsOneWidget);
      expect(
        t.widget<Checkbox>(find.byKey(const Key('market-select-p2'))).value,
        false,
      );
      store.cartOwner = 'customer-b';
      store.changes.add(store.cartOwner);
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('market-open-cart')));
      expect(find.text('Your cart is empty.'), findsOneWidget);
      store.current = [
        MarketplaceProduct.fromMap({
          'product_id': 'p2',
          'item_id': 'i2',
          'refurbishment_id': 'r2',
          'product_name': products.last.productName,
          'price': 455,
          'product_status': 'available',
          'stock_quantity': 1,
          'category': 'Tablet',
          'brand': 'Samsung',
          'grade': 'B',
          'capacity': '128GB',
          'warranty_months': 3,
          'diagnostics': 'Inspected',
        }),
      ];
      store.cartOwner = 'customer-a';
      store.changes.add(store.cartOwner);
      await t.pumpAndSettle();
      await tapVisible(t, find.byKey(const Key('market-open-cart')));
      expect(find.text(products.first.productName), findsOneWidget);
      expect(find.textContaining('Currently unavailable'), findsOneWidget);
      expect(find.text('RM 455.00'), findsOneWidget);
      expect(
        t
            .widget<FilledButton>(find.byKey(const Key('market-checkout')))
            .onPressed,
        isNull,
      );
    },
  );
  testWidgets(
    'A failed refresh disables both purchase actions until Retry succeeds',
    (tester) async {
      final store = _OfflineCatalogue();
      await showMarket(tester, store, requestedProductId: 'p1');
      store.offline = true;
      await tester
          .widget<RefreshIndicator>(find.byType(RefreshIndicator))
          .onRefresh();
      await tester.pumpAndSettle();
      final add = find.byKey(const Key('market-add-cart'));
      final buy = find.byKey(const Key('market-buy-now'));
      expect(tester.widget<OutlinedButton>(add).onPressed, isNull);
      expect(tester.widget<FilledButton>(buy).onPressed, isNull);
      store.offline = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(tester.widget<OutlinedButton>(add).onPressed, isNotNull);
      expect(tester.widget<FilledButton>(buy).onPressed, isNotNull);
    },
  );

  testWidgets(
    'Direct review returns to detail and checkout submits only that device with another item selected in cart',
    (tester) async {
      final store = FakeMarketplaceStore();
      await showMarket(tester, store);
      await tapVisible(tester, find.byKey(const Key('market-product-p1')));
      await tapVisible(tester, find.byKey(const Key('market-add-cart')));
      await dismissNotice(tester);
      await tapVisible(tester, find.byKey(const Key('market-back')));
      await tapVisible(tester, find.byKey(const Key('market-product-p2')));
      await tapVisible(tester, find.text('Buy now'));
      expect(find.text(products.first.productName), findsNothing);
      expect(find.text(products.last.productName), findsOneWidget);
      expect(store.checkoutCalls, 0);
      await tapVisible(tester, find.byKey(const Key('market-back')));
      expect(find.text('Product detail'), findsOneWidget);
      expect(find.text('Add to cart'), findsOneWidget);
      final badge = tester.widget<Badge>(
        find.byKey(const Key('market-cart-badge')),
      );
      expect((badge.label as Text).data, '1');
      await tapVisible(tester, find.text('Buy now'));
      await tapVisible(tester, find.byKey(const Key('market-confirm-payment')));
      expect(store.lastCart, {'p2': 1});
      expect(store.lastExpectedTotalCents, 89900);
    },
  );

  testWidgets(
    'owned voucher is selected at review and discounted total reaches checkout',
    (tester) async {
      final rewards = MemoryRewardStore();
      addTearDown(rewards.close);
      final vouchers = MemoryVoucherStore(rewards)
        ..owned = [RewardVoucher.fromMap(voucherRow())];
      final market = FakeMarketplaceStore();
      final visibility = <bool>[];
      await showMarket(
        tester,
        market,
        voucherStore: vouchers,
        rewardStore: rewards,
        onDetailChanged: visibility.add,
      );
      await tapVisible(tester, find.byKey(const Key('market-product-p1')));
      await tapVisible(tester, find.byKey(const Key('market-add-cart')));
      await dismissNotice(tester);
      await tester.scrollUntilVisible(
        find.byTooltip('Open cart'),
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open cart'));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.byKey(const Key('market-checkout')));
      expect(visibility.last, isTrue);
      await tester.scrollUntilVisible(
        find.text('Available reward points'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('0 points'), findsOneWidget);
      await tapVisible(tester, find.text('Redeem rewards'));
      Navigator.of(tester.element(find.text('Redeem rewards').last)).pop();
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Choose reward voucher'));
      await tester.tap(find.text('Use voucher'));
      await tester.pumpAndSettle();
      expect(find.text('-RM 5.00'), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('market-confirm-payment')));
      expect(market.lastVoucher, 'voucher-1');
      expect(market.lastExpectedTotalCents, 119400);
    },
  );

  testWidgets(
    'Cart checkboxes select all, selected total and checkout payload agree',
    (tester) async {
      final store = FakeMarketplaceStore(
        checkoutFailure: const MarketplaceCheckoutException(
          'Test payment stopped',
        ),
      );
      await showMarket(tester, store);
      await addBothToCart(tester);
      await tapAfterNotice(tester, find.byKey(const Key('market-select-all')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('market-checkout')))
            .onPressed,
        isNull,
      );
      expect(find.text('RM 0.00'), findsOneWidget);
      await tapAfterNotice(tester, find.byKey(const Key('market-select-all')));
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.byKey(const Key('market-select-p2')));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('market-checkout')));
      expect(find.text('Apple iPhone 13 128GB'), findsOneWidget);
      expect(find.text('Samsung Galaxy Tab S7'), findsNothing);
      await tapVisible(tester, find.byKey(const Key('market-confirm-payment')));
      expect(store.lastCart, {'p1': 1});
      expect(store.lastExpectedTotalCents, 119900);
    },
  );

  testWidgets(
    'Recovered payment removes only purchased items and retains unselected cart',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = _AccountCatalogue(
        orders: [
          MarketplaceOrder(
            orderId: 'order-1',
            checkoutId: 'checkout-1',
            totalAmount: 1199,
            status: 'processing',
            createdAt: DateTime(2026),
            deliveryAddress: '33 Jalan Setia Jaya',
            items: const [
              MarketplaceOrderItem(
                productId: 'p1',
                productName: 'Apple iPhone 13 128GB',
                quantity: 1,
                price: 1199,
                subtotal: 1199,
              ),
            ],
          ),
        ],
      );
      store.syncState = MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.open,
        checkoutId: 'checkout-1',
        url: Uri.parse('https://checkout.stripe.com/test'),
      );
      addTearDown(store.changes.close);
      await showMarket(tester, store);
      await addBothToCart(tester);
      await tapAfterNotice(tester, find.byKey(const Key('market-select-p2')));
      await tapVisible(tester, find.byKey(const Key('market-back')));
      store.syncState = const MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.paid,
        checkoutId: 'checkout-1',
      );
      await tester.pumpWidget(const SizedBox());
      await showMarket(tester, store);
      expect(store.lastChecked, 'checkout-1');
      expect(
        (tester.widget<Badge>(find.byKey(const Key('market-cart-badge'))).label
                as Text)
            .data,
        '1',
      );
      await tapVisible(tester, find.byKey(const Key('market-open-cart')));
      expect(find.text('Samsung Galaxy Tab S7'), findsOneWidget);
      expect(find.text('Apple iPhone 13 128GB'), findsNothing);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('market-select-p2')))
            .value,
        isFalse,
      );
    },
  );

  test('Checkout state maps server-verified status and resume link', () {
    final state = MarketplaceCheckoutState.fromMap({
      'state': 'open',
      'checkout_id': 'checkout-1',
      'url': 'https://checkout.stripe.com/test',
    });
    expect(state.kind, MarketplaceCheckoutStateKind.open);
    expect(state.checkoutId, 'checkout-1');
    expect(state.url?.host, 'checkout.stripe.com');
  });

  test(
    'Supabase product mapping retains every Project 1 marketplace field',
    () {
      final product = MarketplaceProduct.fromMap({
        'product_id': 'p',
        'item_id': 'i',
        'refurbishment_id': 'r',
        'product_name': 'Apple iPhone 13',
        'price': 1199.0,
        'product_status': 'available',
        'stock_quantity': 1,
        'category': 'Smartphone',
        'brand': 'Apple',
        'grade': 'A',
        'capacity': '128GB',
        'warranty_months': 3,
        'battery_health_pct': 90,
        'diagnostics': 'All checks passed',
        'image_path': 'photo.jpg',
        'listed_at': '2026-10-12T02:30:00Z',
      });
      expect(product.itemId, 'i');
      expect(product.listedAt, DateTime.utc(2026, 10, 12, 2, 30).toLocal());
      expect(product.refurbishmentId, 'r');
      expect(product.stockQuantity, 1);
      expect(product.imagePath, 'photo.jpg');
      expect(product.available, true);
    },
  );

  test('Displayed listing price keeps the checkout cents', () {
    final product = MarketplaceProduct.fromMap({
      'product_id': 'p',
      'item_id': 'i',
      'refurbishment_id': 'r',
      'product_name': 'Example phone',
      'price': 1199.50,
      'product_status': 'available',
      'stock_quantity': 1,
      'category': 'Smartphone',
      'brand': 'Example',
      'grade': 'A',
      'capacity': '128GB',
      'warranty_months': 3,
      'battery_health_pct': 90,
      'diagnostics': 'All checks passed',
    });
    expect(product.priceLabel, 'RM 1,199.50');
  });

  test('One-to-one payment payload maps to a paid order', () {
    final order = MarketplaceOrder.fromMap({
      'order_id': 'o1',
      'total_amount': 1199,
      'order_status': 'processing',
      'created_at': '2026-10-18T08:00:00Z',
      'delivery_address': '33 Jalan Setia Jaya',
      'order_item': [
        {
          'product_id': 'p1',
          'quantity': 1,
          'price': 1199,
          'subtotal': 1199,
          'marketplace_product': {'product_name': 'iPhone 13'},
        },
      ],
      'payment': {'payment_status': 'paid', 'transaction_ref': 'pi_123'},
    });
    expect(order.paymentStatus, 'paid');
    expect(order.items.single.productName, 'iPhone 13');
  });

  testWidgets('Search and category filters use live store data', (
    tester,
  ) async {
    await showMarket(tester, FakeMarketplaceStore());
    expect(find.text('2 available devices'), findsOneWidget);
    await enterAfterNotice(
      tester,
      find.byKey(const Key('market-search')),
      'samsung',
    );
    await tester.pumpAndSettle();
    expect(find.text('1 available device'), findsOneWidget);
    await tapAfterNotice(tester, find.text('Phones'));
    await tester.pumpAndSettle();
    expect(find.text('No devices match your search.'), findsOneWidget);
  });

  testWidgets('Cart opens a review page before starting payment', (
    tester,
  ) async {
    final store = FakeMarketplaceStore();
    await showMarket(tester, store);
    await tapVisible(tester, find.byKey(const Key('market-product-p1')));
    expect(find.text('Product detail'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('market-add-cart')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(tester, find.byTooltip('Open cart'));
    await tester.pumpAndSettle();
    expect(find.text('Cart'), findsOneWidget);
    expect(find.text('RM 1,199.00'), findsNWidgets(2));
    final review = tester.widget<FilledButton>(
      find.byKey(const Key('market-checkout')),
    );
    expect(review.onPressed, isNotNull);
    expect(store.checkoutCalls, 0);
    expect(store.lastExpectedTotalCents, isNull);
    await tapVisible(tester, find.byKey(const Key('market-checkout')));
    expect(find.text('Review order'), findsOneWidget);
    expect(find.text('33 Jalan Setia Jaya'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('RM 0.00'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('RM 0.00'), findsOneWidget);
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('market-confirm-payment')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Continue to secure payment'), findsOneWidget);
    expect(store.checkoutCalls, 0);
  });

  testWidgets('Missing payment service keeps the order review intact', (
    tester,
  ) async {
    final store = FakeMarketplaceStore(
      checkoutFailure: const MarketplaceCheckoutException(
        'Payment service is not deployed in this Supabase project yet.',
      ),
    );
    await showMarket(tester, store);
    await tapVisible(tester, find.byKey(const Key('market-product-p1')));
    await tapVisible(tester, find.byKey(const Key('market-add-cart')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(tester, find.byTooltip('Open cart'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('market-checkout')));
    await tapVisible(tester, find.byKey(const Key('market-confirm-payment')));
    expect(store.checkoutCalls, 1);
    expect(store.lastExpectedTotalCents, 119900);
    expect(find.byKey(const ValueKey('market-review')), findsOneWidget);
    expect(
      find.text(
        'Payment service is not deployed in this Supabase project yet.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Review requires a valid delivery address before payment', (
    tester,
  ) async {
    final store = FakeMarketplaceStore();
    await showMarket(tester, store);
    await tapVisible(tester, find.byKey(const Key('market-product-p1')));
    await tapVisible(tester, find.byKey(const Key('market-add-cart')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(tester, find.byTooltip('Open cart'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('market-checkout')));
    await enterAfterNotice(
      tester,
      find.byKey(const Key('market-delivery-address')),
      'Too short',
    );
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('market-confirm-payment')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    final payment = tester.widget<FilledButton>(
      find.byKey(const Key('market-confirm-payment')),
    );
    expect(payment.onPressed, isNull);
    expect(store.checkoutCalls, 0);
  });

  testWidgets('Review stays usable on a narrow phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await showMarket(tester, FakeMarketplaceStore());
    await tapVisible(tester, find.byKey(const Key('market-product-p1')));
    await tapVisible(tester, find.byKey(const Key('market-add-cart')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(tester, find.byTooltip('Open cart'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('market-checkout')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('market-confirm-payment')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('No fake stock is displayed when catalog is empty', (
    tester,
  ) async {
    await showMarket(tester, FakeMarketplaceStore(listings: []));
    expect(find.text('No refurbished devices are listed yet.'), findsOneWidget);
  });

  testWidgets('Requested product opens its detail', (tester) async {
    await showMarket(tester, FakeMarketplaceStore(), requestedProductId: 'p2');
    expect(find.text('Product detail'), findsOneWidget);
    expect(find.text('Samsung Galaxy Tab S7'), findsOneWidget);
  });

  testWidgets('Product detail shows what was done to the device', (
    tester,
  ) async {
    // Tall enough to lay out the whole detail page.
    tester.view.physicalSize = const Size(500, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = FakeMarketplaceStore()
      ..notes = const RefurbishmentNotes(
        conditionAfter: 'Screen and body cleaned, no marks',
        repairNote: 'Battery replaced and ports tested',
      );
    await showMarket(tester, store, requestedProductId: 'p2');
    expect(find.text('Condition after refurbishment'), findsOneWidget);
    expect(find.text('Screen and body cleaned, no marks'), findsOneWidget);
    expect(find.text('Repair work'), findsOneWidget);
    expect(find.text('Battery replaced and ports tested'), findsOneWidget);
    // Rebuilding the page does not ask again.
    await tester.pump();
    expect(store.noteReads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Product detail has no empty refurbishment block', (
    tester,
  ) async {
    // Tall enough to lay out the whole detail page.
    tester.view.physicalSize = const Size(500, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await showMarket(tester, FakeMarketplaceStore(), requestedProductId: 'p2');
    expect(find.text('Condition & inspection'), findsOneWidget);
    expect(find.byKey(const Key('refurbishment-notes')), findsNothing);
    expect(find.text('Repair work'), findsNothing);
  });

  testWidgets('Orders show paid-only empty state', (tester) async {
    await showMarket(tester, FakeMarketplaceStore());
    await tapAfterNotice(tester, find.byKey(const Key('market-orders')));
    await tester.pumpAndSettle();
    expect(find.text('No paid orders yet.'), findsOneWidget);
  });

  testWidgets('Recovered Stripe payment opens the paid order', (tester) async {
    final store = FakeMarketplaceStore(
      syncState: MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.open,
        checkoutId: 'checkout-1',
        url: Uri.parse('https://checkout.stripe.com/test'),
      ),
      orders: [
        MarketplaceOrder(
          orderId: 'order-1234',
          checkoutId: 'checkout-1',
          totalAmount: 1199,
          status: 'processing',
          createdAt: DateTime(2026, 10, 18),
          deliveryAddress: '33 Jalan Setia Jaya',
          items: const [],
        ),
      ],
    );
    await showMarket(tester, store);
    expect(find.text('Previous checkout'), findsOneWidget);
    store.syncState = const MarketplaceCheckoutState(
      kind: MarketplaceCheckoutStateKind.paid,
      checkoutId: 'checkout-1',
    );
    await tapVisible(tester, find.byKey(const Key('market-recover-payment')));
    expect(find.text('My orders'), findsOneWidget);
    expect(find.text('Order ORD-ORDER-12'), findsOneWidget);
    expect(store.checkoutCalls, 0);
  });

  testWidgets(
    'A paid checkout refreshed after a refund shows the refunded order status',
    (tester) async {
      final store = FakeMarketplaceStore(
        syncState: MarketplaceCheckoutState(
          kind: MarketplaceCheckoutStateKind.open,
          checkoutId: 'checkout-1',
          url: Uri.parse('https://checkout.stripe.com/test'),
        ),
        orders: [
          MarketplaceOrder(
            orderId: 'order-1234',
            checkoutId: 'checkout-1',
            totalAmount: 1199,
            status: 'refunded',
            createdAt: DateTime(2026, 10, 18),
            deliveryAddress: '33 Jalan Setia Jaya',
            items: const [],
          ),
        ],
      );
      await showMarket(tester, store);
      expect(find.text('Previous checkout'), findsOneWidget);
      store.syncState = const MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.paid,
        checkoutId: 'checkout-1',
      );
      await tapVisible(tester, find.byKey(const Key('market-recover-payment')));
      expect(find.text('My orders'), findsOneWidget);
      expect(find.text('Order ORD-ORDER-12'), findsOneWidget);
      expect(find.text('ORD-ORDER-12 has been refunded.'), findsOneWidget);
      expect(store.checkoutCalls, 0);
    },
  );

  testWidgets('Cancel reconciles a completed payment instead of releasing it', (
    tester,
  ) async {
    final store = FakeMarketplaceStore(
      syncState: MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.open,
        checkoutId: 'checkout-1',
        url: Uri.parse('https://checkout.stripe.com/test'),
      ),
      cancelState: const MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.paid,
        checkoutId: 'checkout-1',
      ),
    );
    await showMarket(tester, store);
    await tapVisible(tester, find.text('Cancel unpaid checkout'));
    expect(store.cancelCalls, 1);
    expect(find.text('My orders'), findsOneWidget);
    expect(
      find.text('Checkout cancelled. Stock is available again.'),
      findsNothing,
    );
  });

  testWidgets('Processing payment cannot be resumed or cancelled', (
    tester,
  ) async {
    await showMarket(
      tester,
      FakeMarketplaceStore(
        syncState: const MarketplaceCheckoutState(
          kind: MarketplaceCheckoutStateKind.processing,
          checkoutId: 'checkout-1',
        ),
      ),
    );
    expect(find.text('Previous checkout'), findsOneWidget);
    expect(find.text('Cancel unpaid checkout'), findsNothing);
    expect(find.text('Resume secure payment'), findsNothing);
  });

  testWidgets('An earlier checkout blocks a second payment attempt', (
    tester,
  ) async {
    final store = FakeMarketplaceStore(
      syncState: MarketplaceCheckoutState(
        kind: MarketplaceCheckoutStateKind.open,
        checkoutId: 'checkout-1',
        url: Uri.parse('https://checkout.stripe.com/test'),
      ),
    );
    await showMarket(tester, store);
    await tapVisible(tester, find.byKey(const Key('market-product-p1')));
    await tapVisible(tester, find.byKey(const Key('market-add-cart')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(tester, find.byTooltip('Open cart'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const Key('market-checkout')));
    await dismissNotice(tester);
    await tester.scrollUntilVisible(
      find.text('Check previous payment'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Check previous payment'), findsOneWidget);
    expect(find.byKey(const Key('market-confirm-payment')), findsNothing);
    expect(store.checkoutCalls, 0);
  });

  testWidgets('Marketplace fits a narrow screen', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await showMarket(tester, FakeMarketplaceStore());
    expect(tester.takeException(), isNull);
  });
  testWidgets('large text gives catalogue names and warranty their own space', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await showMarket(tester, FakeMarketplaceStore());
    final cards = products
        .map((p) => find.byKey(Key('market-product-${p.productId}')))
        .toList();
    final first = tester.getRect(cards.first);
    final next = tester.getRect(cards.last);
    expect(next.top, greaterThan(first.bottom));
    final name = find.descendant(
      of: cards.first,
      matching: find.text(products.first.productName),
    );
    final terms = find.descendant(
      of: cards.first,
      matching: find.textContaining('warranty'),
    );
    expect(tester.widget<Text>(name).maxLines, isNull);
    expect(tester.widget<Text>(terms).maxLines, isNull);
    expect(
      tester.getBottomLeft(name).dy,
      lessThan(tester.getTopLeft(terms).dy),
    );
    expect(tester.takeException(), isNull);
  });
}
