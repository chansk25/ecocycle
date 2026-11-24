import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
// Test the plugin boundary without opening a native file dialog.
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/admin/marketplace_admin_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/marketplace_product_image.dart';
import 'marketplace_admin_test.dart' as fixtures;

const photoListing = MarketplaceProduct(
  productId: 'product-photo',
  itemId: 'item-2',
  refurbishmentId: 'refurb-2',
  productName: '[DEMO] Xiaomi Pad 6 128GB',
  price: 699,
  productStatus: 'available',
  stockQuantity: 1,
  category: 'Tablet',
  brand: 'Xiaomi',
  grade: 'B',
  capacity: '128GB',
  warrantyMonths: 1,
  batteryHealth: 88,
  diagnostics: 'Display, charging and sound checked.',
  imageAsset: 'assets/marketplace/tablet_graphite.png',
);

class PhotoStore extends fixtures.FakeAdminMarketStore {
  int uploads = 0;
  Map<String, Object?>? updated;
  @override
  Future<String> uploadPhoto(Uint8List bytes) async {
    uploads++;
    return 'admin/photo-$uploads.jpg';
  }

  @override
  Future<void> updateProduct({
    required MarketplaceProduct product,
    required String name,
    required double price,
    required String diagnostics,
    required int warrantyMonths,
    required String grade,
    required int? batteryHealth,
    required bool archived,
    String? imagePath,
    List<String>? extraImagePaths,
    List<String>? expectedExtraImagePaths,
  }) async => updated = {
    'name': name,
    'price': price,
    'image': imagePath,
    'gallery': extraImagePaths,
  };
}

class _Picker extends ImagePickerPlatform {
  XFile? next;
  List<XFile> multiple = [];
  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => multiple;
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => next;
}

Future<void> _open(
  WidgetTester tester,
  PhotoStore store, {
  bool relist = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1100, 1100);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(body: AdminMarketplacePage(store: store)),
    ),
  );
  await tester.pumpAndSettle();
  if (relist) {
    await tester.tap(find.text('Ready to refurbish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('List'));
  } else {
    await tester.tap(find.byTooltip('Edit listing'));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Multi-select previews each photo, removes one and saves the remaining gallery in order',
    (tester) async {
      final previous = ImagePickerPlatform.instance;
      final picker = _Picker();
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = previous);
      final store = PhotoStore()..listings = [photoListing];
      await _open(tester, store);
      final bytes = Uint8List.fromList(
        img.encodePng(img.Image(width: 8, height: 8)),
      );
      picker.multiple = List.generate(
        3,
        (_) => XFile.fromData(bytes, mimeType: 'image/png'),
      );
      await tester.runAsync(() async {
        final button = tester.widget<TextButton>(
          find.byKey(const Key('listing-add-photos')),
        );
        await (button.onPressed! as Future<void> Function())();
      });
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove additional photo 3'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove additional photo 2'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Remove additional photo 3'), findsNothing);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.updated?['gallery'], [
        'admin/photo-1.jpg',
        'admin/photo-2.jpg',
      ]);
      expect(store.uploads, 2);
    },
  );

  testWidgets(
    'Editing an asset-only example shows, enlarges and preserves its photo',
    (tester) async {
      final store = PhotoStore()..listings = [photoListing];
      await _open(tester, store);
      final preview = find.descendant(
        of: find.byKey(const Key('listing-photo-preview')),
        matching: find.byType(MarketplaceProductImage),
      );
      expect(preview, findsOneWidget);
      expect(
        tester.widget<MarketplaceProductImage>(preview).product.imageAsset,
        photoListing.imageAsset,
      );
      expect(
        tester.widget<MarketplaceProductImage>(preview).fit,
        BoxFit.contain,
      );
      expect(find.text('Replace photo'), findsOneWidget);
      await tester.tap(find.byTooltip('View product photo'));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Resale price (RM)'),
        '725',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.updated?['price'], 725);
      expect(store.updated?['image'], isNull);
      expect(store.uploads, 0);
    },
  );

  testWidgets(
    'Relisting an existing example keeps the original asset without requiring another upload',
    (tester) async {
      final store = PhotoStore()
        ..draft = const MarketplaceListingDraft(
          product: photoListing,
          conditionAfter: 'Good restored condition',
          repairNote: 'Cleaned and fully inspected',
          refurbishmentCost: 20,
        );
      await _open(tester, store, relist: true);
      expect(find.text('Current product photo'), findsOneWidget);
      expect(find.text('Replace photo'), findsOneWidget);
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(store.published?['image'], isNull);
      expect(store.published?['name'], photoListing.productName);
      expect(store.uploads, 0);
    },
  );

  testWidgets(
    'Cancelling or failing image selection preserves the preview; undo keeps the original',
    (tester) async {
      final originalPicker = ImagePickerPlatform.instance;
      final picker = _Picker();
      ImagePickerPlatform.instance = picker;
      addTearDown(() => ImagePickerPlatform.instance = originalPicker);
      final store = PhotoStore()..listings = [photoListing];
      await _open(tester, store);
      picker.next = XFile.fromData(
        Uint8List.fromList(img.encodePng(img.Image(width: 8, height: 8))),
        mimeType: 'image/png',
      );
      await tester.runAsync(() async {
        await tester.tap(find.text('Replace photo'));
      });
      await tester.pumpAndSettle();
      expect(find.text('New photo preview'), findsOneWidget);
      picker.next = null;
      await tester.tap(find.text('Replace photo'));
      await tester.pumpAndSettle();
      expect(find.text('New photo preview'), findsOneWidget);
      picker.next = XFile.fromData(Uint8List.fromList([0, 1, 2]));
      await tester.runAsync(() async {
        await tester.tap(find.text('Replace photo'));
      });
      await tester.pumpAndSettle();
      expect(find.text('New photo preview'), findsOneWidget);
      expect(
        find.text('Could not open this photo. Choose a valid image.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Keep current photo'));
      await tester.pumpAndSettle();
      expect(find.text('Current product photo'), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.uploads, 0);
    },
  );

  testWidgets(
    'A first listing explicitly shows that no product photo exists yet',
    (tester) async {
      await _open(tester, PhotoStore(), relist: true);
      expect(find.text('No product photo yet'), findsOneWidget);
      expect(find.text('Add product photo'), findsOneWidget);
      expect(find.byTooltip('View product photo'), findsNothing);
    },
  );
}
