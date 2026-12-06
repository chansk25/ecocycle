import '../models/admin_data.dart';
import '../models/smart_bin_report_data.dart';
import '../models/service_flow_data.dart' show formatRm, formatRmSigned;

String reportStatusLabel(String value) => value
    .replaceAll('_', ' ')
    .split(' ')
    .map((s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}')
    .join(' ');
String reportPercent(num part, num total) {
  final value = total == 0 ? 0.0 : 100 * part / total;
  return "${value.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '')}%";
}

String bookingInsight(ReportSummary s) {
  if (s.bookings == 0) return 'No pickup bookings were created in this period.';
  final complete = s.bookingsByStatus['completed'] ?? 0;
  return '$complete of ${s.bookings} bookings created in this period are now completed (${reportPercent(complete, s.bookings)}).';
}

String paymentInsight(ReportSummary s) {
  final net = s.revenue - s.refundsAmount;
  return net < 0
      ? 'Refunds exceeded customer payments by ${formatRm(-net)}. Refunds may relate to purchases from an earlier period.'
      : '${formatRm(net)} in customer payments remained after refunds recorded in this period. This is before business costs.';
}

/// One sentence under the resale margin figures.
String resaleInsight(ReportSummary s) {
  final r = s.resale;
  if (r == null) {
    return 'Not available until refurbishment_visibility_20261206.sql is run in Supabase.';
  }
  if (r.devices == 0) return 'No device was sold in this period.';
  final share = r.sales <= 0
      ? ''
      : ' (${(r.grossMargin / r.sales * 100).round()}% of sales)';
  final unknown = r.withoutBuyback == 0
      ? ''
      : ' ${r.withoutBuyback} had no buyback record, so their buyback cost counts as RM 0.00.';
  return '${r.devices} ${r.devices == 1 ? 'device' : 'devices'} sold. '
      '${formatRmSigned(r.grossMargin)} remained after buyback and refurbishment costs$share. '
      'Delivery and payment fees are not included.$unknown';
}

String reportItemLabel(String value) => switch (value) {
  'usb_cable' => 'USB cable',
  'phone_charger' => 'Phone charger',
  'computer_mouse' => 'Computer mouse',
  'wired_earphones' => 'Wired earphones',
  'unclassified' => 'Unclassified',
  _ => value.replaceAll('_', ' '),
};
int reportCount(Map<String, int> values, String key) => values[key] ?? 0;
String disposalInsight(SmartBinReportSummary s) {
  final accepted = reportCount(s.disposals, 'accepted'),
      rejected = reportCount(s.disposals, 'rejected');
  final decided = accepted + rejected;
  if (decided == 0) {
    return 'No accepted or rejected outcomes are recorded yet. Pending and reviewed records are excluded from the acceptance percentage.';
  }
  return '$accepted of $decided accepted/rejected records were accepted (${reportPercent(accepted, decided)}). Pending and reviewed records are excluded from this percentage.';
}
