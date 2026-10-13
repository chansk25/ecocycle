import 'package:flutter/material.dart';

import '../../data/marketplace_demo_data.dart';
import '../../models/marketplace_data.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';

enum _MarketFilter { recommended, apple, android, tablet }

enum _MarketSort { featured, priceLow, priceHigh }

class MarketplacePage extends StatefulWidget {
  const MarketplacePage({
    super.key,
    this.active = true,
    this.requestedProductId,
    this.requestVersion = 0,
  });

  final bool active;
  final String? requestedProductId;
  final int requestVersion;

  @override
  State<MarketplacePage> createState() => _MarketplacePageState();
}

class _MarketplacePageState extends State<MarketplacePage> {
  final _search = TextEditingController();
  final Map<String, int> _cart = {};
  _MarketFilter _filter = _MarketFilter.recommended;
  _MarketSort _sort = _MarketSort.featured;
  MarketplaceProduct? _selected;
  bool _showCart = false;

  @override
  void initState() {
    super.initState();
    _search.addListener(_searchChanged);
    _openRequestedProduct();
  }

  @override
  void didUpdateWidget(covariant MarketplacePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.requestVersion != oldWidget.requestVersion) {
      _openRequestedProduct();
    }
  }

  void _openRequestedProduct() {
    for (final product in MarketplaceDemoData.products) {
      if (product.productId == widget.requestedProductId) {
        _selected = product;
        _showCart = false;
        return;
      }
    }
  }

  @override
  void dispose() {
    _search.removeListener(_searchChanged);
    _search.dispose();
    super.dispose();
  }

  void _searchChanged() => setState(() {});

  int get _cartCount =>
      _cart.values.fold(0, (count, quantity) => count + quantity);

  double get _cartTotal => MarketplaceDemoData.products.fold(
    0,
    (total, product) => total + product.price * (_cart[product.productId] ?? 0),
  );

  List<MarketplaceProduct> get _visibleProducts {
    final query = _search.text.trim().toLowerCase();
    final matches = MarketplaceDemoData.products.where((product) {
      final matchesFilter = switch (_filter) {
        _MarketFilter.recommended => true,
        _MarketFilter.apple => product.brand == 'Apple',
        _MarketFilter.android => product.brand != 'Apple',
        _MarketFilter.tablet => product.category == 'Tablet',
      };
      return matchesFilter &&
          (query.isEmpty ||
              product.productName.toLowerCase().contains(query) ||
              product.brand.toLowerCase().contains(query));
    }).toList();
    switch (_sort) {
      case _MarketSort.featured:
        break;
      case _MarketSort.priceLow:
        matches.sort((a, b) => a.price.compareTo(b.price));
      case _MarketSort.priceHigh:
        matches.sort((a, b) => b.price.compareTo(a.price));
    }
    return matches;
  }

  void _addToCart(MarketplaceProduct product) {
    final quantity = _cart[product.productId] ?? 0;
    if (!product.available || quantity >= product.stockQuantity) return;
    setState(() => _cart[product.productId] = quantity + 1);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${product.productName} added to demo cart')),
    );
  }

  void _changeQuantity(MarketplaceProduct product, int delta) {
    final next = (_cart[product.productId] ?? 0) + delta;
    if (next > product.stockQuantity) return;
    setState(() {
      if (next <= 0) {
        _cart.remove(product.productId);
      } else {
        _cart[product.productId] = next;
      }
    });
  }

  void _openCart() => setState(() => _showCart = true);

  void _back() => setState(() {
    if (_showCart) {
      _showCart = false;
    } else {
      _selected = null;
    }
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.active || (!_showCart && _selected == null),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && widget.active) _back();
      },
      child: _showCart
          ? _cartView()
          : _selected != null
          ? _detailView(_selected!)
          : _catalogView(),
    );
  }

  Widget _cartButton() => Badge(
    isLabelVisible: _cartCount > 0,
    label: Text('$_cartCount'),
    child: IconButton(
      key: const Key('market-open-cart'),
      tooltip: 'Open demo cart',
      onPressed: _openCart,
      icon: const Icon(Icons.shopping_bag_outlined),
    ),
  );

  Widget _catalogView() {
    final products = _visibleProducts;
    return AppPage(
      key: const ValueKey('market-catalog'),
      maxWidth: 480,
      children: [
        ScreenTitle(
          title: 'Refurbished Market',
          subtitle: 'Browse example phones and tablets',
          trailing: _cartButton(),
        ),
        const SizedBox(height: 12),
        const _DemoNotice(),
        const SizedBox(height: 18),
        TextField(
          key: const Key('market-search'),
          controller: _search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search devices',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    onPressed: _search.clear,
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
        const SizedBox(height: 14),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _filterChip(_MarketFilter.recommended, 'Recommended'),
              _filterChip(_MarketFilter.apple, 'Apple'),
              _filterChip(_MarketFilter.android, 'Android'),
              _filterChip(_MarketFilter.tablet, 'Tablet'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                '${products.length} example ${products.length == 1 ? 'device' : 'devices'}',
                style: const TextStyle(
                  color: AppColors.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            PopupMenuButton<_MarketSort>(
              key: const Key('market-sort'),
              tooltip: 'Sort products',
              initialValue: _sort,
              onSelected: (value) => setState(() => _sort = value),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: _MarketSort.featured,
                  child: Text('Featured'),
                ),
                PopupMenuItem(
                  value: _MarketSort.priceLow,
                  child: Text('Price: low to high'),
                ),
                PopupMenuItem(
                  value: _MarketSort.priceHigh,
                  child: Text('Price: high to low'),
                ),
              ],
              icon: const Icon(Icons.sort),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (products.isEmpty)
          _EmptyMarketSearch(
            onClear: () {
              _search.clear();
              setState(() => _filter = _MarketFilter.recommended);
            },
          )
        else
          _ProductGrid(
            products: products,
            onOpen: (product) => setState(() => _selected = product),
          ),
      ],
    );
  }

  Widget _filterChip(_MarketFilter value, String label) => Padding(
    padding: const EdgeInsets.only(right: 8),
    child: ChoiceChip(
      label: Text(label),
      selected: _filter == value,
      onSelected: (_) => setState(() => _filter = value),
    ),
  );

  Widget _detailView(MarketplaceProduct product) {
    final quantity = _cart[product.productId] ?? 0;
    final canAdd = product.available && quantity < product.stockQuantity;
    return AppPage(
      key: ValueKey('market-detail-${product.productId}'),
      maxWidth: 480,
      children: [
        _MarketSubHeader(
          title: 'Product detail',
          onBack: _back,
          trailing: _cartButton(),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: AspectRatio(
            aspectRatio: 1.18,
            child: Image.asset(product.imageAsset, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Illustrative image for this example listing',
          style: TextStyle(color: AppColors.muted, fontSize: 11),
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                product.productName,
                style: const TextStyle(
                  color: AppColors.ink,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            const SizedBox(width: 10),
            StatusBadge('Grade ${product.grade}', color: AppColors.green),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          product.priceLabel,
          style: const TextStyle(
            color: AppColors.green,
            fontSize: 26,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 18),
        const Text(
          'Device details',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 17,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 8),
        InfoRow(label: 'Storage', value: product.capacity),
        InfoRow(label: 'Battery health', value: '${product.batteryHealth}%'),
        InfoRow(label: 'Diagnostics', value: product.diagnostics),
        InfoRow(
          label: 'Example warranty',
          value: '${product.warrantyMonths} months',
        ),
        InfoRow(
          label: 'Availability',
          value: product.available
              ? '${product.stockQuantity} example ${product.stockQuantity == 1 ? 'unit' : 'units'}'
              : 'Sold out',
        ),
        const Divider(height: 26, color: AppColors.line),
        const Text(
          'This is a sample resale price, separate from the home collection buyback estimate. Final listings will be priced and published by an admin after refurbishment.',
          style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4),
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          key: const Key('market-add-cart'),
          onPressed: canAdd ? () => _addToCart(product) : null,
          icon: const Icon(Icons.add_shopping_cart),
          label: Text(
            product.available
                ? canAdd
                      ? 'Add to demo cart'
                      : 'Maximum example stock selected'
                : 'Sold out',
          ),
        ),
      ],
    );
  }

  Widget _cartView() {
    final entries = MarketplaceDemoData.products
        .where((product) => (_cart[product.productId] ?? 0) > 0)
        .toList();
    return AppPage(
      key: const ValueKey('market-cart'),
      maxWidth: 480,
      children: [
        _MarketSubHeader(title: 'Demo cart', onBack: _back),
        const SizedBox(height: 10),
        const _DemoNotice(),
        const SizedBox(height: 20),
        if (entries.isEmpty) ...[
          const Center(
            child: Icon(
              Icons.shopping_bag_outlined,
              size: 44,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 12),
          const Center(child: Text('Your demo cart is empty.')),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _back,
            icon: const Icon(Icons.storefront_outlined),
            label: const Text('Browse examples'),
          ),
        ] else ...[
          for (final product in entries) ...[
            _CartLine(
              product: product,
              quantity: _cart[product.productId]!,
              onDecrease: () => _changeQuantity(product, -1),
              onIncrease: _cart[product.productId]! >= product.stockQuantity
                  ? null
                  : () => _changeQuantity(product, 1),
            ),
            const Divider(height: 22, color: AppColors.line),
          ],
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Example subtotal',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                'RM ${_cartTotal.toStringAsFixed(0)}',
                style: const TextStyle(
                  color: AppColors.green,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Checkout and payment are not available for sample products. No order or payment will be created.',
            style: TextStyle(color: AppColors.muted, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: null,
            icon: const Icon(Icons.lock_outline),
            label: const Text('Checkout unavailable'),
          ),
        ],
      ],
    );
  }
}

class MarketplacePreview extends StatelessWidget {
  const MarketplacePreview({super.key, required this.onOpen});

  final ValueChanged<MarketplaceProduct> onOpen;

  @override
  Widget build(BuildContext context) => _ProductGrid(
    products: MarketplaceDemoData.products.take(2).toList(),
    onOpen: onOpen,
  );
}

class _ProductGrid extends StatelessWidget {
  const _ProductGrid({required this.products, required this.onOpen});

  final List<MarketplaceProduct> products;
  final ValueChanged<MarketplaceProduct> onOpen;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      const gap = 12.0;
      final width = (constraints.maxWidth - gap) / 2;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final product in products)
            SizedBox(
              width: width,
              child: _ProductCard(
                product: product,
                onOpen: () => onOpen(product),
              ),
            ),
        ],
      );
    },
  );
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product, required this.onOpen});

  final MarketplaceProduct product;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    padding: const EdgeInsets.all(10),
    child: InkWell(
      key: Key('market-product-${product.productId}'),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: AspectRatio(
              aspectRatio: 1,
              child: Image.asset(product.imageAsset, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 42,
            child: Text(
              product.productName,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppColors.ink,
                fontSize: 14,
                height: 1.2,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Grade ${product.grade}  |  ${product.warrantyMonths}-month example warranty',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.muted,
              fontSize: 11,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            product.priceLabel,
            style: const TextStyle(
              color: AppColors.green,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            product.available ? 'Example listing' : 'Sold out',
            style: TextStyle(
              color: product.available ? AppColors.muted : AppColors.red,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _CartLine extends StatelessWidget {
  const _CartLine({
    required this.product,
    required this.quantity,
    required this.onDecrease,
    required this.onIncrease,
  });

  final MarketplaceProduct product;
  final int quantity;
  final VoidCallback onDecrease;
  final VoidCallback? onIncrease;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Image.asset(
          product.imageAsset,
          width: 76,
          height: 76,
          fit: BoxFit.cover,
        ),
      ),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              product.productName,
              style: const TextStyle(
                color: AppColors.ink,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              product.priceLabel,
              style: const TextStyle(
                color: AppColors.green,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('cart-decrease-${product.productId}'),
                  tooltip: quantity == 1
                      ? 'Remove product'
                      : 'Decrease quantity',
                  onPressed: onDecrease,
                  icon: Icon(
                    quantity == 1 ? Icons.delete_outline : Icons.remove,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                SizedBox(
                  width: 24,
                  child: Text('$quantity', textAlign: TextAlign.center),
                ),
                IconButton(
                  key: Key('cart-increase-${product.productId}'),
                  tooltip: 'Increase quantity',
                  onPressed: onIncrease,
                  icon: const Icon(Icons.add),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
          ],
        ),
      ),
    ],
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
        icon: const Icon(Icons.arrow_back),
      ),
      const SizedBox(width: 4),
      Expanded(
        child: Text(
          title,
          style: const TextStyle(
            color: AppColors.ink,
            fontSize: 22,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      ?trailing,
    ],
  );
}

class _DemoNotice extends StatelessWidget {
  const _DemoNotice();

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: AppColors.blueSoft,
      borderRadius: BorderRadius.circular(6),
    ),
    child: const Row(
      children: [
        Icon(Icons.info_outline, size: 18, color: AppColors.blue),
        SizedBox(width: 9),
        Expanded(
          child: Text(
            'Example products only. Prices and stock are not live.',
            style: TextStyle(color: AppColors.ink, fontSize: 12, height: 1.3),
          ),
        ),
      ],
    ),
  );
}

class _EmptyMarketSearch extends StatelessWidget {
  const _EmptyMarketSearch({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const SizedBox(height: 30),
      const Icon(Icons.search_off, size: 42, color: AppColors.muted),
      const SizedBox(height: 8),
      const Text('No matching example devices.'),
      const SizedBox(height: 10),
      TextButton(onPressed: onClear, child: const Text('Clear filters')),
    ],
  );
}
