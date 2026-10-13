class MarketplaceProduct {
  const MarketplaceProduct({
    required this.productId,
    required this.itemId,
    required this.refurbishmentId,
    required this.productName,
    required this.price,
    required this.productStatus,
    required this.stockQuantity,
    required this.category,
    required this.brand,
    required this.grade,
    required this.capacity,
    required this.warrantyMonths,
    required this.batteryHealth,
    required this.diagnostics,
    required this.imageAsset,
  });

  // Project 1 section 4.2.2 marketplace_product attributes.
  final String productId;
  final String itemId;
  final String refurbishmentId;
  final String productName;
  final double price;
  final String productStatus;
  final int stockQuantity;

  // Presentation-only sample details, not Supabase columns yet.
  final String category;
  final String brand;
  final String grade;
  final String capacity;
  final int warrantyMonths;
  final int batteryHealth;
  final String diagnostics;
  final String imageAsset;

  bool get available => productStatus == 'available' && stockQuantity > 0;
  String get priceLabel => 'RM ${price.toStringAsFixed(0)}';
}
