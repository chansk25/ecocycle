import 'service_flow_data.dart';

/// Bundled photos for the three seeded demo listings, including sold orders.
String marketplaceDemoImage(String productId) => switch (productId) {
  'ec0c0000-0000-4000-8000-000000000601' =>
    'assets/marketplace/iphone_15_pro.png',
  'ec0c0000-0000-4000-8000-000000000602' => 'assets/marketplace/phone_blue.png',
  'ec0c0000-0000-4000-8000-000000000603' =>
    'assets/marketplace/tablet_graphite.png',
  _ => '',
};

/// An editor projection of existing listing/refurbishment fields, not a new table.
class MarketplaceListingDraft {
  const MarketplaceListingDraft({
    required this.product,
    required this.conditionAfter,
    required this.repairNote,
    required this.refurbishmentCost,
  });
  final MarketplaceProduct product;
  final String conditionAfter;
  final String repairNote;
  final double refurbishmentCost;
}

/// The refurbishment_record fields a buyer may read on the product page.
class RefurbishmentNotes {
  const RefurbishmentNotes({
    required this.conditionAfter,
    required this.repairNote,
  });
  factory RefurbishmentNotes.fromMap(Map<String, dynamic> row) =>
      RefurbishmentNotes(
        conditionAfter: (row['condition_after'] as String? ?? '').trim(),
        repairNote: (row['repair_note'] as String? ?? '').trim(),
      );
  final String conditionAfter;
  final String repairNote;
  bool get isEmpty => conditionAfter.isEmpty && repairNote.isEmpty;
}

/// What a listed device cost EcoCycle. Admin only.
class ListingCost {
  const ListingCost({required this.refurbishmentCost, this.buybackPrice});
  factory ListingCost.fromMap(Map<String, dynamic> row) => ListingCost(
    buybackPrice: (row['buyback_price'] as num?)?.toDouble(),
    refurbishmentCost: (row['refurbishment_cost'] as num? ?? 0).toDouble(),
  );

  /// Null for a device that did not come through a home collection.
  final double? buybackPrice;
  final double refurbishmentCost;

  /// Resale price less what was paid for the device and spent on it.
  double margin(double price) =>
      price - (buybackPrice ?? 0) - refurbishmentCost;
}

const demoIphoneId = 'ec0c0000-0000-4000-8000-000000000601';
const demoIphoneGallery = [
  'assets/marketplace/iphone15pro_camera.jpg',
  'assets/marketplace/iphone15pro_design.jpg',
];
const maxAdditionalListingPhotos = 5;
String marketplaceGradeLabel(String grade) => switch (grade) {
  'A' => 'Excellent',
  'B' => 'Good',
  'C' => 'Fair',
  'D' => 'Functional',
  _ => grade,
};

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
    this.listedAt,
    this.imageAsset = '',
    this.imageUrl,
    this.imagePath,
    this.extraImagePaths,
    this.extraImageUrls = const {},
    this.returnState = 'none',
  });

  // Project 1 section 4.2.2 marketplace_product attributes.
  final String productId;
  final String itemId;
  final String refurbishmentId;
  final String productName;
  final double price;
  final String productStatus;
  final int stockQuantity;

  /// Null only until `precise_tracking_setup.sql` adds the column.
  final DateTime? listedAt;

  // FYP2 additions: listing presentation and inspection summary.
  final String category;
  final String brand;
  final String grade;
  final String capacity;
  final int warrantyMonths;
  final int batteryHealth;
  final String diagnostics;
  final String imageAsset;
  final String? imageUrl;
  final String? imagePath;
  final List<String>? extraImagePaths;
  final Map<String, String> extraImageUrls;

  List<String> get galleryPaths =>
      extraImagePaths ??
      (productId == demoIphoneId ? demoIphoneGallery : const []);
  bool isReferencePhoto(String path) =>
      productId == demoIphoneId && demoIphoneGallery.contains(path);

  final String returnState;
  String get statusLabel => switch (productStatus) {
    'available' => 'Available',
    'reserved' => 'Reserved',
    'sold' => 'Sold',
    'archived' => 'Archived',
    _ => productStatus,
  };
  String? get returnStateLabel => switch (returnState) {
    'awaiting_receipt' => 'Return: awaiting receipt',
    'awaiting_inspection' => 'Return: inspection required',
    'passed' => 'Return: inspection passed',
    'failed' => 'Return: inspection failed',
    _ => null,
  };
  bool get available => productStatus == 'available' && stockQuantity > 0;
  String get priceLabel => formatRm(price);

  factory MarketplaceProduct.fromMap(
    Map<String, dynamic> row, {
    String? imageUrl,
    String imageAsset = '',
    Map<String, String> extraImageUrls = const {},
  }) => MarketplaceProduct(
    productId: row['product_id'] as String,
    itemId: row['item_id'] as String,
    refurbishmentId: row['refurbishment_id'] as String,
    productName: row['product_name'] as String,
    price: (row['price'] as num).toDouble(),
    productStatus: row['product_status'] as String,
    stockQuantity: (row['stock_quantity'] as num).toInt(),
    category: row['category'] as String,
    brand: row['brand'] as String,
    grade: row['grade'] as String,
    capacity: row['capacity'] as String,
    warrantyMonths: (row['warranty_months'] as num).toInt(),
    batteryHealth: (row['battery_health_pct'] as num?)?.toInt() ?? 0,
    diagnostics: row['diagnostics'] as String,
    listedAt: row['listed_at'] == null
        ? null
        : DateTime.parse(row['listed_at'] as String).toLocal(),
    imageUrl: imageUrl,
    imageAsset: imageAsset,
    imagePath: row['image_path'] as String?,
    extraImagePaths: (row['extra_image_paths'] as List?)?.cast<String>(),
    extraImageUrls: extraImageUrls,
    returnState: row['return_state'] as String? ?? 'none',
  );
}
