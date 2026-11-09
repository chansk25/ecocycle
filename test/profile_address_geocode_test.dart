import 'dart:typed_data';

import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/screens/customer/profile_edit_screens.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/services/reverse_geocoding_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'support/notice_helpers.dart';

class _AddressStore implements AccountStore {
  late String savedAddress;
  LatLng? savedPoint;
  int writes = 0;

  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async {
    writes++;
    savedAddress = address;
    savedPoint = point;
    return _details;
  }

  @override
  Future<AccountDetails> load() async => _details;

  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async => _details;

  @override
  Future<AccountDetails> removeAvatar() async => _details;

  @override
  Future<bool> deleteAccount() async => true;

  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async => _details;
}

class _Geocoder implements ReverseGeocodingService {
  @override
  Future<String?> addressAt(LatLng point) async =>
      'Jalan S/J 12, Taman Setia Jaya, Johor';
}

class _UnavailableGeocoder implements ReverseGeocodingService {
  @override
  Future<String?> addressAt(LatLng point) async =>
      throw const AddressLookupException(
        'Address lookup unavailable. Enter the address manually.',
      );
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  await tester.pumpAndSettle();
  await Scrollable.ensureVisible(tester.element(target), alignment: 0.5);
  await tester.pumpAndSettle();
}

Future<void> _reviewAndSave(WidgetTester tester, _AddressStore store) async {
  await _reveal(tester, find.text('Save pickup address'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Save pickup address'));
  await tester.pumpAndSettle();
  expect(find.text('Confirm pickup address'), findsOneWidget);
  expect(store.writes, 0);
  await tester.tap(find.byKey(const Key('confirm-pickup-address')));
  await tester.pumpAndSettle();
}

final _details = AccountDetails(
  user: UserAccountData(
    userId: 'u1',
    fullName: 'Test Customer',
    email: 'test@example.com',
    phoneNo: null,
    address: 'Old address, Johor',
    userType: 'customer',
    status: 'active',
    createdAt: DateTime.utc(2026, 10, 1),
    rewardPoints: 0,
  ),
  customer: CustomerAccountData(
    customerId: 'c1',
    userId: 'u1',
    defaultAddress: 'Old address, Johor',
    preferredContact: 'email',
    customerStatus: 'active',
    createdAt: DateTime.utc(2026, 10, 1),
    pickupLat: 1.86898,
    pickupLng: 102.94622,
  ),
);

void main() {
  testWidgets('Suggested address is editable without losing the map point', (
    tester,
  ) async {
    final store = _AddressStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: EditPickupAddressScreen(
          details: _details,
          store: store,
          geocoder: _Geocoder(),
        ),
      ),
    );
    await _reveal(tester, find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this point'));
    await tester.pumpAndSettle();

    // The pin's address is offered, not written over the saved one.
    expect(find.text('Address found for this pin'), findsOneWidget);
    expect(find.text('Old address, Johor'), findsOneWidget);
    await _reveal(tester, find.text('Use'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(find.text('Address found for this pin'), findsNothing);

    final field = find.widgetWithText(TextFormField, 'Full pickup address');
    expect(find.text('Jalan S/J 12, Taman Setia Jaya, Johor'), findsOneWidget);
    await tester.enterText(field, '33 Jalan S/J 12, Taman Setia Jaya, Johor');
    await _reviewAndSave(tester, store);
    expect(store.savedAddress, '33 Jalan S/J 12, Taman Setia Jaya, Johor');
    expect(store.savedPoint?.latitude, 1.86898);
    expect(store.savedPoint?.longitude, 102.94622);
  });

  testWidgets('Moving the pin keeps a typed address', (tester) async {
    final store = _AddressStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: EditPickupAddressScreen(
          details: _details,
          store: store,
          geocoder: _Geocoder(),
        ),
      ),
    );
    final field = find.widgetWithText(TextFormField, 'Full pickup address');
    await tester.enterText(field, 'Unit 5-2, 33 Jalan S/J 12, Johor');
    await _reveal(tester, find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this point'));
    await tester.pumpAndSettle();
    await _reveal(tester, find.byTooltip('Keep my address'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Keep my address'));
    await tester.pumpAndSettle();
    await _reviewAndSave(tester, store);
    expect(store.savedAddress, 'Unit 5-2, 33 Jalan S/J 12, Johor');
    expect(store.savedPoint?.latitude, 1.86898);
  });

  testWidgets(
    'Closing review preserves edits without writing; checking map can move only the pin',
    (tester) async {
      final store = _AddressStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: EditPickupAddressScreen(
            details: _details,
            store: store,
            geocoder: _Geocoder(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const Key('pickup-address-text'));
      const manualAddress = 'Unit 5-2, 33 Jalan S/J 12, Johor';
      await _reveal(tester, field);
      await tester.pumpAndSettle();
      await tester.enterText(field, manualAddress);
      await _reveal(tester, find.text('Save pickup address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save pickup address'));
      await tester.pumpAndSettle();
      expect(store.writes, 0);
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(field).controller!.text,
        manualAddress,
      );
      expect(store.writes, 0);
      await tester.tap(find.text('Save pickup address'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Check map point'));
      await tester.pumpAndSettle();
      await tester.tapAt(
        tester.getCenter(find.byType(FlutterMap)) + const Offset(40, 30),
      );
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Use this point'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextFormField>(field).controller!.text,
        manualAddress,
      );
      await _reviewAndSave(tester, store);
      expect(store.writes, 1);
      expect(store.savedAddress, manualAddress);
      expect(store.savedPoint, isNot(_details.customer.pickupPoint));
    },
  );

  testWidgets('Manual address can be saved when the lookup fails', (
    tester,
  ) async {
    final store = _AddressStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: EditPickupAddressScreen(
          details: _details,
          store: store,
          geocoder: _UnavailableGeocoder(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this point'));
    await tester.pumpAndSettle();
    await dismissNotice(tester);
    final field = find.byKey(const Key('pickup-address-text'));
    await _reveal(tester, field);
    await tester.pumpAndSettle();
    await tester.enterText(field, '33 Jalan S/J 12, Taman Setia Jaya, Johor');
    await _reviewAndSave(tester, store);
    expect(store.savedAddress, '33 Jalan S/J 12, Taman Setia Jaya, Johor');
    expect(store.savedPoint, _details.customer.pickupPoint);
    expect(store.writes, 1);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'Address and review fit a narrow screen with large text, dark=$dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 780);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final store = _AddressStore();
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: EditPickupAddressScreen(
              details: _details,
              store: store,
              geocoder: _Geocoder(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _reviewAndSave(tester, store);
        expect(tester.takeException(), isNull);
        expect(store.writes, 1);
      },
    );
  }
}
