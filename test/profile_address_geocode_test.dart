import 'dart:typed_data';

import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/screens/customer/profile_edit_screens.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/services/reverse_geocoding_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

class _AddressStore implements AccountStore {
  late String savedAddress;
  LatLng? savedPoint;

  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async {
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
    await tester.ensureVisible(find.text('Change map point'));
    await tester.tap(find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this point'));
    await tester.pumpAndSettle();

    // The pin's address is offered, not written over the saved one.
    expect(find.text('Address found for this pin'), findsOneWidget);
    expect(find.text('Old address, Johor'), findsOneWidget);
    await tester.tap(find.text('Use'));
    await tester.pumpAndSettle();
    expect(find.text('Address found for this pin'), findsNothing);

    final field = find.widgetWithText(TextFormField, 'Full pickup address');
    expect(find.text('Jalan S/J 12, Taman Setia Jaya, Johor'), findsOneWidget);
    await tester.enterText(field, '33 Jalan S/J 12, Taman Setia Jaya, Johor');
    await tester.ensureVisible(find.text('Save pickup address'));
    await tester.tap(find.text('Save pickup address'));
    await tester.pumpAndSettle();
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
    await tester.ensureVisible(find.text('Change map point'));
    await tester.tap(find.text('Change map point'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this point'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Keep my address'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Save pickup address'));
    await tester.tap(find.text('Save pickup address'));
    await tester.pumpAndSettle();
    expect(store.savedAddress, 'Unit 5-2, 33 Jalan S/J 12, Johor');
    expect(store.savedPoint?.latitude, 1.86898);
  });
}
