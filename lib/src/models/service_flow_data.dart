/// Booking, order and receipt references shown to people. They match the
/// references the server writes into notifications (service_flow_setup.sql).
String bookingRef(String bookingId) {
  // The seeded bookings share their UUID prefix; their numeric suffix is stable.
  const demoPrefix = 'ec0c0000-0000-4000-8000-';
  final id = bookingId.toLowerCase();
  if (id.length == 36 && id.startsWith(demoPrefix)) {
    final suffix = id
        .substring(demoPrefix.length)
        .replaceFirst(RegExp(r'^0+(?=.)'), '');
    return 'BK-DEMO-${suffix.toUpperCase()}';
  }
  return 'BK-${_shortId(bookingId)}';
}

String orderRef(String orderId) => 'ORD-${_shortId(orderId)}';
String receiptRef(String paymentId) => 'RC-${_shortId(paymentId)}';

String _shortId(String id) =>
    (id.length > 8 ? id.substring(0, 8) : id).toUpperCase();

String recordedWipeTime(DateTime? time) =>
    time == null ? 'Not recorded' : formatDayTime(time);

const _months = [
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

/// `21 Oct 2026`, or `21 Oct` with [withYear] false.
String formatDay(DateTime date, {bool withYear = true}) =>
    '${date.day} ${_months[date.month - 1]}${withYear ? ' ${date.year}' : ''}';

/// `21 Oct 2026, 14:05` in the device's local time.
String formatDayTime(DateTime value) {
  final local = value.toLocal();
  return '${formatDay(local)}, '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// Malaysia civil time, for displaying an instant only.
DateTime malaysiaClock(DateTime value) =>
    value.toUtc().add(const Duration(hours: 8));

String formatMalaysiaDayTime(DateTime value, {bool showZone = true}) {
  final time = malaysiaClock(value);
  return '${formatDay(time)}, ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}${showZone ? ' MYT' : ''}';
}

String deviceDisplayName(String? brand, String? model, String? capacity) {
  final maker = (brand ?? '').trim();
  final name = (model ?? '').trim();
  final prefix = maker.toLowerCase();
  final text = name.toLowerCase();
  return [
    if (maker.isNotEmpty && text != prefix && !text.startsWith('$prefix '))
      maker,
    if (name.isNotEmpty) name,
    if (capacity?.trim().isNotEmpty == true) capacity!.trim(),
  ].join(' ');
}

/// Older collection RPCs already joined catalog brand and model into one title.
String savedDeviceTitle(String? value) {
  final title = (value ?? 'Device').trim();
  return title.replaceFirstMapped(
    RegExp(
      r'^([a-z][\w-]*(?:\s+[a-z][\w-]*){0,2})\s+\1(?=\s|$)',
      caseSensitive: false,
    ),
    (match) => match[1]!,
  );
}

String formatRm(double amount) {
  final fixed = amount.toStringAsFixed(2);
  final whole = fixed.substring(0, fixed.length - 3);
  final grouped = whole.replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ',',
  );
  return 'RM $grouped${fixed.substring(fixed.length - 3)}';
}

/// Estimates are whole ringgit: `RM 1,091`.
String formatRmWhole(double amount) {
  final text = formatRm(amount.roundToDouble());
  return text.substring(0, text.length - 3);
}

/// A result that can be a loss, for example "-RM 120.00".
String formatRmSigned(double amount) =>
    amount < 0 ? '-${formatRm(-amount)}' : formatRm(amount);

/// A saved estimate can be booked for 7 days (enforced again by the server).
const quoteValidity = Duration(days: 7);

DateTime quoteValidUntil(DateTime appraisedAt) =>
    appraisedAt.add(quoteValidity);

bool quoteExpired(DateTime appraisedAt, {DateTime? now}) =>
    !(now ?? DateTime.now()).isBefore(quoteValidUntil(appraisedAt));

enum PayoutMethod {
  cash('cash', 'Cash on collection', 'The collector pays you after you accept'),
  duitnow(
    'duitnow',
    'DuitNow transfer',
    'Transferred to your registered DuitNow ID',
  ),
  bankTransfer(
    'bank_transfer',
    'Bank transfer',
    'Sent to your Malaysian bank account',
  );

  const PayoutMethod(this.dbValue, this.label, this.description);

  final String dbValue;
  final String label;
  final String description;

  static PayoutMethod? fromDb(String? value) {
    for (final method in values) {
      if (method.dbValue == value) return method;
    }
    return null;
  }
}

const malaysianBanks = <String>[
  'Maybank',
  'CIMB Bank',
  'Public Bank',
  'RHB Bank',
  'Hong Leong Bank',
  'AmBank',
  'Bank Islam',
  'Bank Rakyat',
  'BSN',
  'Affin Bank',
  'Alliance Bank',
  'OCBC Bank',
  'UOB Malaysia',
  'HSBC Malaysia',
  'Standard Chartered',
  'Agrobank',
  'Al Rajhi Bank',
  'MBSB Bank',
  'GXBank',
  'Boost Bank',
];

/// What the customer chose at booking for receiving the buyback money.
class PayoutDetails {
  const PayoutDetails.cash()
    : method = PayoutMethod.cash,
      accountName = null,
      accountRef = null,
      bankName = null;

  const PayoutDetails.duitnow({
    required String this.accountName,
    required String this.accountRef,
  }) : method = PayoutMethod.duitnow,
       bankName = null;

  const PayoutDetails.bank({
    required String this.accountName,
    required String this.accountRef,
    required String this.bankName,
  }) : method = PayoutMethod.bankTransfer;

  final PayoutMethod method;
  final String? accountName;
  final String? accountRef;
  final String? bankName;
}

/// Account numbers are shown with only their last four characters.
String maskAccount(String? value) {
  final cleaned = (value ?? '').replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
  if (cleaned.length <= 4) return cleaned;
  return '•••• ${cleaned.substring(cleaned.length - 4)}';
}

String payoutStatusLabel(String status) => switch (status) {
  'awaiting_offer' => 'After the final offer is accepted',
  'pending' => 'Payment pending',
  'paid' => 'Paid',
  'cancelled' => 'Not payable',
  _ => status,
};

class BuybackPayout {
  const BuybackPayout({
    required this.method,
    required this.status,
    this.amount,
    this.accountName,
    this.accountRef,
    this.bankName,
    this.payoutRef,
    this.paidAt,
    this.receivedAt,
    this.autoReceivedAt,
    this.issueOpen = false,
  });

  final PayoutMethod method;
  final String status;
  final double? amount;
  final String? accountName;
  final String? accountRef;
  final String? bankName;
  final String? payoutRef;
  final DateTime? paidAt;
  final DateTime? receivedAt, autoReceivedAt;
  final bool issueOpen;
  bool get acknowledged => receivedAt != null || autoReceivedAt != null;

  bool get paid => status == 'paid';

  /// `DuitNow transfer · •••• 6789` style summary of where money goes.
  String get destination => switch (method) {
    PayoutMethod.cash => method.label,
    PayoutMethod.duitnow => '${method.label} · ${maskAccount(accountRef)}',
    PayoutMethod.bankTransfer =>
      '${bankName ?? 'Bank'} · ${maskAccount(accountRef)}',
  };

  static BuybackPayout? fromMap(Map<String, dynamic>? row) {
    final method = PayoutMethod.fromDb(row?['payout_method'] as String?);
    if (row == null || method == null) return null;
    return BuybackPayout(
      method: method,
      status: row['payout_status'] as String? ?? 'awaiting_offer',
      amount: (row['amount'] as num?)?.toDouble(),
      accountName: row['account_name'] as String?,
      accountRef: row['account_ref'] as String?,
      bankName: row['bank_name'] as String?,
      payoutRef: row['payout_ref'] as String?,
      paidAt: _date(row['paid_at']),
      receivedAt: _date(row['received_at']),
      autoReceivedAt: _date(row['auto_received_at']),
      issueOpen: row['issue_status'] == 'open',
    );
  }
}

class DataWipeConsent {
  const DataWipeConsent({
    required this.consentedAt,
    required this.certificateRequested,
    this.certifiedAt,
    this.certifiedBy,
    this.wipeStartedAt,
    this.wipeStartedBy,
    this.wipeCompletedAt,
    this.wipeNote,
  });

  final DateTime consentedAt;
  final bool certificateRequested;
  final DateTime? certifiedAt;
  final String? certifiedBy;
  final DateTime? wipeStartedAt;
  final String? wipeStartedBy;
  final DateTime? wipeCompletedAt;
  final String? wipeNote;

  bool get certificateIssued => certificateRequested && certifiedAt != null;

  /// No elapsed-time or collection-status inference: only a facility start
  /// recorded by an administrator moves a request into progress.
  String get status => certificateIssued
      ? 'issued'
      : wipeStartedAt != null
      ? 'in_progress'
      : 'waiting';

  String statusLabel({required String bookingStatus}) => switch (status) {
    'issued' => 'Data wipe certificate issued',
    _ when bookingStatus == 'rejected' && certificateRequested =>
      'Certificate not issued · pickup declined',
    _ when bookingStatus == 'cancelled' && certificateRequested =>
      'Certificate not issued · pickup cancelled',
    'in_progress' => 'Data wipe in progress at facility',
    _ =>
      certificateRequested
          ? bookingStatus == 'completed'
                ? 'Certificate requested · waiting for facility to start data wipe'
                : 'Certificate requested · waiting for device'
          : 'Data wipe consent given',
  };

  static DataWipeConsent? fromMap(Map<String, dynamic>? row) {
    final consented = _date(row?['consented_at']);
    if (row == null || consented == null) return null;
    return DataWipeConsent(
      consentedAt: consented,
      certificateRequested: row['certificate_requested'] == true,
      certifiedAt: _date(row['certified_at']),
      certifiedBy: row['certified_by'] as String?,
      wipeStartedAt: _date(row['wipe_started_at']),
      wipeStartedBy: row['wipe_started_by'] as String?,
      wipeCompletedAt: _date(row['wipe_completed_at']),
      wipeNote: row['wipe_note'] as String?,
    );
  }
}

/// The customer's view of the 6-digit handover code for one pickup.
class HandoverStatus {
  const HandoverStatus({
    this.code,
    this.attemptsLeft = 5,
    this.verifiedAt,
    this.method,
    this.deviceSerial,
  });

  final String? code;
  final int attemptsLeft;
  final DateTime? verifiedAt;
  final String? method;
  final String? deviceSerial;

  bool get verified => verifiedAt != null;
  bool get locked => !verified && attemptsLeft <= 0;

  factory HandoverStatus.fromMap(Map<String, dynamic> row) => HandoverStatus(
    code: row['handover_code'] as String?,
    attemptsLeft: (row['attempts_left'] as num?)?.toInt() ?? 5,
    verifiedAt: _date(row['verified_at']),
    method: (row['verify_method'] ?? row['handover_method']) as String?,
    deviceSerial: row['device_serial'] as String?,
  );
}

/// The collector's result after typing a handover code.
class HandoverResult {
  const HandoverResult({
    required this.verified,
    required this.attemptsLeft,
    this.deviceSerial,
    this.method,
  });

  final bool verified;
  final int attemptsLeft;
  final String? deviceSerial;
  final String? method;

  factory HandoverResult.fromMap(Map<String, dynamic> row) => HandoverResult(
    verified: row['verified'] == true,
    attemptsLeft: (row['attempts_left'] as num?)?.toInt() ?? 0,
    deviceSerial: row['device_serial'] as String?,
    method: row['verify_method'] as String?,
  );
}

class SlotAvailability {
  const SlotAvailability({
    required this.slot,
    required this.capacity,
    required this.booked,
    required this.available,
    this.reason,
    this.areaName,
    this.serviceAreaId,
  });

  final String slot;
  final int capacity;
  final int booked;
  final int available;
  final String? reason, areaName, serviceAreaId;

  bool get full => available <= 0;

  factory SlotAvailability.fromMap(Map<String, dynamic> row) =>
      SlotAvailability(
        slot: row['slot'] as String,
        capacity: (row['capacity'] as num).toInt(),
        booked: (row['booked'] as num).toInt(),
        available: (row['available'] as num).toInt(),
        reason: row['reason'] as String?,
        areaName: row['area_name'] as String?,
        serviceAreaId: row['service_area_id'] as String?,
      );
}

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.parse(value as String).toLocal();
