import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/screens/customer/rewards_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'profile_page_test.dart' show MemoryAccountStore;
import 'order_photos_profile_test.dart' show pointsAccount, mountPage;
import 'marketplace_page_test.dart' show FakeMarketplaceStore;
import 'support/reward_fixtures.dart';

void main() {
  testWidgets(
    'Home Collection profile opens shared wallet and reloads balance on return',
    (t) async {
      final rewards = MemoryRewardStore()
        ..account = RewardAccount.fromMap(
          walletRow(points: 1200, earned: 1500),
        );
      addTearDown(rewards.close);
      final accounts = MemoryAccountStore(pointsAccount());
      await mountPage(
        t,
        ProfilePage(
          subsystem: Subsystem.homeCollection,
          store: accounts,
          rewardStore: rewards,
          marketplaceStore: FakeMarketplaceStore(),
        ),
        dark: true,
      );
      expect(find.text('1200 points'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('profile-rewards')));
      await t.tap(find.byKey(const Key('profile-rewards')));
      await t.pumpAndSettle();
      expect(find.byType(RewardsPage), findsOneWidget);
      expect(rewards.loads, greaterThan(0));
      final old = accounts.details;
      accounts.details = AccountDetails(
        user: UserAccountData(
          userId: old.user.userId,
          fullName: old.user.fullName,
          email: old.user.email,
          phoneNo: old.user.phoneNo,
          address: old.user.address,
          userType: old.user.userType,
          status: old.user.status,
          createdAt: old.user.createdAt,
          rewardPoints: 1000,
        ),
        customer: old.customer,
      );
      await t.pageBack();
      await t.pumpAndSettle();
      expect(find.text('1000 points'), findsOneWidget);
      expect(find.text('1200 points'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('Smart Bin profile retains existing Rewards tab callback', (
    t,
  ) async {
    var opened = 0;
    await mountPage(
      t,
      ProfilePage(
        subsystem: Subsystem.smartBin,
        store: MemoryAccountStore(pointsAccount()),
        marketplaceStore: FakeMarketplaceStore(),
        onViewRewards: () => opened++,
      ),
    );
    await t.ensureVisible(find.byKey(const Key('profile-rewards')));
    await t.tap(find.byKey(const Key('profile-rewards')));
    await t.pumpAndSettle();
    expect(opened, 1);
    expect(find.byType(RewardsPage), findsNothing);
  });
}
