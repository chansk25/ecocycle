import 'dart:typed_data';

import 'package:ecocycle/src/app_routes.dart';
import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/marketplace_data.dart';
import 'package:ecocycle/src/screens/auth/auth_navigation.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'support/fake_auth_service.dart';

class EmptyMarketplaceStore implements MarketplaceStore {
  @override
  Future<List<MarketplaceProduct>> loadProducts({bool admin = false}) async =>
      [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryAccountStore implements AccountStore {
  MemoryAccountStore(this.details);

  AccountDetails details;
  int addressWrites = 0;

  @override
  Future<AccountDetails> load() async => details;

  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async {
    final user = details.user;
    details = AccountDetails(
      user: UserAccountData(
        userId: user.userId,
        fullName: fullName.trim(),
        email: user.email,
        phoneNo: phoneNo?.trim().isEmpty == true ? null : phoneNo?.trim(),
        address: user.address,
        userType: user.userType,
        status: user.status,
        createdAt: user.createdAt,
        rewardPoints: user.rewardPoints,
      ),
      customer: details.customer,
    );
    return details;
  }

  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async {
    addressWrites++;
    return details;
  }

  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async => details;

  @override
  Future<AccountDetails> removeAvatar() async => details;

  int deleteCount = 0;
  Object? deleteError;

  @override
  Future<bool> deleteAccount() async {
    deleteCount++;
    if (deleteError != null) throw deleteError!;
    return true;
  }
}

AccountDetails record(String id, String name) => AccountDetails(
  user: UserAccountData(
    userId: id,
    fullName: name,
    email: '$id@example.com',
    phoneNo: null,
    address: null,
    userType: 'customer',
    status: 'active',
    createdAt: DateTime.utc(2026, 10, 1),
    rewardPoints: 0,
  ),
  customer: CustomerAccountData(
    customerId: 'customer-$id',
    userId: id,
    defaultAddress: null,
    preferredContact: null,
    customerStatus: 'active',
    createdAt: DateTime.utc(2026, 10, 1),
    pickupLat: null,
    pickupLng: null,
  ),
);

Future<void> showProfile(WidgetTester tester, MemoryAccountStore store) async {
  await tester.pumpWidget(
    AuthScope(
      service: FakeAuthService(),
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ProfilePage(
            key: ValueKey(store.details.user.userId),
            subsystem: Subsystem.homeCollection,
            store: store,
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapInView(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  WidgetController.hitTestWarningShouldBeFatal = true;

  group('Delete my account', () {
    Future<FakeAuthService> pumpWithLogin(
      WidgetTester tester,
      MemoryAccountStore store,
    ) async {
      tester.view.physicalSize = const Size(600, 2200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await tester.pumpWidget(
        AuthScope(
          service: auth,
          child: MaterialApp(
            theme: AppTheme.light,
            initialRoute: '/profile',
            routes: {
              AppRoutes.login: (context) {
                final args = ModalRoute.of(context)!.settings.arguments;
                return Scaffold(
                  body: Text(
                    args is LoginArguments ? args.message ?? '' : 'login',
                  ),
                );
              },
              '/profile': (_) => Scaffold(
                body: ProfilePage(
                  subsystem: Subsystem.homeCollection,
                  store: store,
                ),
              ),
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return auth;
    }

    testWidgets('needs DELETE typed, then erases and signs out', (
      tester,
    ) async {
      final store = MemoryAccountStore(record('alice', 'Alice Tan'));
      final auth = await pumpWithLogin(tester, store);
      await tapInView(tester, find.byKey(const Key('delete-account')));
      expect(find.text('Delete your account?'), findsOneWidget);
      final confirm = find.byKey(const Key('confirm-delete-account'));
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.enterText(find.byKey(const Key('delete-confirm')), 'delete');
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(store.deleteCount, 1);
      expect(auth.signOutCount, 1);
      expect(
        find.textContaining('Your EcoCycle account was deleted.'),
        findsOneWidget,
      );
    });

    testWidgets('a refusal from the server keeps the account signed in', (
      tester,
    ) async {
      final store = MemoryAccountStore(record('alice', 'Alice Tan'))
        ..deleteError = const AccountDataException(
          'This account has an open pickup booking. Finish it before deleting your account.',
        );
      final auth = await pumpWithLogin(tester, store);
      await tapInView(tester, find.byKey(const Key('delete-account')));
      await tester.enterText(find.byKey(const Key('delete-confirm')), 'DELETE');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-delete-account')));
      await tester.pumpAndSettle();
      expect(auth.signOutCount, 0);
      expect(
        find.text(
          'This account has an open pickup booking. Finish it before deleting your account.',
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets(
    'Saved personal data appears and a second account has its own data',
    (tester) async {
      final alice = MemoryAccountStore(record('alice', 'Alice Tan'));
      await showProfile(tester, alice);
      expect(find.text('Alice Tan'), findsWidgets);
      await tapInView(tester, find.widgetWithText(TextButton, 'Edit'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Full name'),
        'Alice Lim',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Phone number (optional)'),
        '+60123456789',
      );
      await tapInView(tester, find.text('Save changes'));
      expect(find.text('Alice Lim'), findsWidgets);
      expect(find.text('+60123456789'), findsOneWidget);

      final bob = MemoryAccountStore(record('bob', 'Bob Lee'));
      await showProfile(tester, bob);
      expect(find.text('Bob Lee'), findsWidgets);
      expect(find.text('Alice Lim'), findsNothing);
      expect(find.text('+60123456789'), findsNothing);
    },
  );

  testWidgets('Pickup address cannot be saved without a map point', (
    tester,
  ) async {
    final store = MemoryAccountStore(record('alice', 'Alice Tan'));
    await showProfile(tester, store);
    await tapInView(tester, find.widgetWithText(TextButton, 'Add'));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Full pickup address'),
      '18 Jalan Maju, Segamat, Johor',
    );
    await tapInView(tester, find.text('Save pickup address'));
    expect(find.text('Select the pickup point on the map.'), findsOneWidget);
    expect(store.addressWrites, 0);
  });

  testWidgets(
    'Profile camera badge is compact and the avatar opens photo actions',
    (tester) async {
      await showProfile(
        tester,
        MemoryAccountStore(record('alice', 'Alice Tan')),
      );
      expect(
        tester.getSize(find.byKey(const Key('profile-camera-badge'))),
        const Size(22, 22),
      );
      await tester.tapAt(
        tester.getCenter(find.byKey(const Key('profile-camera-badge'))),
      );
      await tester.pumpAndSettle();
      expect(find.text('Choose from gallery'), findsOneWidget);
      expect(find.text('Take photo'), findsOneWidget);
    },
  );

  testWidgets('Profile and edit forms fit a narrow screen with large text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final store = MemoryAccountStore(record('alice', 'Alice Tan'));
    await tester.pumpWidget(
      AuthScope(
        service: FakeAuthService(),
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: ProfilePage(
              subsystem: Subsystem.homeCollection,
              store: store,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tapInView(tester, find.widgetWithText(TextButton, 'Edit'));
    expect(tester.takeException(), isNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tapInView(tester, find.widgetWithText(TextButton, 'Add'));
    expect(tester.takeException(), isNull);
  });

  for (final subsystem in Subsystem.values) {
    testWidgets('${subsystem.name} home avatar opens the profile tab', (
      tester,
    ) async {
      final store = MemoryAccountStore(record('alice', 'Alice Tan'));
      int? destination;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: subsystem == Subsystem.homeCollection
                ? CollectionHomePage(
                    onNavigate: (index) => destination = index,
                    account: store.load(),
                    marketplaceStore: EmptyMarketplaceStore(),
                  )
                : SmartBinHomePage(
                    onNavigate: (index) => destination = index,
                    account: store.load(),
                  ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Open profile'));
      expect(destination, 4);
      expect(tester.takeException(), isNull);
    });
  }
}
