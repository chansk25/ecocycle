import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/notification_data.dart';
import '../../services/reward_store.dart';
import '../../services/reward_voucher_store.dart';
import '../../services/smart_bin_disposal_store.dart';
import '../admin/admin_rewards_page.dart';
import '../admin/admin_reward_offers_page.dart';
import '../admin/admin_smart_bins_page.dart';
import '../customer/dispose_page.dart';
import '../customer/redeem_rewards_page.dart';
import '../customer/rewards_page.dart';
import 'buyback_payment_page.dart';

String? notificationActionLabel(AppNotification row, {required bool admin}) =>
    switch (row.relatedType) {
      'booking'
          when row.relatedId != null &&
              ['payout_paid', 'payout_issue_resolved'].contains(row.eventKey) =>
        'View payment',
      'smart_bin' when admin && row.relatedCode != null => 'View Smart Bin',
      'disposal' when admin && row.relatedCode != null => 'View disposals',
      'disposal' when !admin && row.relatedId != null => 'View disposal',
      'qr_session' when !admin => 'View disposal activity',
      'reward_transaction' => 'View rewards',
      'reward_voucher' => admin ? 'View voucher catalogue' : 'View vouchers',
      _ => null,
    };

Future<void> openNotificationDestination(
  BuildContext context,
  AppNotification row, {
  required bool admin,
}) async {
  if (notificationActionLabel(row, admin: admin) == null) return;
  final client = Supabase.instance.client;
  Widget page;
  String title;
  switch (row.relatedType) {
    case 'booking':
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => BuybackPaymentPage(bookingId: row.relatedId!),
        ),
      );
      return;
    case 'disposal' when !admin:
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => DisposalDetailPage(
            store: SupabaseSmartBinDisposalStore(client),
            disposalId: row.relatedId!,
          ),
        ),
      );
      return;
    case 'disposal':
      title = 'Smart Bin disposals';
      page = AdminSmartBinDisposalsPage(initialSearch: row.relatedCode!);
    case 'smart_bin':
      title = 'Smart Bins';
      page = AdminSmartBinsPage(initialSearch: row.relatedCode!);
    case 'qr_session':
      title = 'Disposal activity';
      page = DisposePage(requestedBinId: row.relatedCode);
    case 'reward_voucher' when !admin:
      title = 'My vouchers';
      page = RedeemRewardsPage(
        rewards: SupabaseRewardStore(client),
        vouchers: SupabaseRewardVoucherStore(client),
        ownedOnly: true,
      );
    case 'reward_voucher':
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const AdminRewardOffersPage()),
      );
      return;
    default:
      title = 'Rewards';
      page = admin
          ? const AdminRewardsPage()
          : const RewardsPage(historyOnly: true);
  }
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: page,
      ),
    ),
  );
}
