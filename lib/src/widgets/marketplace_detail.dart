import 'package:flutter/material.dart';

import '../models/marketplace_data.dart';
import '../models/service_flow_data.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'marketplace_product_image.dart';

class MarketplaceDetail extends StatelessWidget {
  const MarketplaceDetail({
    super.key,
    required this.product,
    required this.header,
    required this.loading,
    required this.failed,
    required this.unavailable,
    required this.inCart,
    required this.priceNotice,
    required this.onRefresh,
    required this.onBack,
    required this.onBuy,
    required this.onCart,
    required this.onAdd,
  });
  final MarketplaceProduct product;
  final Widget header;
  final bool loading, failed, unavailable, inCart;
  final String? priceNotice;
  final RefreshCallback onRefresh;
  final VoidCallback onBack, onBuy, onCart, onAdd;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final theme = Theme.of(context).textTheme;
    final allowed = !loading && !failed && !unavailable;
    final warranty = switch (product.warrantyMonths) {
      0 => 'None',
      1 => '1 month',
      final n => '$n months',
    };
    const demoPhotoNote = 'DEMO representative image; not the actual device.';
    final notes = product.diagnostics.trim();
    final diagnostics =
        marketplaceDemoImage(product.productId).isNotEmpty &&
            notes.endsWith(demoPhotoNote)
        ? notes.substring(0, notes.length - demoPhotoNote.length).trimRight()
        : notes;
    final specs = [
      (Icons.storage_outlined, 'Storage', product.capacity),
      if (product.batteryHealth > 0)
        (
          Icons.battery_charging_full,
          'Battery health',
          '${product.batteryHealth}%',
        ),
      (Icons.verified_user_outlined, 'Warranty', warranty),
    ];
    return Column(
      children: [
        Expanded(
          child: AppPage(
            maxWidth: 600,
            onRefresh: onRefresh,
            children: [
              header,
              const SizedBox(height: 12),
              _Gallery(
                key: ValueKey((
                  product.productId,
                  product.galleryPaths.join('|'),
                )),
                product: product,
              ),
              const SizedBox(height: 18),
              Text(
                product.productName,
                style: theme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: StatusBadge(
                  'Grade ${product.grade} · ${marketplaceGradeLabel(product.grade)}',
                  color: colors.green,
                ),
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth / specs.length >=
                      MediaQuery.textScalerOf(context).scale(96);
                  final width = wide
                      ? (box.maxWidth - 8 * (specs.length - 1)) / specs.length
                      : box.maxWidth;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (icon, label, value) in specs)
                        Container(
                          width: width,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: colors.panel,
                            border: Border.all(color: colors.lineSoft),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(icon, size: 18, color: colors.green),
                              const SizedBox(height: 8),
                              Text(
                                label,
                                style: theme.labelSmall?.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                value,
                                style: theme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 22),
              Text(
                'Condition & inspection',
                style: theme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                diagnostics.isEmpty
                    ? 'Inspection notes have not been recorded.'
                    : diagnostics,
              ),
              const Divider(height: 32),
              Text(
                'Warranty & returns',
                style: theme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                product.warrantyMonths == 0
                    ? 'No additional warranty is listed for this device.'
                    : 'Coverage lasts $warranty.',
              ),
              const SizedBox(height: 6),
              const Text(
                'Request a return in My orders within 7 days of delivery.',
              ),
              if (product.listedAt != null) ...[
                const SizedBox(height: 14),
                Text(
                  'Listed ${formatDay(malaysiaClock(product.listedAt!))}',
                  style: theme.bodySmall?.copyWith(color: colors.muted),
                ),
              ],
            ],
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.panel,
            border: Border(top: BorderSide(color: colors.lineSoft)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (failed)
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Couldn’t refresh this listing.',
                              style: theme.bodySmall,
                            ),
                          ),
                          TextButton(
                            key: const Key('market-detail-retry'),
                            onPressed: loading ? null : onRefresh,
                            child: const Text('Retry'),
                          ),
                        ],
                      )
                    else if (priceNotice != null && !unavailable)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(priceNotice!, style: theme.bodySmall),
                      ),
                    if (unavailable) ...[
                      const Text('This device is no longer available.'),
                      const SizedBox(height: 6),
                      OutlinedButton(
                        onPressed: onBack,
                        child: const Text('Back to market'),
                      ),
                    ] else ...[
                      Text(
                        product.priceLabel,
                        style: theme.titleLarge?.copyWith(
                          color: colors.green,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              key: const Key('market-add-cart'),
                              onPressed: inCart
                                  ? onCart
                                  : (allowed ? onAdd : null),
                              child: Text(inCart ? 'View cart' : 'Add to cart'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              key: const Key('market-buy-now'),
                              onPressed: allowed ? onBuy : null,
                              child: const Text('Buy now'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Gallery extends StatefulWidget {
  const _Gallery({super.key, required this.product});
  final MarketplaceProduct product;
  @override
  State<_Gallery> createState() => _GalleryState();
}

class _GalleryState extends State<_Gallery> {
  final controller = PageController();
  int current = 0;
  MarketplaceProduct get product => widget.product;
  int get count => 1 + product.galleryPaths.length;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  bool reference(int i) => i == 0
      ? (product.imageUrl ?? '').isEmpty &&
            product.imageAsset.isNotEmpty &&
            marketplaceDemoImage(product.productId) == product.imageAsset
      : product.isReferencePhoto(product.galleryPaths[i - 1]);
  Widget photo(int i, {BoxFit fit = BoxFit.contain}) {
    if (i == 0) {
      return MarketplaceImage(
        imageUrl: product.imageUrl,
        imageAsset: (product.imageUrl ?? '').isEmpty ? product.imageAsset : '',
        category: product.category,
        fit: fit,
      );
    }
    final path = product.galleryPaths[i - 1];
    return MarketplaceImage(
      imageUrl: product.extraImageUrls[path],
      imageAsset: product.isReferencePhoto(path) ? path : '',
      category: product.category,
      fit: fit,
    );
  }

  Future<void> zoom() async {
    int index = current;
    await showDialog<void>(
      context: context,
      useSafeArea: true,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setIndex) => Dialog.fullscreen(
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Photo ${index + 1} of $count',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    key: ValueKey(index),
                    maxScale: 4,
                    child: SizedBox.expand(child: photo(index)),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous photo',
                        onPressed: index > 0
                            ? () => setIndex(() => index--)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Expanded(
                        child: Text(
                          reference(index)
                              ? 'Representative photo'
                              : 'Listing photo',
                          textAlign: TextAlign.center,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next photo',
                        onPressed: index < count - 1
                            ? () => setIndex(() => index++)
                            : null,
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mounted && controller.hasClients) controller.jumpToPage(index);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final hasPhoto =
        count > 1 ||
        product.imageAsset.isNotEmpty ||
        (product.imageUrl ?? '').isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: AspectRatio(
            aspectRatio: 1.5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: colors.panel,
                  child: PageView.builder(
                    controller: controller,
                    itemCount: count,
                    onPageChanged: (i) => setState(() => current = i),
                    itemBuilder: (context, i) => Semantics(
                      label: 'Photo ${i + 1} of $count',
                      button: hasPhoto,
                      child: GestureDetector(
                        onTap: hasPhoto ? zoom : null,
                        child: photo(i),
                      ),
                    ),
                  ),
                ),
                if (hasPhoto)
                  Positioned(
                    right: 8,
                    top: 8,
                    child: IconButton.filledTonal(
                      tooltip: 'Enlarge photo',
                      onPressed: zoom,
                      icon: const Icon(Icons.zoom_out_map, size: 19),
                    ),
                  ),
                if (hasPhoto)
                  Positioned(
                    bottom: 8,
                    right: 10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        child: Text(
                          '${current + 1} / $count',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (count > 1) ...[
          const SizedBox(height: 8),
          SizedBox(
            height: 48,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: count,
              separatorBuilder: (_, _) => const SizedBox(width: 6),
              itemBuilder: (context, i) => Semantics(
                selected: current == i,
                button: true,
                label: 'Show photo ${i + 1}',
                child: InkWell(
                  key: ValueKey('market-thumbnail-$i'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => controller.jumpToPage(i),
                  child: Container(
                    width: 58,
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: colors.panel,
                      border: Border.all(
                        color: current == i ? colors.green : colors.lineSoft,
                        width: 2,
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: photo(i, fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        if (reference(current))
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              'Representative photo · demo device',
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ),
      ],
    );
  }
}
