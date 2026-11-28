import 'package:flutter/material.dart';
import '../../widgets/staff_interactions.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/notification_data.dart';
import '../../models/app_models.dart';
import '../../models/collector_schedule.dart';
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
import 'collector_timetable_page.dart';
import 'bin_clearance_page.dart';
import '../admin/home_collection_admin_page.dart';
import '../admin/marketplace_admin_page.dart';
import '../customer/activity_page.dart';
import '../customer/live_tracking_page.dart';
import '../customer/collection_review_page.dart';
import '../customer/pickup_exception_page.dart';
import '../customer/order_detail_page.dart';

enum NotificationDestination {
  clearance('View clearance'),
  booking('View booking'),
  tracking('Track collector'),
  handover('View handover code'),
  certificate('View certificate'),
  offer('Review offer'),
  inspection('View inspection'),
  visitReport('View visit report'),
  payment('View payment'),
  order('View order'),
  task('View task'),
  timetable('View timetable'),
  adminBooking('View booking'),
  adminException('Review visit report'),
  priceApproval('Review price'),
  adminPayment('View payout'),
  adminOrder('View order'),
  adminReturn('Review return'),
  bin('View Smart Bin'),
  disposals('View disposals'),
  disposal('View disposal'),
  disposalActivity('View disposal activity'),
  rewards('View rewards'),
  vouchers('View vouchers'),
  catalogue('View voucher catalogue');

  const NotificationDestination(this.label);
  final String label;
}

NotificationDestination? notificationDestination(
  AppNotification row,
  LoginRole role,
) {
  final type = row.relatedType;
  final hasId = row.relatedId?.trim().isNotEmpty == true;
  if (type == 'booking' && hasId) {
    return switch ((role, row.eventKey)) {
      (
        LoginRole.customer,
        'booking_received' ||
            'booking_confirmed' ||
            'booking_declined' ||
            'collector_assigned' ||
            'pickup_reminder' ||
            'wipe_started',
      ) =>
        NotificationDestination.booking,
      (LoginRole.customer, 'collector_en_route') =>
        NotificationDestination.tracking,
      (LoginRole.customer, 'collector_arrived') =>
        NotificationDestination.handover,
      (LoginRole.customer, 'offer_ready') => NotificationDestination.offer,
      (LoginRole.customer, 'customer_price_review' || 'collection_completed') =>
        NotificationDestination.inspection,
      (LoginRole.customer, 'visit_report' || 'visit_report_closed') =>
        NotificationDestination.visitReport,
      (LoginRole.customer, 'wipe_certificate') =>
        NotificationDestination.certificate,
      (
        LoginRole.customer,
        'payout_paid' || 'payout_issue_resolved' || 'payout_auto_received',
      ) =>
        NotificationDestination.payment,
      (
        LoginRole.collector,
        'task_assigned' ||
            'offer_accepted' ||
            'offer_declined' ||
            'collector_price_review',
      ) =>
        NotificationDestination.task,
      (
        LoginRole.admin,
        'admin_new_booking' ||
            'admin_booking_changed' ||
            'admin_booking_cancelled',
      ) =>
        NotificationDestination.adminBooking,
      (LoginRole.admin, 'admin_exception') =>
        NotificationDestination.adminException,
      (LoginRole.admin, 'admin_price_review') =>
        NotificationDestination.priceApproval,
      (LoginRole.admin, 'admin_payout_due' || 'admin_payout_issue') =>
        NotificationDestination.adminPayment,
      _ => null,
    };
  }
  if (type == 'order' && hasId) {
    return switch ((role, row.eventKey)) {
      (
        LoginRole.customer,
        'order_paid' ||
            'order_shipped' ||
            'order_delivered' ||
            'return_update' ||
            'parcel_issue_resolved' ||
            'parcel_auto_received',
      ) =>
        NotificationDestination.order,
      (LoginRole.admin, 'admin_new_order' || 'admin_parcel_missing') =>
        NotificationDestination.adminOrder,
      (LoginRole.admin, 'admin_return_requested') =>
        NotificationDestination.adminReturn,
      _ => null,
    };
  }
  if (type == 'smart_bin' &&
      hasId &&
      (role == LoginRole.collector || role == LoginRole.admin) &&
      (row.eventKey == 'sb_clearance_reported' ||
          row.eventKey == 'sb_clearance_changed')) {
    return NotificationDestination.clearance;
  }
  if (role == LoginRole.collector) {
    return {'collector_schedule', 'collector_reminder'}.contains(row.eventKey)
        ? NotificationDestination.timetable
        : null;
  }
  return switch ((role, type)) {
    (LoginRole.admin, 'smart_bin') when row.relatedCode?.isNotEmpty == true =>
      NotificationDestination.bin,
    (LoginRole.admin, 'disposal') when row.relatedCode?.isNotEmpty == true =>
      NotificationDestination.disposals,
    (LoginRole.customer, 'disposal') when hasId =>
      NotificationDestination.disposal,
    (LoginRole.customer, 'qr_session') =>
      NotificationDestination.disposalActivity,
    (_, 'reward_transaction') => NotificationDestination.rewards,
    (LoginRole.customer, 'reward_voucher') => NotificationDestination.vouchers,
    (LoginRole.admin, 'reward_voucher') => NotificationDestination.catalogue,
    _ => null,
  };
}

