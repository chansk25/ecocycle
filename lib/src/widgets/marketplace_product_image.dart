import 'package:flutter/material.dart';

import '../models/marketplace_data.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';

class MarketplaceProductImage extends StatelessWidget {
  const MarketplaceProductImage({
    super.key,
    required this.product,
    this.height,
  });

  final MarketplaceProduct product;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final placeholder = Container(
      height: height,
      color: context.colors.greenSoft,
      alignment: Alignment.center,
      child: Icon(
        product.category == 'Tablet' ? AppIcons.tablet : AppIcons.mobileSolid,
        color: context.colors.green,
        size: 48,
      ),
    );
    if (product.imageUrl case final String url when url.isNotEmpty) {
      return Image.network(
        url,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
      );
    }
    if (product.imageAsset.isNotEmpty) {
      return Image.asset(product.imageAsset, height: height, fit: BoxFit.cover);
    }
    return placeholder;
  }
}
