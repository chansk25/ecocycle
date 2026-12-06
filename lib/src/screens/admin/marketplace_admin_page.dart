import '../../widgets/return_parcel.dart';
import 'shipment_dialogs.dart';
import 'checkout_review_panel.dart';
import 'admin_widgets.dart';
import '../../widgets/motion.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/app_models.dart';
import '../../models/marketplace_data.dart';
import '../../models/marketplace_order.dart';
import '../../models/service_flow_data.dart';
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
  late Future<Map<String, ListingCost>> _costs;
  int _tab = 0;
  String _inventoryFilter = 'all';
  String? _openingItemId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() {
    _products = store.loadProducts(admin: true);
    _candidates = store.loadCandidates();
    // The inventory stays usable when the cost line cannot be read.
    _costs = Future.sync(
      store.loadListingCosts,
    ).then((costs) => costs, onError: (_) => const <String, ListingCost>{});
  });

  void _message(String text) => AppNotice.show(context, text);

  Future<void> _edit({
    MarketplaceProduct? product,
    RefurbishmentCandidate? candidate,
  }) async {
    if (_openingItemId != null) return;
    MarketplaceListingDraft? draft;
    if (candidate != null) {
      setState(() => _openingItemId = candidate.itemId);
      try {
        draft = await store.loadListingDraft(candidate.itemId);
      } catch (error) {
        if (mounted) _message(marketplaceErrorMessage(error));
        return;
      } finally {
        if (mounted) setState(() => _openingItemId = null);
      }
      if (!mounted) return;
    }
    final saved = await showEcoDialog<bool>(
      context: context,
      builder: (_) => _ListingEditor(
        store: store,
        product: product,
        candidate: candidate,
        draft: draft,
        costs: _costs,
      ),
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
              owner: 'Catalogue',
            ),
          ),
          IconButton(
            tooltip: 'Refresh marketplace',
            onPressed: _refresh,
            icon: Icon(AppIcons.refresh, color: context.colors.green),
          ),
        ],
      ),
      const SizedBox(height: 20),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SegmentedButton<int>(
          segments: [
            ButtonSegment(
              value: 0,
              icon: const Icon(AppIcons.package),
              label: FilterListCount(
                'Inventory',
                _products,
                selected: _tab == 0,
              ),
            ),
            ButtonSegment(
              value: 1,
              icon: const Icon(AppIcons.wrench),
              label: FilterListCount(
                'Ready to refurbish',
                _candidates,
                selected: _tab == 1,
              ),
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
            bool listed(MarketplaceProduct p, String status) =>
                status == 'all' ||
                (status == 'returns'
                    ? p.returnState != 'none'
                    : p.productStatus == status);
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
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final status in const [
                      'all',
                      'available',
                      'reserved',
                      'sold',
                      'archived',
                      'returns',
                    ])
                      ChoiceChip(
                        key: ValueKey('inventory-filter-$status'),
                        label: FilterCountLabel(
                          switch (status) {
                            'all' => 'All',
                            'returns' => 'Return inspection',
                            _ =>
                              '${status[0].toUpperCase()}${status.substring(1)}',
                          },
                          products.where((p) => listed(p, status)).length,
                          selected: _inventoryFilter == status,
                        ),
                        selected: _inventoryFilter == status,
                        onSelected: (_) =>
                            setState(() => _inventoryFilter = status),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                for (final product in products.where(
                  (p) => listed(p, _inventoryFilter),
                )) ...[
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
                              const SizedBox(height: 2),
                              Text(
                                'Grade ${product.grade} · ${product.productStatus} · 1 physical unit'
                                '${product.listedAt == null ? '' : ' · listed ${product.listedAt!.day}/${product.listedAt!.month}/${product.listedAt!.year}'}',
                                style: TextStyle(
                                  color: context.colors.muted,
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  StatusBadge(
                                    product.statusLabel,
                                    color: switch (product.productStatus) {
                                      'available' => AppColors.green,
                                      'reserved' => AppColors.amber,
                                      'sold' => AppColors.blue,
                                      _ => context.colors.muted,
                                    },
                                  ),
                                  if (product.returnStateLabel
                                      case final label?)
                                    StatusBadge(
                                      label,
                                      color: product.returnState == 'passed'
                                          ? AppColors.green
                                          : AppColors.amber,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                product.priceLabel,
                                style: TextStyle(
                                  color: context.colors.green,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              _ListingCostLine(product: product, costs: _costs),
                            ],
                          ),
                        ),
                        if (product.productStatus == 'available' ||
                            (product.productStatus == 'archived' &&
                                product.stockQuantity == 1))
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
                        Icon(AppIcons.devices, color: context.colors.green),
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
                                style: TextStyle(
                                  color: context.colors.muted,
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
                            onPressed: _openingItemId != null
                                ? null
                                : () => _edit(candidate: candidate),
                            icon: _openingItemId == candidate.itemId
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(AppIcons.plus),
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
  const _ListingEditor({
    required this.store,
    this.product,
    this.candidate,
    this.draft,
    this.costs,
  });
  final MarketplaceStore store;
  final MarketplaceProduct? product;
  final RefurbishmentCandidate? candidate;
  final MarketplaceListingDraft? draft;

  /// Costs already loaded for the inventory list.
  final Future<Map<String, ListingCost>>? costs;

  @override
  State<_ListingEditor> createState() => _ListingEditorState();
}

class _AdditionalPhoto {
  _AdditionalPhoto.saved(this.path) : bytes = null;
  _AdditionalPhoto.picked(this.bytes) : path = null;
  final Uint8List? bytes;
  String? path;
}

class _ListingEditorState extends State<_ListingEditor> {
  MarketplaceProduct? get _original => widget.product ?? widget.draft?.product;
  late final _name = TextEditingController(
    text: _original?.productName ?? widget.candidate?.deviceName ?? '',
  );
  late final _price = TextEditingController(
    text: _original?.price.toStringAsFixed(2) ?? '',
  );
  late final _diagnostics = TextEditingController(
    text: _original?.diagnostics ?? '',
  );
  late final _warranty = TextEditingController(
    text: '${_original?.warrantyMonths ?? 3}',
  );
  late final _conditionAfter = TextEditingController(
    text: widget.draft?.conditionAfter ?? '',
  );
  late final _repairNote = TextEditingController(
    text: widget.draft?.repairNote ?? '',
  );
  late final _cost = TextEditingController(
    text: widget.draft?.refurbishmentCost.toStringAsFixed(2) ?? '',
  );
  late final _battery = TextEditingController(
    text: _original?.batteryHealth == null || _original!.batteryHealth == 0
        ? ''
        : '${_original!.batteryHealth}',
  );
  late String _grade = _original?.grade ?? 'B';
  Uint8List? _photo;
  bool _pickingPhoto = false;
  late final List<_AdditionalPhoto> _extras = [
    for (final path in _original?.galleryPaths ?? const <String>[])
      _AdditionalPhoto.saved(path),
  ];
  bool _galleryChanged = false;
  String? _uploadedCover;
  bool _archived = false;
  bool _saving = false;
  String? _error;
  final _errorKey = GlobalKey();

  /// The message sits under the last field, so bring it into view.
  void _showError(String message) {
    setState(() => _error = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _errorKey.currentContext;
      if (target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 200),
      );
    });
  }

  /// The refurbishment record of a published listing, shown read only.
  Future<RefurbishmentNotes?>? _notes;

  @override
  void initState() {
    super.initState();
    _archived = widget.product?.productStatus == 'archived';
    if (widget.product case final product?) {
      _notes = Future.sync(
        () => widget.store.loadRefurbishmentNotes(product.productId),
      ).then<RefurbishmentNotes?>((notes) => notes, onError: (_) => null);
    }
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
    if (_saving || _pickingPhoto) return;
    setState(() => _pickingPhoto = true);
    try {
      final photo = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (photo == null || !mounted) return;
      final bytes = await photo.readAsBytes();
      // Check before replacing a good preview; cancelling or selecting a bad
      // file must not discard the current listing photo or an earlier choice.
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
      codec.dispose();
      if (mounted) {
        setState(() {
          _photo = bytes;
          _uploadedCover = null;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        _showError('Could not open this photo. Choose a valid image.');
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Future<void> _addPhotos() async {
    if (_saving || _pickingPhoto) return;
    setState(() => _pickingPhoto = true);
    try {
      final files = await ImagePicker().pickMultiImage(
        maxWidth: 1600,
        imageQuality: 90,
      );
      if (!mounted || files.isEmpty) return;
      final availableCover = _photo == null && !_hasExistingPhoto ? 1 : 0;
      if (_extras.length + files.length >
          maxAdditionalListingPhotos + availableCover) {
        _showError('Choose up to five additional photos in total.');
        return;
      }
      final added = <_AdditionalPhoto>[];
      for (final file in files) {
        final bytes = await file.readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 240);
        codec.dispose();
        added.add(_AdditionalPhoto.picked(bytes));
      }
      if (mounted) {
        setState(() {
          if (_photo == null && !_hasExistingPhoto && added.isNotEmpty) {
            _photo = added.removeAt(0).bytes;
            _uploadedCover = null;
          }
          _extras.addAll(added);
          _galleryChanged = true;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        _showError('Could not open the selected photos. Choose valid images.');
      }
    } finally {
      if (mounted) setState(() => _pickingPhoto = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _pickingPhoto) return;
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
            ((_photo == null && !_hasExistingPhoto) ||
                cost == null ||
                cost < 0 ||
                _conditionAfter.text.trim().length < 10 ||
                _repairNote.text.trim().length < 10))) {
      _showError(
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
          ? _original?.imagePath
          : (_uploadedCover ??= await widget.store.uploadPhoto(_photo!));
      List<String>? extraPaths;
      if (_galleryChanged) {
        extraPaths = [];
        for (final photo in _extras) {
          photo.path ??= await widget.store.uploadPhoto(photo.bytes!);
          extraPaths.add(photo.path!);
        }
      }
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
          extraImagePaths: extraPaths,
          expectedExtraImagePaths: _original?.extraImagePaths,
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
          extraImagePaths: extraPaths,
          expectedExtraImagePaths: _original?.extraImagePaths,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) _showError(marketplaceErrorMessage(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    constraints: EcoDialog.wide(560),
    cancelAction: TextButton(
      onPressed: _saving ? null : () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text(
      widget.product != null
          ? 'Edit listing'
          : widget.draft != null
          ? 'Review and relist'
          : 'Refurbish and list',
    ),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _photoSection(),
            const SizedBox(height: 20),
            if (widget.draft != null) ...[
              const Text(
                'Previous listing details and photo restored. Update only what changed.',
              ),
              const SizedBox(height: 16),
            ],
            if (widget.candidate != null) ...[
              Text(
                'Before: ${widget.candidate!.conditionBefore}',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              const SizedBox(height: 12),
              _field(
                _conditionAfter,
                'Condition after refurbishment',
                maxLines: 2,
                helper: 'Shown to buyers on the product page.',
              ),
              _field(
                _repairNote,
                'Repair work and notes',
                maxLines: 2,
                helper: 'Shown to buyers on the product page.',
              ),
              _field(
                _cost,
                'Refurbishment cost (RM)',
                numeric: true,
                helper: 'Internal. Used for the margin here and in Reports.',
              ),
            ],
            if (widget.product case final product?)
              _RefurbishmentRecord(
                product: product,
                notes: _notes!,
                costs: widget.costs,
              ),
            _field(_name, 'Product name'),
            _field(_price, 'Resale price (RM)', numeric: true),
            _field(_diagnostics, 'Diagnostics summary', maxLines: 2),
            if (MediaQuery.sizeOf(context).width < 600 ||
                MediaQuery.textScalerOf(context).scale(14) > 18) ...[
              _field(_warranty, 'Warranty months', numeric: true),
              _field(_battery, 'Battery health %', numeric: true),
            ] else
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
            ecoSelectField<String>(
              context,
              initialValue: _grade,
              decoration: const InputDecoration(labelText: 'Condition grade'),
              items: [
                for (final grade in const ['A', 'B', 'C', 'D'])
                  DropdownMenuItem(
                    value: grade,
                    child: Text('$grade · ${marketplaceGradeLabel(grade)}'),
                  ),
              ],
              onChanged: (value) => setState(() => _grade = value ?? 'B'),
            ),
            const SizedBox(height: 16),
            if (widget.product != null)
              SwitchListTile(
                title: const Text('Archive listing'),
                value: _archived,
                onChanged: (value) => setState(() => _archived = value),
              ),
            if (_error != null)
              Padding(
                key: _errorKey,
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: context.colors.red),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton.icon(
        onPressed: _saving || _pickingPhoto ? null : _save,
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

  bool get _hasExistingPhoto =>
      _original != null &&
      (_original!.imageAsset.isNotEmpty ||
          (_original!.imageUrl?.isNotEmpty ?? false) ||
          (_original!.imagePath?.isNotEmpty ?? false));

  Widget _photoImage() => _photo != null
      ? Image.memory(_photo!, fit: BoxFit.contain)
      : MarketplaceProductImage(product: _original!, fit: BoxFit.contain);

  void _viewPhoto() => showEcoDialog<void>(
    context: context,
    builder: (_) => EcoDialog(
      constraints: EcoDialog.wide(720),
      title: const Text('Product photo'),
      content: SizedBox(
        width: 720,
        height: 440,
        child: InteractiveViewer(child: _photoImage()),
      ),
    ),
  );

  Widget _photoSection() {
    final hasPhoto = _photo != null || _hasExistingPhoto;
    return SizedBox(
      width: double.infinity,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _photo != null
                      ? 'New photo preview'
                      : 'Current product photo',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              if (hasPhoto)
                IconButton(
                  tooltip: 'View product photo',
                  onPressed: _viewPhoto,
                  icon: const Icon(Icons.zoom_in),
                ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppRadii.md),
            child: Material(
              color: context.colors.field,
              child: OverlayInkAction(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadii.md),
                ),
                key: const Key('listing-photo-preview'),
                onTap: hasPhoto ? _viewPhoto : null,
                child: SizedBox(
                  height: hasPhoto ? 200 : 120,
                  child: hasPhoto
                      ? _photoImage()
                      : Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                AppIcons.cameraPlus,
                                color: context.colors.muted,
                                size: 30,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'No product photo yet',
                                style: TextStyle(color: context.colors.muted),
                              ),
                            ],
                          ),
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _saving || _pickingPhoto ? null : _pickPhoto,
            icon: const Icon(AppIcons.cameraPlus),
            label: Text(
              _pickingPhoto
                  ? 'Opening photo...'
                  : hasPhoto
                  ? 'Replace photo'
                  : 'Add product photo',
            ),
          ),
          if (_extras.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (index, photo) in _extras.indexed)
                  SizedBox(
                    width: 86,
                    height: 88,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: photo.bytes != null
                              ? Image.memory(photo.bytes!, fit: BoxFit.contain)
                              : MarketplaceImage(
                                  imageUrl:
                                      _original?.extraImageUrls[photo.path],
                                  imageAsset:
                                      _original?.isReferencePhoto(
                                            photo.path!,
                                          ) ==
                                          true
                                      ? photo.path!
                                      : '',
                                  fit: BoxFit.contain,
                                ),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: IconButton.filledTonal(
                            tooltip: 'Remove additional photo ${index + 1}',
                            icon: const Icon(Icons.close, size: 16),
                            onPressed: _saving || _pickingPhoto
                                ? null
                                : () => setState(() {
                                    _extras.removeAt(index);
                                    _galleryChanged = true;
                                  }),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if (_extras.length < maxAdditionalListingPhotos)
            TextButton.icon(
              key: const Key('listing-add-photos'),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Add gallery photos'),
              onPressed: !_saving && !_pickingPhoto ? _addPhotos : null,
            ),
          if (_photo != null)
            TextButton(
              onPressed: _saving || _pickingPhoto
                  ? null
                  : () => setState(() {
                      _photo = !_hasExistingPhoto && _extras.isNotEmpty
                          ? _extras.removeAt(0).bytes
                          : null;
                      _uploadedCover = null;
                    }),
              child: Text(
                _hasExistingPhoto
                    ? 'Keep current photo'
                    : 'Remove selected photo',
              ),
            ),
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool numeric = false,
    int maxLines = 1,
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: TextField(
      controller: controller,
      maxLines: maxLines,
      keyboardType: numeric
          ? const TextInputType.numberWithOptions(decimal: true)
          : null,
      decoration: InputDecoration(labelText: label, helperText: helper),
    ),
  );
}

/// What was recorded when the device was listed. It belongs to the
/// refurbishment record, so editing the listing does not change it.
class _RefurbishmentRecord extends StatelessWidget {
  const _RefurbishmentRecord({
    required this.product,
    required this.notes,
    required this.costs,
  });
  final MarketplaceProduct product;
  final Future<RefurbishmentNotes?> notes;
  final Future<Map<String, ListingCost>>? costs;

  @override
  Widget build(BuildContext context) => FutureBuilder<RefurbishmentNotes?>(
    future: notes,
    builder: (context, noteSnapshot) => FutureBuilder<Map<String, ListingCost>>(
      future: costs,
      builder: (context, costSnapshot) {
        final record = noteSnapshot.data;
        final cost = costSnapshot.data?[product.productId];
        if ((record == null || record.isEmpty) && cost == null) {
          return const SizedBox.shrink();
        }
        return Container(
          key: const ValueKey('refurbishment-record'),
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 18),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.md),
            border: Border.all(color: context.colors.line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Refurbishment record',
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Recorded when the device was listed. Read only.',
                style: TextStyle(color: context.colors.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              if (record != null && record.conditionAfter.isNotEmpty)
                InfoRow(
                  label: 'Condition after refurbishment',
                  value: record.conditionAfter,
                ),
              if (record != null && record.repairNote.isNotEmpty)
                InfoRow(
                  label: 'Repair work and notes',
                  value: record.repairNote,
                ),
              if (cost != null)
                InfoRow(
                  label: 'Refurbishment cost',
                  value: formatRm(cost.refurbishmentCost),
                ),
            ],
          ),
        );
      },
    ),
  );
}

/// What the device cost and what is left of the resale price.
class _ListingCostLine extends StatelessWidget {
  const _ListingCostLine({required this.product, required this.costs});
  final MarketplaceProduct product;
  final Future<Map<String, ListingCost>> costs;

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, ListingCost>>(
    future: costs,
    builder: (context, snapshot) {
      final cost = snapshot.data?[product.productId];
      if (cost == null) return const SizedBox.shrink();
      final margin = cost.margin(product.price);
      final muted = TextStyle(color: context.colors.muted, fontSize: 12);
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text.rich(
          key: ValueKey('listing-cost-${product.productId}'),
          TextSpan(
            style: muted,
            children: [
              TextSpan(
                text:
                    '${cost.buybackPrice == null ? 'No buyback record' : 'Buyback ${formatRm(cost.buybackPrice!)}'}'
                    ' · Refurbishment ${formatRm(cost.refurbishmentCost)} · '
                    '${product.productStatus == 'sold' ? 'Margin' : 'Expected margin'} ',
              ),
              TextSpan(
                text: formatRmSigned(margin),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: margin < 0 ? context.colors.red : context.colors.ink,
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class AdminMarketplaceOrdersPage extends StatefulWidget {
  const AdminMarketplaceOrdersPage({
    super.key,
    this.store,
    this.initialFilter = 'all',
    this.orderId,
    this.returnId,
  });
  final String? returnId;
  final String initialFilter;
  final String? orderId;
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
  late String _filter = widget.initialFilter;
  String _query = '';

  String _groupFor(String filter) => switch (filter) {
    'reconcile' => 'reconcile',
    'requests' || 'parcels' || 'review' => 'requests',
    _ => 'all',
  };
  String get _group => _groupFor(_filter);
  static const _filters = <String, String>{
    'all': 'All orders',
    'ship': 'To ship',
    'transit': 'In transit',
    'missing': 'Parcel enquiries',
    'requests': 'Returns & cancellations',
    'parcels': 'Return parcels',
    'review': 'Awaiting review',
  };

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() => setState(() {
    _orders = store.loadOrders(
      admin: true,
      orderId: widget.orderId,
      returnId: widget.returnId,
    );
  });

  void _message(String text) => AppNotice.show(context, text);

  bool _matches(MarketplaceOrder order, String filter) => switch (filter) {
    'missing' => order.parcelIssueOpen,
    'ship' => order.readyToShip,
    'review' => order.needsReturnDecision,
    'transit' => order.status == 'shipped',
    'requests' => order.returnRequest != null,
    'parcels' =>
      order.returnRequest?.requestType == 'return' &&
          order.returnRequest?.status == 'approved',
    _ => true,
  };

  /// Whether [order] is listed under [filter] with the current search text.
  bool _listed(MarketplaceOrder order, String filter) =>
      _matches(order, filter) &&
      [
        orderRef(order.orderId),
        order.orderId,
        order.trackingNo ?? '',
        order.returnRequest?.returnTracking ?? '',
      ].any((v) => v.toLowerCase().contains(_query));

  /// Runs [action] for [order]; shows [done] (when not empty) or the error.
  /// Returns whether it succeeded.
  Future<bool> _run(
    MarketplaceOrder order,
    Future<void> Function() action,
    String done,
  ) async {
    setState(() => _busyId = order.orderId);
    try {
      await action();
      if (!mounted) return true;
      if (done.isNotEmpty) _message(done);
      _refresh();
      return true;
    } catch (error) {
      if (mounted) {
        _message(marketplaceErrorMessage(error));
        _refresh();
      }
      return false;
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _ship(MarketplaceOrder order) async {
    final saved = await showEcoDialog<bool>(
      context: context,
      builder: (_) => ShipmentDialog(order: order, store: store),
    );
    if (!mounted) return;
    _refresh();
    if (saved == true) {
      _message(
        order.status == 'shipped'
            ? 'Tracking correction saved.'
            : 'Shipment saved.',
      );
    }
  }

  Future<void> _deliver(MarketplaceOrder order) async {
    final result = await showEcoDialog<(DateTime, String)>(
      context: context,
      builder: (_) => DeliveryConfirmationDialog(order: order),
    );
    if (result == null || !mounted) return;
    await _run(
      order,
      () => store.confirmDelivery(order, result.$1, result.$2),
      '${orderRef(order.orderId)} marked delivered.',
    );
  }

  Future<void> _issueInstructions(MarketplaceOrder order) async {
    final request = order.returnRequest!;
    final result = await showEcoDialog<(String, String)>(
      context: context,
      builder: (_) => _InstructionsDialog(request: request),
    );
    if (result == null || !mounted) return;
    await _run(
      order,
      () => store.issueReturnInstructions(request, result.$1, result.$2),
      'Return instructions sent to the customer.',
    );
  }

  Future<void> _decide(MarketplaceOrder order, bool approve) async {
    final request = order.returnRequest!;
    if (approve && !request.isCancel) {
      await _issueInstructions(order);
      return;
    }
    final note = await showEcoDialog<String>(
      context: context,
      builder: (_) => _DecisionDialog(request: request, approve: approve),
    );
    if (note == null || !mounted) return;
    await _run(
      order,
      () => store.decideReturn(
        request.returnId,
        approve,
        note.isEmpty ? null : note,
      ),
      approve
          ? '${request.typeLabel} approved. Refund the payment next.'
          : '${request.typeLabel} declined. The customer was told why.',
    );
  }

  Future<void> _cancelPaid(MarketplaceOrder order) async {
    final result = await showEcoDialog<(String, bool)>(
      context: context,
      builder: (_) => _MarketplaceNoteDialog(
        title: 'Cancel and refund ${orderRef(order.orderId)}',
        prompt:
            'Refund ${formatRm(order.totalAmount)} to the original payment method. '
            'Shipping is blocked while Stripe processes the refund. Enter the reason.',
        confirmLabel: 'Cancel and refund',
      ),
    );
    if (result == null || !mounted) return;
    var done = false;
    final ok = await _run(order, () async {
      final id = await store.cancelPaidOrder(order.orderId, result.$1);
      done = await store.refundReturn(id);
    }, '');
    if (ok && mounted) {
      _message(
        done
            ? 'Cancellation refunded. Inventory can be relisted.'
            : 'Cancellation saved. Stripe refund is pending; shipping and inventory remain held.',
      );
    }
    // A provider failure still leaves an approved, retryable cancellation.
    if (mounted) _refresh();
  }

  Future<void> _receive(MarketplaceOrder order) async {
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (ctx) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        title: const Text('Record all devices received?'),
        content: Text(
          'Confirm every device in ${orderRef(order.orderId)} is physically back. '
          'Inspection is required before any device can be relisted.',
        ),
        actions: [
          FilledButton(
            key: const Key('confirm-return-received'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('All devices received'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _run(
        order,
        () => store.receiveReturn(order.returnRequest!.returnId),
        'Receipt recorded. Inspect the devices next.',
      );
    }
  }

  Future<void> _inspect(MarketplaceOrder order) async {
    final result = await showEcoDialog<(String, bool)>(
      context: context,
      builder: (_) => const _MarketplaceNoteDialog(
        title: 'Check returned devices',
        prompt:
            'Record the condition and checks for every returned device. '
            'Check the device identity, reported fault and condition before approving the refund.',
        confirmLabel: 'Save inspection',
        inspection: true,
      ),
    );
    if (result == null || !mounted) return;
    await _run(
      order,
      () => store.inspectReturn(
        order.returnRequest!.returnId,
        result.$2,
        result.$1,
      ),
      result.$2
          ? 'Inspection passed. Relisting is unlocked after the refund succeeds.'
          : 'Inspection failed. Inventory remains held.',
    );
  }

  Future<void> _refundStripe(MarketplaceOrder order) async {
    final request = order.returnRequest!;
    final confirmed = await showEcoDialog<bool>(
      context: context,
      builder: (dialogContext) => EcoDialog(
        cancelAction: TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Cancel'),
        ),
        title: const Text('Refund through Stripe?'),
        content: Text(
          '${formatRm(order.payment?.amount ?? order.totalAmount)} goes back '
          'to the customer\'s original payment method.',
        ),
        actions: [
          FilledButton(
            key: const Key('confirm-stripe-refund'),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Refund now'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    var done = true;
    final ok = await _run(
      order,
      () async => done = await store.refundReturn(request.returnId),
      '',
    );
    if (!ok || !mounted) return;
    _message(
      done
          ? '${orderRef(order.orderId)} refunded.'
          : 'Stripe is still processing this refund. Tap Refund again later '
                'to record it.',
    );
  }

  Future<void> _resolveParcel(MarketplaceOrder order) async {
    final note = await showEcoDialog<String>(
      context: context,
      builder: (_) => const _MarketplaceNoteDialog(
        title: 'Resolve parcel enquiry',
        prompt: 'Record the courier check and tell the customer what happened.',
        confirmLabel: 'Send resolution',
      ),
    );
    if (note == null || !mounted) return;
    await _run(
      order,
      () => (store as ParcelIssueStore).reviewParcel(
        order.orderId,
        resolution: note,
      ),
      'Customer notified.',
    );
  }

  Future<void> _refundManual(MarketplaceOrder order) async {
    final request = order.returnRequest!;
    final reference = await showEcoDialog<String>(
      context: context,
      builder: (_) => const _ManualRefundDialog(),
    );
    if (reference == null || !mounted) return;
    await _run(
      order,
      () => store.recordManualRefund(request.returnId, reference),
      'Refund recorded for ${orderRef(order.orderId)}.',
    );
  }

  @override
  Widget build(BuildContext context) => AppPage(
    maxWidth: 1240,
    padding: const EdgeInsets.fromLTRB(26, 25, 26, 36),
    children: [
      if (widget.orderId == null) ...[
        Row(
          children: [
            const Expanded(
              child: AdminHeader(
                title: 'Orders & Payments',
                subtitle: 'Paid orders, shipping, returns and refunds',
                owner: 'Fulfilment',
              ),
            ),
            IconButton(
              tooltip: 'Refresh orders',
              onPressed: _refresh,
              icon: Icon(AppIcons.refresh, color: context.colors.green),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final group in [
              if (store is CheckoutReviewStore) ('reconcile', 'Payments'),
              ('all', 'Orders'),
              ('requests', 'Returns'),
            ])
              ChoiceChip(
                label: Text(group.$2),
                selected: group.$1 == _group,
                onSelected: (_) => setState(() => _filter = group.$1),
              ),
          ],
        ),
        if (_group != 'reconcile') ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('shipment-search'),
            onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              labelText: 'Search order or tracking number',
            ),
          ),
          const SizedBox(height: 10),
          FutureBuilder<List<MarketplaceOrder>>(
            future: _orders,
            builder: (context, snapshot) {
              final orders = snapshot.data ?? const <MarketplaceOrder>[];
              return Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final entry in _filters.entries.where(
                    (e) => _groupFor(e.key) == _group,
                  ))
                    ChoiceChip(
                      key: ValueKey('order-filter-${entry.key}'),
                      label: FilterCountLabel(
                        entry.value,
                        snapshot.hasData
                            ? orders.where((o) => _listed(o, entry.key)).length
                            : null,
                        selected: _filter == entry.key,
                      ),
                      selected: _filter == entry.key,
                      onSelected: (_) => setState(() => _filter = entry.key),
                    ),
                ],
              );
            },
          ),
        ],
        const SizedBox(height: 16),
      ],
      if (_filter == 'reconcile' && store is CheckoutReviewStore)
        CheckoutReviewPanel(
          key: ObjectKey(_orders),
          store: store as CheckoutReviewStore,
        )
      else
        FutureBuilder<List<MarketplaceOrder>>(
          future: _orders,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _AdminError(error: snapshot.error!, onRetry: _refresh);
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            if (widget.orderId != null &&
                !snapshot.data!.any((o) => o.orderId == widget.orderId)) {
              return const _AdminEmpty('This order is no longer available.');
            }
            if (widget.returnId != null &&
                !snapshot.data!.any(
                  (o) =>
                      o.orderId == widget.orderId &&
                      o.returnRequest?.returnId == widget.returnId,
                )) {
              return const _AdminEmpty(
                'This return or cancellation request is no longer available.',
              );
            }
            if (snapshot.data!.isEmpty) {
              return const _AdminEmpty('No paid orders yet.');
            }
            final orders = snapshot.data!
                .where(
                  (o) => widget.orderId == null
                      ? _listed(o, _filter)
                      : o.orderId == widget.orderId,
                )
                .toList();
            if (orders.isEmpty) {
              return const _AdminEmpty('No orders in this view.');
            }
            return Column(
              children: [
                for (final order in orders) ...[
                  _AdminOrderCard(
                    store: store,
                    showDetails: widget.orderId != null,
                    requestOnly: widget.returnId != null,
                    order: order,
                    busy: _busyId == order.orderId,
                    onResolveParcel: () => _resolveParcel(order),
                    onShip: () => _ship(order),
                    onCancelPaid: () => _cancelPaid(order),
                    onReceive: () => _receive(order),
                    onInspect: () => _inspect(order),
                    onDeliver: () => _deliver(order),
                    onDecide: (approve) => _decide(order, approve),
                    onRefundStripe: () => _refundStripe(order),
                    onRefundManual: () => _refundManual(order),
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

class _AdminOrderCard extends StatelessWidget {
  final bool requestOnly;
  final bool showDetails;
  final MarketplaceStore store;
  const _AdminOrderCard({
    required this.store,
    required this.requestOnly,
    required this.showDetails,
    required this.order,
    required this.busy,
    required this.onShip,
    required this.onResolveParcel,
    required this.onCancelPaid,
    required this.onReceive,
    required this.onInspect,
    required this.onDeliver,
    required this.onDecide,
    required this.onRefundStripe,
    required this.onRefundManual,
  });

  final MarketplaceOrder order;
  final bool busy;
  final VoidCallback onShip, onResolveParcel;
  final VoidCallback onCancelPaid;
  final VoidCallback onReceive;
  final VoidCallback onInspect;
  final VoidCallback onDeliver;
  final ValueChanged<bool> onDecide;
  final VoidCallback onRefundStripe;
  final VoidCallback onRefundManual;

  @override
  Widget build(BuildContext context) {
    final request = order.returnRequest;
    final cancelPending = request != null && request.isCancel && request.isOpen;
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Order ${orderRef(order.orderId)}',
                  style: const TextStyle(fontWeight: FontWeight.w900),
                ),
              ),
              OrderStatusBadge(order.status),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${formatMalaysiaDayTime(order.createdAt)} · '
            '${order.paymentStatus == null
                ? 'Unknown payment'
                : order.paymentStatus == 'paid'
                ? 'Paid'
                : order.paymentStatus == 'refunded'
                ? 'Refunded'
                : order.paymentStatus!}',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          const Divider(height: 22),
          LayoutBuilder(
            builder: (context, constraints) {
              final delivery = _OrderInfoBlock(
                icon: Icons.location_on_outlined,
                title: 'Deliver to',
                children: [
                  if (order.recipient case final recipient?) ...[
                    Text(
                      recipient.name,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    SelectableText(recipient.phone),
                  ],
                  Text(order.deliveryAddress),
                  if (order.recipient case final recipient?
                      when !order.deliveryAddress.contains(recipient.postcode))
                    Text(recipient.postcode),
                ],
              );
              final shipment = _OrderInfoBlock(
                icon: Icons.local_shipping_outlined,
                title: 'Outbound shipment',
                children: [
                  if (order.courierName != null) ...[
                    Text(
                      order.courierName!,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    SelectableText(
                      order.trackingNo ?? 'Tracking pending',
                      key: ValueKey('tracking-${order.orderId}'),
                    ),
                  ] else if (order.completedAt != null ||
                      order.shippedAt != null)
                    const Text('Carrier details not recorded')
                  else if (order.status == 'refunded' ||
                      order.status == 'cancelled')
                    const Text('No shipment recorded')
                  else
                    const Text('Awaiting shipment'),
                  if (order.parcelIssueOpen) ...[
                    const Text('Parcel not received · Investigation requested'),
                    if (store is ParcelIssueStore)
                      OutlinedButton.icon(
                        onPressed: busy ? null : onResolveParcel,
                        icon: const Icon(Icons.local_shipping_outlined),
                        label: const Text('Review delivery issue'),
                      ),
                  ],
                  if (order.parcelResolution case final String note)
                    Text('Delivery investigation · $note'),
                  if (order.autoReceivedAt case final time?)
                    Text(
                      'Automatically confirmed · ${formatMalaysiaDayTime(time)}',
                    ),
                  if (order.customerReceivedAt case final time?)
                    Text(
                      'Customer confirmed receipt · ${formatMalaysiaDayTime(time)}',
                    ),
                ],
              );
              if (constraints.maxWidth < 580) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [delivery, const SizedBox(height: 8), shipment],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: delivery),
                  const SizedBox(width: 12),
                  Expanded(child: shipment),
                ],
              );
            },
          ),
          if (order.readyToShip || order.status == 'shipped')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                order.readyToShip
                    ? 'Awaiting dispatch · ${DateTime.now().difference(order.createdAt).inDays.clamp(0, 9999)} days'
                    : 'In transit since ${formatMalaysiaDayTime(order.shippedAt ?? order.createdAt)}',
                style: TextStyle(color: context.colors.muted),
              ),
            ),
          const SizedBox(height: 8),
          PlainExpansion(
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 10),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              initiallyExpanded: showDetails,
              title: Text('Purchase details · ${formatRm(order.totalAmount)}'),
              children: [
                for (final item in order.items)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${item.productName} × ${item.quantity} · ${formatRm(item.subtotal)}',
                    ),
                  ),
                const Divider(),
                InfoRow(
                  label: 'Product subtotal',
                  value: formatRm(
                    order.subtotalCents == null
                        ? order.totalAmount + order.discountCents / 100
                        : order.subtotalCents! / 100,
                  ),
                ),
                InfoRow(
                  label: 'Voucher discount',
                  value: formatRm(order.discountCents / 100),
                ),
                InfoRow(
                  label: 'Amount paid',
                  value:
                      order.paymentStatus == 'paid' ||
                          order.paymentStatus == 'refunded'
                      ? formatRm(order.payment!.amount)
                      : 'Payment unconfirmed',
                ),
                if (order.refundedAmount case final amount?) ...[
                  InfoRow(label: 'Refunded', value: formatRm(amount)),
                  InfoRow(label: 'Net paid', value: formatRm(order.netPaid)),
                  if (order.discountCents > 0)
                    InfoRow(
                      label: 'Voucher after refund',
                      value: switch (order.refundVoucherOutcome) {
                        'restored' => 'Returned to My vouchers at refund',
                        'expired' => 'Expired before refund',
                        _ => 'Outcome not recorded',
                      },
                    ),
                ],
                if (order.transactionRef != null)
                  SelectableText('Stripe: ${order.transactionRef}'),
              ],
            ),
          ),
          if (request != null) ...[
            const SizedBox(height: 12),
            _RequestPanel(
              store: store,
              order: order,
              request: request,
              busy: busy,
              onDecide: onDecide,
              onReceive: onReceive,
              onInspect: onInspect,
              onRefundStripe: onRefundStripe,
              onRefundManual: onRefundManual,
            ),
          ],
          if (!requestOnly &&
              (order.status == 'processing' || order.status == 'shipped')) ...[
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  style: _compact,
                  key: ValueKey('advance-${order.orderId}'),
                  onPressed: busy || !order.isPaid || (request?.isOpen ?? false)
                      ? null
                      : order.status == 'processing'
                      ? onShip
                      : onDeliver,
                  icon: Icon(
                    order.status == 'processing'
                        ? AppIcons.truck
                        : AppIcons.taskDone,
                  ),
                  label: Text(
                    order.status == 'processing'
                        ? 'Ship order'
                        : 'Confirm delivery',
                  ),
                ),
                if (order.status == 'shipped' &&
                    order.isPaid &&
                    !(request?.isOpen ?? false))
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 46),
                    ),
                    onPressed: busy ? null : onShip,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Correct tracking'),
                  ),
                if (order.readyToShip)
                  TextButton.icon(
                    key: ValueKey('cancel-paid-${order.orderId}'),
                    onPressed: busy ? null : onCancelPaid,
                    icon: const Icon(AppIcons.undo),
                    label: const Text('Cancel and refund'),
                  ),
              ],
            ),
            if (cancelPending)
              Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Decide the cancellation request before shipping.',
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// The theme's buttons fill the width; request actions sit side by side.
final _compact = FilledButton.styleFrom(minimumSize: const Size(0, 46));

class _OrderInfoBlock extends StatelessWidget {
  const _OrderInfoBlock({
    required this.icon,
    required this.title,
    required this.children,
  });
  final IconData icon;
  final String title;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: context.colors.lineSoft.withValues(alpha: .45),
      borderRadius: BorderRadius.circular(AppRadii.md),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: context.colors.greenDeep),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.labelLarge?.copyWith(color: context.colors.muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );
}

class _RequestPanel extends StatelessWidget {
  final MarketplaceStore store;
  const _RequestPanel({
    required this.store,
    required this.order,
    required this.request,
    required this.busy,
    required this.onDecide,
    required this.onReceive,
    required this.onInspect,
    required this.onRefundStripe,
    required this.onRefundManual,
  });

  final MarketplaceOrder order;
  final ReturnRequest request;
  final bool busy;
  final ValueChanged<bool> onDecide;
  final VoidCallback onReceive;
  final VoidCallback onInspect;
  final VoidCallback onRefundStripe;
  final VoidCallback onRefundManual;

  @override
  Widget build(BuildContext context) {
    final color = switch (request.status) {
      'requested' => AppColors.amber,
      'approved' => AppColors.blue,
      'rejected' || 'withdrawn' => context.colors.muted,
      _ => AppColors.red,
    };
    return Container(
      key: ValueKey('request-${request.returnId}'),
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadii.md),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    AppIcons.undo,
                    color: context.colors.tone(color),
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${request.typeLabel} request · ${request.reasonLabel}',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
              StatusBadge(request.statusLabel, color: color),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'Customer note',
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: context.colors.muted),
          ),
          const SizedBox(height: 2),
          SelectableText(request.details),
          const SizedBox(height: 6),
          Text(
            'Requested ${formatMalaysiaDayTime(request.requestedAt)}'
            '${request.adminNote == null ? '' : ' · Note: ${request.adminNote}'}',
            style: TextStyle(color: context.colors.muted, fontSize: 12),
          ),
          if (request.status == 'refunded') ...[
            const SizedBox(height: 4),
            Text(
              '${formatRm(request.refundAmount ?? 0)} refunded · '
              'ref ${request.refundRef}'
              '${request.refundedAt == null ? '' : ' · ${formatMalaysiaDayTime(request.refundedAt!)}'}',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ],
          if (request.refundState != 'none') ...[
            const SizedBox(height: 4),
            Text(
              'Stripe refund: ${request.refundState}${request.stripeRefundId == null ? '' : ' · ${request.stripeRefundId}'}',
            ),
          ],
          if (request.refundError != null) ...[
            const SizedBox(height: 4),
            Text(
              request.refundError!,
              style: TextStyle(color: context.colors.red),
            ),
          ],
          if (!request.isCancel &&
              {'approved', 'refunded'}.contains(request.status)) ...[
            ReturnParcelDetails(request: request, store: () => store),
            if (request.status == 'refunded' && request.receivedAt == null) ...[
              const SizedBox(height: 6),
              const Text('Return: awaiting physical receipt'),
            ],
            if (request.needsInstructions) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                onPressed: busy ? null : () => onDecide(true),
                child: Text(
                  request.postingExpired
                      ? 'Renew posting deadline'
                      : 'Send return instructions',
                ),
              ),
            ],
            if (request.receivedAt == null) ...[
              SizedBox(height: request.needsInstructions ? 10 : 14),
              OutlinedButton(
                key: ValueKey('receive-${request.returnId}'),
                onPressed:
                    busy ||
                        (request.status != 'refunded' &&
                            request.refundStartedAt == null &&
                            request.returnSentAt == null)
                    ? null
                    : onReceive,
                child: const Text('Record all devices received'),
              ),
            ] else if (request.inspectionPassed != true ||
                (request.status != 'refunded' &&
                    request.refundStartedAt == null)) ...[
              const SizedBox(height: 14),
              OutlinedButton(
                key: ValueKey('inspect-${request.returnId}'),
                onPressed: busy ? null : onInspect,
                child: const Text('Check returned devices'),
              ),
            ],
          ],
          if (request.status == 'requested') ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: ValueKey('approve-${request.returnId}'),
                  style: _compact,
                  onPressed: busy ? null : () => onDecide(true),
                  icon: const Icon(AppIcons.check),
                  label: const Text('Approve'),
                ),
                OutlinedButton.icon(
                  key: ValueKey('reject-${request.returnId}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                  ),
                  onPressed: busy ? null : () => onDecide(false),
                  icon: const Icon(AppIcons.close),
                  label: const Text('Decline'),
                ),
              ],
            ),
          ],
          if (request.readyForRefund) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  key: ValueKey('refund-${request.returnId}'),
                  style: _compact,
                  onPressed: busy ? null : onRefundStripe,
                  icon: const Icon(AppIcons.wallet),
                  label: Text(
                    'Refund ${formatRm(order.payment?.amount ?? order.totalAmount)}',
                  ),
                ),
                OutlinedButton(
                  key: ValueKey('manual-refund-${request.returnId}'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 46),
                  ),
                  onPressed: busy ? null : onRefundManual,
                  child: const Text('Record Stripe Dashboard refund'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DecisionDialog extends StatefulWidget {
  const _DecisionDialog({required this.request, required this.approve});

  final ReturnRequest request;
  final bool approve;

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final note = _note.text.trim();
    if (!widget.approve && (note.length < 5 || note.length > 500)) {
      setState(() => _error = 'Give the customer a reason (5-500 characters).');
      return;
    }
    Navigator.pop(context, note);
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text(
      widget.approve
          ? 'Approve ${widget.request.typeLabel.toLowerCase()}?'
          : 'Decline ${widget.request.typeLabel.toLowerCase()}?',
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.approve
              ? widget.request.isCancel
                    ? 'The order will not ship. Refund the payment next.'
                    : 'Arrange collection of the device, then refund the payment.'
              : 'The customer sees your reason in their notifications.',
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('decision-note'),
          controller: _note,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: widget.approve ? 'Note (optional)' : 'Reason',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-decision'),
        style: widget.approve
            ? null
            : FilledButton.styleFrom(
                backgroundColor: context.colors.red,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
        onPressed: _save,
        child: Text(widget.approve ? 'Approve' : 'Decline'),
      ),
    ],
  );
}

class _ManualRefundDialog extends StatefulWidget {
  const _ManualRefundDialog();

  @override
  State<_ManualRefundDialog> createState() => _ManualRefundDialogState();
}

class _ManualRefundDialogState extends State<_ManualRefundDialog> {
  final _reference = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  void _save() {
    final reference = _reference.text.trim();
    if (reference.length < 4 || reference.length > 100) {
      setState(() => _error = 'Enter the refund reference (4-100 characters).');
      return;
    }
    Navigator.pop(context, reference);
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: const Text('Record a Stripe Dashboard refund'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Use this only after refunding the full payment in the Stripe '
          'Dashboard. Paste the refund ID (starts with re_).',
        ),
        const SizedBox(height: 10),
        TextField(
          key: const Key('manual-refund-ref'),
          controller: _reference,
          decoration: InputDecoration(
            labelText: 'Refund reference',
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-manual-refund'),
        onPressed: _save,
        child: const Text('Record refund'),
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
        Icon(AppIcons.offline, color: context.colors.amber),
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
        style: TextStyle(color: context.colors.muted),
      ),
    ),
  );
}

class _MarketplaceNoteDialog extends StatefulWidget {
  const _MarketplaceNoteDialog({
    required this.title,
    required this.prompt,
    required this.confirmLabel,
    this.inspection = false,
  });
  final String title;
  final String prompt;
  final String confirmLabel;
  final bool inspection;
  @override
  State<_MarketplaceNoteDialog> createState() => _MarketplaceNoteDialogState();
}

class _MarketplaceNoteDialogState extends State<_MarketplaceNoteDialog> {
  final _note = TextEditingController();
  bool _passed = false;
  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    title: Text(widget.title),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.prompt),
            const SizedBox(height: 12),
            TextField(
              key: const Key('marketplace-action-note'),
              controller: _note,
              minLines: 3,
              maxLines: 5,
              maxLength: widget.inspection ? 1000 : 500,
              decoration: const InputDecoration(
                labelText: 'Reason / findings (at least 10 characters)',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (widget.inspection)
              SwitchListTile(
                key: const Key('marketplace-inspection-pass'),
                title: const Text('All devices passed inspection'),
                value: _passed,
                onChanged: (v) => setState(() => _passed = v),
              ),
          ],
        ),
      ),
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-marketplace-action'),
        onPressed: _note.text.trim().length < 10
            ? null
            : () => Navigator.pop(context, (_note.text.trim(), _passed)),
        child: Text(widget.confirmLabel),
      ),
    ],
  );
}

class _InstructionsDialog extends StatefulWidget {
  const _InstructionsDialog({required this.request});
  final ReturnRequest request;
  @override
  State<_InstructionsDialog> createState() => _InstructionsDialogState();
}

class _InstructionsDialogState extends State<_InstructionsDialog> {
  late final address = TextEditingController(
    text: widget.request.returnAddress,
  );
  late final note = TextEditingController(text: widget.request.adminNote);
  String? error;
  @override
  void dispose() {
    address.dispose();
    note.dispose();
    super.dispose();
  }

  void save() {
    if (address.text.trim().length < 10) {
      setState(() => error = 'Enter a complete return address.');
      return;
    }
    Navigator.pop(context, (address.text.trim(), note.text.trim()));
  }

  @override
  Widget build(BuildContext context) => EcoDialog(
    form: true,
    scrollable: true,
    title: Text(
      widget.request.status == 'requested'
          ? 'Approve return'
          : 'Return instructions',
    ),
    cancelAction: TextButton(
      onPressed: () => Navigator.pop(context),
      child: const Text('Cancel'),
    ),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('The customer has seven days from now to post the devices.'),
        const SizedBox(height: 16),
        TextField(
          key: const Key('return-destination'),
          controller: address,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: 'Return recipient and full address',
            errorText: error,
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const Key('decision-note'),
          controller: note,
          maxLength: 500,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(
            labelText: 'Packing instructions (optional)',
          ),
        ),
      ],
    ),
    actions: [
      FilledButton(
        key: const Key('confirm-decision'),
        onPressed: save,
        child: Text(
          widget.request.status == 'requested'
              ? 'Approve & send instructions'
              : 'Send instructions',
        ),
      ),
    ],
  );
}
