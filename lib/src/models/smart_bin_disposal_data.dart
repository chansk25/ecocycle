/// Dictionary names map directly to camelCase; approved deviations are in the data contract.
class DisposalQrSession {
  DisposalQrSession.fromMap(Map<String, dynamic> row)
    : qrSessionId = row['qr_session_id'] as String,
      customerId = row['customer_id'] as String,
      binCode = row['bin_code'] as String,
      sessionStatus = row['session_status'] as String,
      expiredAt = DateTime.parse(row['expired_at'] as String),
      createdAt = DateTime.parse(row['created_at'] as String),
      verifiedAt = _date(row['verified_at']),
      verifiedDeviceId = row['verified_device_id'] as String?,
      verificationRequestId = row['verification_request_id'] as String?,
      evidenceDeadline = _date(row['evidence_deadline']),
      closedAt = _date(row['closed_at']),
      failureReason = row['failure_reason'] as String?,
      isDemo = row['is_demo'] as bool? ?? false;

  final String qrSessionId, customerId, binCode, sessionStatus;
  final DateTime expiredAt, createdAt;
  final DateTime? verifiedAt, evidenceDeadline, closedAt;
  final String? verifiedDeviceId, verificationRequestId, failureReason;
  final bool isDemo;

  bool usableAt(DateTime now) =>
      sessionStatus == 'active' && closedAt == null && now.isBefore(expiredAt);

  String labelAt(DateTime now) {
    if (sessionStatus == 'active') {
      return usableAt(now) ? 'Waiting for bin scan' : 'QR expired';
    }
    if (sessionStatus == 'used') {
      if (failureReason == 'device_aborted') return 'Session closed by bin';
      if (closedAt != null) return 'QR used · session closed';
      if (evidenceDeadline != null && !now.isBefore(evidenceDeadline!)) {
        return 'Deposit window ended';
      }
      return 'QR authorized · waiting for deposit';
    }
    if (sessionStatus == 'expired') return 'QR expired';
    if (failureReason == 'cancelled') return 'QR cancelled';
    if (failureReason == 'replaced') return 'QR replaced';
    return 'QR unavailable';
  }
}

class SmartBinDisposal {
  SmartBinDisposal.fromMap(Map<String, dynamic> row)
    : disposalId = row['disposal_id'] as String,
      customerId = row['customer_id'] as String,
      binCode = row['bin_code'] as String,
      qrSessionId = row['qr_session_id'] as String,
      itemType = row['item_type'] as String,
      disposalStatus = row['disposal_status'] as String,
      disposedAt = DateTime.parse(row['disposed_at'] as String),
      recordedByDeviceId = row['recorded_by_device_id'] as String?,
      deviceEventId = row['device_event_id'] as String?,
      verifiedAt = _date(row['verified_at']),
      isDemo = row['is_demo'] as bool? ?? false;

  final String disposalId, customerId, binCode, qrSessionId;
  final String itemType, disposalStatus;
  final DateTime disposedAt;
  final String? recordedByDeviceId, deviceEventId;
  final DateTime? verifiedAt;
  final bool isDemo;

  String get itemLabel => itemType == 'unclassified'
      ? 'Awaiting item recognition'
      : itemType.replaceAll('_', ' ');

  String get statusLabel => switch (disposalStatus) {
    'pending' => 'Pending verification',
    'accepted' => 'Accepted',
    'rejected' => 'Rejected',
    'reviewed' => 'Reviewed',
    _ => 'Unknown status',
  };
}

/// Approved single-key, single-status bin/location projection.
class DisposalBin {
  DisposalBin.fromMap(Map<String, dynamic> row)
    : binCode = row['bin_code'] as String,
      fillLevel = (row['fill_level'] as num).toDouble(),
      status = row['status'] as String,
      lastUpdated = DateTime.parse(row['last_updated'] as String),
      archivedAt = _date(row['archived_at']),
      location = DisposalBinLocation.fromMap(row);

  final String binCode, status;
  final double fillLevel;
  final DateTime lastUpdated;
  final DateTime? archivedAt;
  final DisposalBinLocation location;
}

/// Location attributes are a value projection of the same smart_bin row.
/// There is no separate location table or identifier.
class DisposalBinLocation {
  DisposalBinLocation.fromMap(Map<String, dynamic> row)
    : locationName = row['location_name'] as String,
      address = row['address'] as String,
      latitude = (row['latitude'] as num).toDouble(),
      longitude = (row['longitude'] as num).toDouble();

  final String locationName, address;
  final double latitude, longitude;
}

/// A transient RPC result. Never persist or log [payload].
class IssuedDisposalQr {
  IssuedDisposalQr({
    required this.session,
    required this.payload,
    required this.serverTime,
  });
  final DisposalQrSession session;
  final String payload;
  final DateTime serverTime;
}

class DisposalSnapshot {
  const DisposalSnapshot({
    required this.customerId,
    required this.session,
    required this.records,
    required this.hasMore,
  });
  final String customerId;
  final DisposalQrSession? session;
  final List<SmartBinDisposal> records;
  final bool hasMore;
}

DateTime? _date(dynamic value) =>
    value == null ? null : DateTime.parse(value as String);

/// Approved eight-column directory; dictionary deviations are documented.
const smartBinDirectoryColumns =
    'bin_code,fill_level,status,last_updated,'
    'location_name,address,latitude,longitude';
