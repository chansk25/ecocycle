import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:ecocycle/src/screens/customer/profile_edit_screens.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'profile_page_test.dart'
    show MemoryAccountStore, EmptyMarketplaceStore, record;
import 'marketplace_page_test.dart' show FakeMarketplaceStore;
import 'support/fake_auth_service.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> _systemBack(WidgetTester tester) async {
  // handlePopRoute/maybePop are asynchronous. Start dispatch, then let the
  // test binding flush microtasks and frames before awaiting it; awaiting first
  // can deadlock this fake-async test even though the app's route is poppable.
  var completed = false;
  bool? handled;
  final back = tester.binding.handlePopRoute().then((value) {
    handled = value;
    completed = true;
  });
  await tester.pump();
  await _settle(tester);
  expect(
    completed,
    isTrue,
    reason: 'System Back must finish without waiting indefinitely.',
  );
  expect(handled, isTrue, reason: 'The app must handle Back without exiting.');
  await back;
}

Future<FakeAuthService> _openService(
  WidgetTester tester, {
  MarketplaceStore? market,
}) async {
  final auth = FakeAuthService();
  auth.profile = auth.makeProfile();
  await tester.pumpWidget(
    AuthScope(
      service: auth,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CustomerShell(
                      subsystem: Subsystem.homeCollection,
                      accountStore: MemoryAccountStore(record('user', 'Alice')),
                      marketplaceStore: market ?? EmptyMarketplaceStore(),
                    ),
                  ),
                );
              },
              child: const Text('Service selector'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Service selector'));
  await _settle(tester);
  return auth;
}

void main() {
  testWidgets(
    'Selector remains below service home and Back keeps the session',
    (tester) async {
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await _settle(tester);
      await tester.tap(find.text('Valuable E-Waste'));
      await _settle(tester);
      expect(find.byType(CustomerShell), findsOneWidget);
      await tester.tap(find.byTooltip('Choose service'));
      await _settle(tester);
      expect(find.text('Choose your service'), findsOneWidget);
      expect(auth.profile, isNotNull);
      expect(auth.signOutCount, 0);
      expect(find.text('Welcome back'), findsNothing);
      await tester.tap(find.text('Valuable E-Waste'));
      await _settle(tester);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.text('Choose your service'), findsOneWidget);
      expect(auth.signOutCount, 0);
    },
  );

  testWidgets(
    'Profile detail and profile tab go back internally before service selector',
    (tester) async {
      final auth = await _openService(tester, market: FakeMarketplaceStore());
      await tester.tap(find.text('Me'));
      await _settle(tester);
      await tester.tap(find.byKey(const Key('profile-orders')));
      await _settle(tester);
      expect(find.byType(MyOrdersPage), findsOneWidget);
      await _systemBack(tester);
      expect(find.byType(MyOrdersPage), findsNothing);
      expect(find.text('My account'), findsOneWidget);
      // The new shortcuts push personal details down; scroll the edit action
      // away from the bottom navigation before tapping it.
      await Scrollable.ensureVisible(
        tester.element(find.text('Edit').first),
        alignment: 0.4,
      );
      await _settle(tester);
      await tester.tap(find.text('Edit').first);
      await _settle(tester);
      expect(find.byType(EditPersonalDetailsScreen), findsOneWidget);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.byType(EditPersonalDetailsScreen), findsNothing);
      expect(find.text('Personal details'), findsOneWidget);
      expect(find.byTooltip('Choose service'), findsNothing);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.byTooltip('Choose service'), findsOneWidget);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.text('Service selector'), findsOneWidget);
      expect(auth.profile, isNotNull);
      expect(auth.signOutCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Market detail, cart, orders and nested route consume Back before home and selector',
    (tester) async {
      final auth = await _openService(tester, market: FakeMarketplaceStore());
      final session = auth.profile;
      await tester.tap(find.text('Market'));
      await _settle(tester);
      for (final (key, title) in [
        ('market-product-p1', 'Product detail'),
        ('market-open-cart', 'Cart'),
        ('market-orders', 'My orders'),
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await _settle(tester);
        await tester.tap(find.byKey(Key(key)));
        await _settle(tester);
        expect(find.text(title), findsOneWidget);
        await _systemBack(tester);
        expect(find.byKey(const ValueKey('market-catalog')), findsOneWidget);
        expect(find.byTooltip('Choose service'), findsNothing);
        expect(auth.profile, same(session));
      }

      // Pushed routes inside the market navigator also return to the catalog,
      // without popping the service shell or exposing the selector/login.
      Navigator.of(tester.element(find.text('Refurbished Market'))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nested market route')),
        ),
      );
      await _settle(tester);
      expect(find.text('Nested market route'), findsOneWidget);
      await _systemBack(tester);
      expect(find.text('Nested market route'), findsNothing);
      expect(find.byKey(const ValueKey('market-catalog')), findsOneWidget);
      expect(find.byTooltip('Choose service'), findsNothing);
      await _systemBack(tester);
      expect(find.byTooltip('Choose service'), findsOneWidget);
      await _systemBack(tester);
      expect(find.text('Service selector'), findsOneWidget);
      expect(find.byType(CustomerShell), findsNothing);
      expect(auth.profile, same(session));
      expect(auth.signOutCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
