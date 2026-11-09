import 'package:flutter/material.dart';

import '../models/marketplace_order.dart';
import '../theme/app_theme.dart';
import 'marketplace_product_image.dart';

class OrderItemThumbnail extends StatelessWidget {
  const OrderItemThumbnail({super.key, required this.item, this.size = 76});

  final MarketplaceOrderItem item;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: '${item.productName} photo',
    child: Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.colors.greenSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.colors.lineSoft),
      ),
      child: MarketplaceImage(
        imageUrl: item.imageUrl,
        imageAsset: item.imageAsset,
        category: item.category,
        height: size,
        fit: BoxFit.contain,
      ),
    ),
  );
}
