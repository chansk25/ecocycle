import 'package:ecocycle/src/data/marketplace_demo_data.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> showMarket(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: const Scaffold(body: MarketplacePage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapMarket(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    180,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test('Every example retains Project 1 marketplace_product fields', () {
    expect(MarketplaceDemoData.products, hasLength(4));
    for (final product in MarketplaceDemoData.products) {
      expect(product.productId, isNotEmpty);
      expect(product.itemId, isNotEmpty);
      expect(product.refurbishmentId, isNotEmpty);
      expect(product.productName, isNotEmpty);
      expect(product.price, greaterThan(0));
      expect(product.productStatus, isNotEmpty);
      expect(product.stockQuantity, greaterThanOrEqualTo(0));
      expect(product.productId, startsWith('demo-'));
    }
  });

  testWidgets('Search and category filters narrow example catalog', (
    tester,
  ) async {
    await showMarket(tester);
    expect(find.text('4 example devices'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('market-search')), 'galaxy');
    await tester.pumpAndSettle();
    expect(find.text('2 example devices'), findsOneWidget);
    await tester.ensureVisible(find.text('Tablet'));
    await tester.tap(find.text('Tablet'));
    await tester.pumpAndSettle();
    expect(find.text('1 example device'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('market-search')),
      'not a model',
    );
    await tester.pumpAndSettle();
    expect(find.text('No matching example devices.'), findsOneWidget);
    await tapMarket(tester, find.text('Clear filters'));
    expect(find.text('4 example devices'), findsOneWidget);
  });

  testWidgets('Product detail and demo cart enforce example stock', (
    tester,
  ) async {
    await showMarket(tester);
    await tapMarket(
      tester,
      find.byKey(const Key('market-product-demo-product-01')),
    );
    expect(find.text('Product detail'), findsOneWidget);
    expect(
      find.text('Illustrative image for this example listing'),
      findsOneWidget,
    );
    await tapMarket(tester, find.byKey(const Key('market-add-cart')));
    await tester.scrollUntilVisible(
      find.byKey(const Key('market-open-cart')),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('market-open-cart')));
    await tester.pumpAndSettle();
    expect(find.text('Demo cart'), findsOneWidget);
    expect(find.text('RM 1199'), findsWidgets);
    await tapMarket(
      tester,
      find.byKey(const Key('cart-increase-demo-product-01')),
    );
    expect(find.text('RM 2398'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const Key('cart-increase-demo-product-01')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Checkout unavailable'),
          )
          .onPressed,
      isNull,
    );
    await tapMarket(
      tester,
      find.byKey(const Key('cart-decrease-demo-product-01')),
    );
    expect(find.text('RM 1199'), findsWidgets);
  });

  testWidgets('Sold-out example cannot be added to cart', (tester) async {
    await showMarket(tester);
    await tapMarket(
      tester,
      find.byKey(const Key('market-product-demo-product-04')),
    );
    await tester.scrollUntilVisible(
      find.byKey(const Key('market-add-cart')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Sold out'), findsWidgets);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('market-add-cart')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('System back returns from detail to catalog', (tester) async {
    await showMarket(tester);
    await tapMarket(
      tester,
      find.byKey(const Key('market-product-demo-product-01')),
    );
    expect(find.text('Product detail'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Refurbished Market'), findsOneWidget);
  });

  testWidgets('Home product preview opens its matching detail', (tester) async {
    await showMarket(tester);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const Scaffold(
          body: MarketplacePage(
            requestedProductId: 'demo-product-02',
            requestVersion: 1,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Product detail'), findsOneWidget);
    expect(find.text('Samsung Galaxy S22 128GB'), findsOneWidget);
  });

  testWidgets('Marketplace fits a narrow screen with larger text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.2)),
        child: MaterialApp(
          theme: AppTheme.light,
          home: const Scaffold(body: MarketplacePage()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
