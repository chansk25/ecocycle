import 'dart:typed_data';

import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

void main() =>
    runApp(MaterialApp(theme: AppTheme.light, home: const _Preview()));

class _PreviewStore implements AccountStore {
  AccountDetails details = AccountDetails(
    user: UserAccountData(
      userId: 'preview',
      fullName: 'sk',
      email: 'sunranchan8@gmail.com',
      phoneNo: null,
      address: null,
      userType: 'customer',
      status: 'active',
      createdAt: DateTime.utc(2026, 10, 6),
      rewardPoints: 0,
    ),
    customer: CustomerAccountData(
      customerId: 'preview-customer',
      userId: 'preview',
      defaultAddress: null,
      preferredContact: null,
      customerStatus: 'active',
      createdAt: DateTime.utc(2026, 10, 6),
      pickupLat: null,
      pickupLng: null,
    ),
  );

  @override
  Future<AccountDetails> load() async => details;

  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async => details;

  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async => details;

  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async => details;

  @override
  Future<AccountDetails> removeAvatar() async => details;

  @override
  Future<bool> deleteAccount() async => true;
}

class _Preview extends StatefulWidget {
  const _Preview();

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  final _store = _PreviewStore();
  int _index = 0;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: IndexedStack(
        index: _index == 4 ? 1 : 0,
        children: [
          CollectionHomePage(onNavigate: _select, account: _store.load()),
          ProfilePage(
            subsystem: Subsystem.homeCollection,
            active: _index == 4,
            store: _store,
          ),
        ],
      ),
    ),
    bottomNavigationBar: EcoBottomNav(
      selectedIndex: _index,
      onSelected: _select,
      items: const [
        EcoNavItem(
          icon: Icons.home_outlined,
          activeIcon: Icons.home,
          label: 'Home',
        ),
        EcoNavItem(
          icon: Icons.calculate_outlined,
          activeIcon: Icons.calculate,
          label: 'Appraise',
        ),
        EcoNavItem(
          icon: Icons.calendar_month_outlined,
          activeIcon: Icons.calendar_month,
          label: 'Book',
        ),
        EcoNavItem(
          icon: Icons.storefront_outlined,
          activeIcon: Icons.storefront,
          label: 'Market',
        ),
        EcoNavItem(
          icon: Icons.person_outline,
          activeIcon: Icons.person,
          label: 'Me',
        ),
      ],
    ),
  );

  void _select(int index) => setState(() => _index = index);
}
