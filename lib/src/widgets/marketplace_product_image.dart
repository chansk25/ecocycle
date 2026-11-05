import 'package:flutter/material.dart';

import '../models/marketplace_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';

class MarketplaceProductImage extends StatelessWidget {
  const MarketplaceProductImage({
    super.key,
    required this.product,
    this.height,
    this.fit = BoxFit.cover,
  });

  final MarketplaceProduct product;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) => MarketplaceImage(
    imageUrl: product.imageUrl,
    imageAsset: product.imageAsset,
    category: product.category,
    height: height,
    fit: fit,
  );
}

/// Shared rendering for current listings and purchased order items.
class MarketplaceImage extends StatelessWidget {
  const MarketplaceImage({
    super.key,
    this.imageUrl,
    this.imageAsset = '',
    this.category = 'Smartphone',
    this.height,
    this.fit = BoxFit.cover,
  });

  final String? imageUrl;
  final String imageAsset;
  final String category;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      height: height,
      color: context.colors.greenSoft,
      alignment: Alignment.center,
      child: Icon(
        category == 'Tablet' ? AppIcons.tablet : AppIcons.mobileSolid,
        color: context.colors.green,
        size: 48,
      ),
    );
    Widget assetOrPlaceholder() => imageAsset.isNotEmpty
        ? Image.asset(
            imageAsset,
            height: height,
            fit: fit,
            errorBuilder: (_, _, _) => placeholder,
          )
        : placeholder;
    if (imageUrl case final String url when url.isNotEmpty) {
      return Image.network(
        url,
        height: height,
        fit: fit,
        errorBuilder: (_, _, _) => assetOrPlaceholder(),
      );
    }
    return assetOrPlaceholder();
  }
}
