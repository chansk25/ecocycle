import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/app_models.dart';
import '../../models/marketplace_data.dart';
import '../../models/marketplace_order.dart';
import '../../services/marketplace_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/marketplace_product_image.dart';

class AdminMarketplacePage extends StatefulWidget {
  const AdminMarketplacePage({super.key, this.store});
  final MarketplaceStore? store;

  @override
  State<AdminMarketplacePage> createState() => _AdminMarketplacePageState();
}

class _AdminMarketplacePageState extends State<AdminMarketplacePage> {
  MarketplaceStore get store =>
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);
  late Future<List<MarketplaceProduct>> _products;
  late Future<List<RefurbishmentCandidate>> _candidates;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() {
    _products = store.loadProducts(admin: true);
    _candidates = store.loadCandidates();
  });

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _edit({
    MarketplaceProduct? product,
    RefurbishmentCandidate? candidate,
  }) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          _ListingEditor(store: store, product: product, candidate: candidate),
    );
    if (saved == true && mounted) {
      _message(product == null ? 'Product published.' : 'Listing updated.');
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Marketplace',
              subtitle: 'Refurbished inventory and product publishing',
              owner: 'Live',
            ),
          ),
          IconButton(
            tooltip: 'Refresh marketplace',
            onPressed: _refresh,
            icon: const Icon(AppIcons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 20),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<int>(
          segments: const [
            ButtonSegment(
              value: 0,
              icon: Icon(AppIcons.package),
              label: Text('Inventory'),
            ),
            ButtonSegment(
              value: 1,
              icon: Icon(AppIcons.wrench),
              label: Text('Ready to refurbish'),
            ),
          ],
          selected: {_tab},
          onSelectionChanged: (selection) =>
              setState(() => _tab = selection.first),
        ),
      ),
      const SizedBox(height: 18),
      if (_tab == 0)
        FutureBuilder<List<MarketplaceProduct>>(
          future: _products,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _AdminError(error: snapshot.error!, onRetry: _refresh);
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final products = snapshot.data!;
            if (products.isEmpty) {
              return const _AdminEmpty('No products have been published yet.');
            }
            return Column(
              children: [
                StatsRow(
                  stats: [
                    StatData(
                      '${products.where((p) => p.productStatus == 'available').length}',
                      'Available',
                      AppIcons.store,
                    ),
                    StatData(
                      '${products.where((p) => p.productStatus == 'reserved').length}',
                      'Reserved',
                      AppIcons.lockTimer,
                      color: AppColors.amber,
                    ),
                    StatData(
                      '${products.where((p) => p.productStatus == 'sold').length}',
                      'Sold',
                      AppIcons.checkCircle,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                for (final product in products) ...[
                  SurfaceCard(
                    child: Row(
                      children: [
                        SizedBox(
                          width: 66,
                          height: 66,
                          child: MarketplaceProductImage(product: product),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                product.productName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                'Grade ${product.grade} · ${product.productStatus} · 1 physical unit'
                                '${product.listedAt == null ? '' : ' · listed ${product.listedAt!.day}/${product.listedAt!.month}/${product.listedAt!.year}'}',
                                style: const TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                product.priceLabel,
                                style: const TextStyle(
                                  color: AppColors.green,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (product.productStatus == 'available' ||
                            product.productStatus == 'archived')
                          IconButton(
                            tooltip: 'Edit listing',
                            onPressed: () => _edit(product: product),
                            icon: const Icon(AppIcons.edit),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            );
          },
        )
      else
        FutureBuilder<List<RefurbishmentCandidate>>(
          future: _candidates,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _AdminError(error: snapshot.error!, onRetry: _refresh);
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final candidates = snapshot.data!;
            if (candidates.isEmpty) {
              return const _AdminEmpty(
                'No completed, customer-accepted collections are waiting for refurbishment.',
              );
            }
            return Column(
              children: [
                for (final candidate in candidates) ...[
                  SurfaceCard(
                    child: Row(
                      children: [
                        const Icon(AppIcons.devices, color: AppColors.green),
                        const SizedBox(width: 13),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                candidate.deviceName,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                candidate.conditionBefore,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.muted,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 104,
                          child: FilledButton.icon(
                            onPressed: () => _edit(candidate: candidate),
                            icon: const Icon(AppIcons.plus),
                            label: const Text('List'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
              ],
            );
          },
        ),
    ],
  );
}

class _ListingEditor extends StatefulWidget {
  const _ListingEditor({required this.store, this.product, this.candidate});
  final MarketplaceStore store;
  final MarketplaceProduct? product;
  final RefurbishmentCandidate? candidate;

  @override
  State<_ListingEditor> createState() => _ListingEditorState();
}

class _ListingEditorState extends State<_ListingEditor> {
  late final _name = TextEditingController(
    text: widget.product?.productName ?? widget.candidate?.deviceName ?? '',
  );
  late final _price = TextEditingController(
    text: widget.product?.price.toStringAsFixed(2) ?? '',
  );
  late final _diagnostics = TextEditingController(
    text: widget.product?.diagnostics ?? '',
  );
  late final _warranty = TextEditingController(
    text: '${widget.product?.warrantyMonths ?? 3}',
  );
  final _conditionAfter = TextEditingController();
  final _repairNote = TextEditingController();
  final _cost = TextEditingController();
  late final _battery = TextEditingController(
    text:
        widget.product?.batteryHealth == null ||
            widget.product!.batteryHealth == 0
        ? ''
        : '${widget.product!.batteryHealth}',
  );
  late String _grade = widget.product?.grade ?? 'B';
  Uint8List? _photo;
  bool _archived = false;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _archived = widget.product?.productStatus == 'archived';
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _price,
      _diagnostics,
      _warranty,
      _conditionAfter,
      _repairNote,
      _cost,
      _battery,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    final photo = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (!mounted) return;
    if (photo != null) setState(() => _photo = null);
    if (photo == null) return;
    final bytes = await photo.readAsBytes();
    if (mounted) setState(() => _photo = bytes);
  }

  Future<void> _save() async {
    final price = double.tryParse(_price.text);
    final cost = double.tryParse(_cost.text);
    final warranty = int.tryParse(_warranty.text);
    final battery = _battery.text.trim().isEmpty
        ? null
        : int.tryParse(_battery.text);
    final creating = widget.product == null;
    if (_name.text.trim().length < 5 ||
        price == null ||
        price <= 0 ||
        _diagnostics.text.trim().length < 10 ||
        warranty == null ||
        warranty < 0 ||
        warranty > 24 ||
        (_battery.text.trim().isNotEmpty && battery == null) ||
        (battery != null && (battery < 0 || battery > 100)) ||
        (creating &&
            (_photo == null ||
                cost == null ||
                cost < 0 ||
                _conditionAfter.text.trim().length < 10 ||
                _repairNote.text.trim().length < 10))) {
      setState(
        () => _error =
            'Complete all required fields with valid values and a product photo.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final imagePath = _photo == null
          ? null
          : await widget.store.uploadPhoto(_photo!);
      if (creating) {
        await widget.store.publish(
          itemId: widget.candidate!.itemId,
          conditionAfter: _conditionAfter.text.trim(),
          repairNote: _repairNote.text.trim(),
          refurbishmentCost: cost!,
          productName: _name.text.trim(),
          price: price,
          grade: _grade,
          batteryHealth: battery,
          diagnostics: _diagnostics.text.trim(),
          warrantyMonths: warranty,
          imagePath: imagePath,
        );
      } else {
        await widget.store.updateProduct(
          product: widget.product!,
          name: _name.text.trim(),
          price: price,
          diagnostics: _diagnostics.text.trim(),
          warrantyMonths: warranty,
          grade: _grade,
          batteryHealth: battery,
          archived: _archived,
          imagePath: imagePath,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = marketplaceErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.product == null ? 'Refurbish and list' : 'Edit listing'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.candidate != null) ...[
              Text(
                'Before: ${widget.candidate!.conditionBefore}',
                style: const TextStyle(color: AppColors.muted, fontSize: 12),
              ),
              const SizedBox(height: 12),
              _field(
                _conditionAfter,
                'Condition after refurbishment',
                maxLines: 2,
              ),
              _field(_repairNote, 'Repair work and notes', maxLines: 2),
              _field(_cost, 'Refurbishment cost (RM)', numeric: true),
            ],
            _field(_name, 'Product name'),
            _field(_price, 'Resale price (RM)', numeric: true),
            _field(_diagnostics, 'Diagnostics summary', maxLines: 2),
            Row(
              children: [
                Expanded(
                  child: _field(_warranty, 'Warranty months', numeric: true),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _field(_battery, 'Battery health %', numeric: true),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              initialValue: _grade,
              decoration: const InputDecoration(labelText: 'Condition grade'),
              items: const [
                DropdownMenuItem(value: 'A', child: Text('A · Excellent')),
                DropdownMenuItem(value: 'B', child: Text('B · Good')),
                DropdownMenuItem(value: 'C', child: Text('C · Fair')),
                DropdownMenuItem(value: 'D', child: Text('D · Functional')),
              ],
              onChanged: (value) => setState(() => _grade = value ?? 'B'),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _saving ? null : _pickPhoto,
              icon: const Icon(AppIcons.cameraPlus),
              label: Text(
                _photo == null
                    ? widget.product?.imagePath == null
                          ? 'Add product photo'
                          : 'Replace photo'
                    : 'Photo selected',
              ),
            ),
            if (_photo != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadii.sm),
                child: Image.memory(
                  _photo!,
                  height: 130,
                  width: 130,
                  fit: BoxFit.cover,
                ),
              ),
            ] else if (widget.product?.imageUrl != null) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 130,
                width: 130,
                child: MarketplaceProductImage(product: widget.product!),
              ),
            ],
            if (widget.product != null)
              SwitchListTile(
                title: const Text('Archive listing'),
                value: _archived,
                onChanged: (value) => setState(() => _archived = value),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: const TextStyle(color: AppColors.red),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton.icon(
        onPressed: _saving ? null : _save,
        icon: _saving
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(AppIcons.check),
        label: Text(widget.product == null ? 'Publish' : 'Save'),
      ),
    ],
  );

  Widget _field(
    TextEditingController controller,
    String label, {
    bool numeric = false,
    int maxLines = 1,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

class AdminMarketplaceOrdersPage extends StatefulWidget {
  const AdminMarketplaceOrdersPage({super.key, this.store});
  final MarketplaceStore? store;

  @override
  State<AdminMarketplaceOrdersPage> createState() =>
      _AdminMarketplaceOrdersPageState();
}

class _AdminMarketplaceOrdersPageState
    extends State<AdminMarketplaceOrdersPage> {
  MarketplaceStore get store =>
      widget.store ?? SupabaseMarketplaceStore(Supabase.instance.client);
  late Future<List<MarketplaceOrder>> _orders;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() {
    _orders = store.loadOrders(admin: true);
  });

  Future<void> _advance(MarketplaceOrder order) async {
    final next = order.status == 'processing' ? 'shipped' : 'completed';
    final label = next == 'shipped' ? 'shipped' : 'delivered';
    // Order status only moves forward, so confirm before changing it.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Mark order as $label?'),
        content: Text(
          'Order ${order.orderId.substring(0, 8).toUpperCase()} cannot be '
          'moved back after this.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Mark $label'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyId = order.orderId);
    try {
      await store.advanceOrder(order.orderId, next);
      if (mounted) _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(marketplaceErrorMessage(error))));
      }
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      Row(
        children: [
          const Expanded(
            child: AdminHeader(
              title: 'Orders & Payments',
              subtitle: 'Paid marketplace orders and fulfilment',
              owner: 'Live',
            ),
          ),
          IconButton(
            tooltip: 'Refresh orders',
            onPressed: _refresh,
            icon: const Icon(AppIcons.refresh, color: AppColors.green),
          ),
        ],
      ),
      const SizedBox(height: 20),
      FutureBuilder<List<MarketplaceOrder>>(
        future: _orders,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _AdminError(error: snapshot.error!, onRetry: _refresh);
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.data!.isEmpty) {
            return const _AdminEmpty('No paid orders yet.');
          }
          return Column(
            children: [
              for (final order in snapshot.data!) ...[
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Order ${order.orderId.substring(0, 8).toUpperCase()}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          OrderStatusBadge(order.status),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${order.createdAt.day}/${order.createdAt.month}/${order.createdAt.year} · ${order.paymentStatus ?? 'Unknown payment'}',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                      if (order.customerId.isNotEmpty)
                        Text(
                          'Customer ID: ${order.customerId}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                          ),
                        ),
                      const Divider(height: 22),
                      for (final item in order.items)
                        Text(
                          '${item.productName} × ${item.quantity} · RM ${item.subtotal.toStringAsFixed(2)}',
                        ),
                      const SizedBox(height: 8),
                      Text(
                        'RM ${order.totalAmount.toStringAsFixed(2)}',
                        style: const TextStyle(
                          color: AppColors.green,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Deliver to: ${order.deliveryAddress}',
                        style: const TextStyle(
                          color: AppColors.muted,
                          fontSize: 12,
                        ),
                      ),
                      if (order.transactionRef != null)
                        Text(
                          'Stripe: ${order.transactionRef}',
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 11,
                          ),
                        ),
                      if (order.status == 'processing' ||
                          order.status == 'shipped') ...[
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _busyId == order.orderId
                              ? null
                              : () => _advance(order),
                          icon: Icon(
                            order.status == 'processing'
                                ? AppIcons.truck
                                : AppIcons.taskDone,
                          ),
                          label: Text(
                            order.status == 'processing'
                                ? 'Mark shipped'
                                : 'Mark delivered',
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
            ],
          );
        },
      ),
    ],
  );
}

class _AdminError extends StatelessWidget {
  const _AdminError({required this.error, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => SurfaceCard(
    child: Row(
      children: [
        const Icon(AppIcons.offline, color: AppColors.amber),
        const SizedBox(width: 12),
        Expanded(child: Text(marketplaceErrorMessage(error))),
        IconButton(
          tooltip: 'Retry',
          onPressed: onRetry,
          icon: const Icon(AppIcons.refresh),
        ),
      ],
    ),
  );
}

class _AdminEmpty extends StatelessWidget {
  const _AdminEmpty(this.message);
  final String message;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 44),
    child: Center(
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(color: AppColors.muted),
      ),
    ),
  );
}
