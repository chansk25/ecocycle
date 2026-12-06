import 'service_flow_data.dart';

class BuybackPayment {
  const BuybackPayment(this.data);
  final Map<String, dynamic> data;
  String text(String key) => key == 'device_name'
      ? savedDeviceTitle(data[key]?.toString())
      : data[key]?.toString() ?? '';
  String get bookingId => text('booking_id');
  String get status => text('status');
  bool get paid => status == 'paid';
  bool get cash => text('method') == 'cash';
  bool get issueOpen => text('issue_status') == 'open';
  bool get automaticallyConfirmed => data['auto_received_at'] != null;
  DateTime? get receiptDeadline => DateTime.tryParse(text('receipt_due_at'));
  bool get received =>
      data['received_at'] != null || data['cash_received'] == true;
  double get amount => (data['amount'] as num?)?.toDouble() ?? 0;
  String get amountLabel => data['amount'] != null
      ? formatRm(amount)
      : status == 'cancelled'
      ? 'Booking cancelled'
      : 'Awaiting final offer';
  String get methodLabel =>
      PayoutMethod.fromDb(text('method'))?.label ?? text('method');
  Map<String, dynamic>? get receipt => data['receipt'] is Map
      ? {
          ...Map<String, dynamic>.from(data['receipt'] as Map),
          'received_at': data['received_at'],
          'auto_received_at': data['auto_received_at'],
        }
      : null;
  List<Map<String, dynamic>> get events => (data['events'] as List? ?? [])
      .map((e) => Map<String, dynamic>.from(e as Map))
      .toList();
  String get statusLabel => automaticallyConfirmed
      ? 'Auto-confirmed after 3 days'
      : received
      ? 'Customer confirmed receipt'
      : paid
      ? cash
            ? 'Cash payment recorded'
            : 'Transfer recorded'
      : payoutStatusLabel(status);
}