DateTime? notificationScheduleDate(AppNotification row) {
  final key = row.dedupeKey ?? '';
  final parts = key.split(':');
  String? isoDate = row.relatedCode;
  if (parts.length == 3 && parts.first == 'collector_reminder') {
    isoDate = parts.last;
  }
  if (isoDate != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(isoDate)) {
    final day = DateTime.tryParse(isoDate);
    return day != null && scheduleDate(day) == isoDate ? day : null;
  }
  // Earlier daily and weekly notifications included a date only in their body.
  final match = RegExp(
    r'\b(\d{2}) ([A-Z][a-z]{2}) (\d{4})\b',
  ).firstMatch(row.body);
  if (match == null) return null;
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final month = months.indexOf(match[2]!) + 1;
  final day = int.parse(match[1]!);
  final date = DateTime(int.parse(match[3]!), month, day);
  return month > 0 && date.day == day ? date : null;
}

String? notificationReturnId(AppNotification row) {
  final parts = row.dedupeKey?.split(':');
  if (row.eventKey == 'admin_return_requested' &&
      parts != null &&
      parts.length == 2 &&
      parts.first == row.eventKey &&
      parts.last.isNotEmpty) {
    return parts.last;
  }
  return null;
}

String? notificationActionLabel(
  AppNotification row, {
  required LoginRole role,
}) => notificationDestination(row, role)?.label;

Future<void> openNotificationDestination(
  BuildContext context,
  AppNotification row, {
  required LoginRole role,
}) async {
  final target = notificationDestination(row, role);
  if (target == null) return;
  late final client = Supabase.instance.client;
  if (row.recipientId != null &&
      row.recipientId != client.auth.currentUser?.id) {
    throw StateError('Recipient changed');
  }
  if (target == NotificationDestination.task) {
    // Return to the mounted task workspace, which owns the ongoing GPS stream.
    Navigator.of(context).pop(row.relatedId!);
    return;
  }
  final id = row.relatedId;
  final day = target == NotificationDestination.timetable
      ? notificationScheduleDate(row)
      : null;
  Widget framed(String title, Widget child) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: child,
  );
  final page = switch (target) {
    NotificationDestination.booking ||
    NotificationDestination.handover ||
    NotificationDestination.certificate => framed(
      target == NotificationDestination.certificate
          ? 'Data wipe certificate'
          : 'Pickup details',
      ActivityPage.booking(
        bookingId: id!,
        detailView: switch (target) {
          NotificationDestination.handover => BookingDetailView.handover,
          NotificationDestination.certificate => BookingDetailView.certificate,
          _ => BookingDetailView.overview,
        },
      ),
    ),
    NotificationDestination.tracking => LiveTrackingPage(bookingId: id!),
    NotificationDestination.offer ||
    NotificationDestination.inspection ||
    NotificationDestination.priceApproval => CollectionReviewPage(
      bookingId: id!,
      staffView: role == LoginRole.admin,
      canApprovePrice: role == LoginRole.admin,
    ),
    NotificationDestination.visitReport => PickupExceptionPage(bookingId: id!),
    NotificationDestination.payment || NotificationDestination.adminPayment =>
      BuybackPaymentPage(bookingId: id!, admin: role == LoginRole.admin),
    NotificationDestination.order => CustomerOrderByIdPage(orderId: id!),
    NotificationDestination.timetable => framed(
      'My timetable',
      CollectorTimetablePage(
        admin: false,
        initialDate: day,
        showDay: day != null,
      ),
    ),
    NotificationDestination.adminBooking ||
    NotificationDestination.adminException => framed(
      'Pickup details',
      HomeCollectionAdminPage(
        bookingId: id!,
        openVisitReport: target == NotificationDestination.adminException,
      ),
    ),
    NotificationDestination.adminOrder ||
    NotificationDestination.adminReturn => framed(
      'Order details',
      AdminMarketplaceOrdersPage(
        orderId: id!,
        returnId: notificationReturnId(row),
      ),
    ),
    NotificationDestination.clearance => BinClearancePage(
      admin: role == LoginRole.admin,
      bin: row.relatedCode,
      taskId: id,
    ),
    NotificationDestination.bin => framed(
      'Smart Bins',
      AdminSmartBinsPage(initialSearch: row.relatedCode!),
    ),
    NotificationDestination.disposals => framed(
      'Smart Bin disposals',
      AdminSmartBinDisposalsPage(initialSearch: row.relatedCode!),
    ),
    NotificationDestination.disposal => DisposalDetailPage(
      store: SupabaseSmartBinDisposalStore(client),
      disposalId: id!,
    ),
    NotificationDestination.disposalActivity => framed(
      'Disposal activity',
      DisposePage(requestedBinId: row.relatedCode),
    ),
    NotificationDestination.rewards => framed(
      'Rewards',
      role == LoginRole.admin
          ? const AdminRewardsPage()
          : const RewardsPage(historyOnly: true),
    ),
    NotificationDestination.vouchers => framed(
      'My vouchers',
      RedeemRewardsPage(
        rewards: SupabaseRewardStore(client),
        vouchers: SupabaseRewardVoucherStore(client),
        ownedOnly: true,
      ),
    ),
    NotificationDestination.catalogue => const AdminRewardOffersPage(),
    NotificationDestination.task => throw StateError(
      'The task opens in the collector workspace',
    ),
  };
  await Navigator.of(
    context,
  ).push<void>(StaffAppearance.route(context, builder: (_) => page));
}
