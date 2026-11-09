/// Dictionary names map directly to camelCase; no attributes are omitted.
class DisposalQrSession {
  DisposalQrSession.fromMap(Map<String, dynamic> row)
    : qrSessionId = row['qr_session_id'] as String,
      customerId = row['customer_id'] as String,
      binId = row['bin_id'] as String,
      sessionStatus = row['session_status'] as String,
      expiredAt = DateTime.parse(row['expired_at'] as String),
      createdAt = DateTime.parse(row['created_at'] as String),
      verifiedAt = _date(row['verified_at']),
      verifiedDeviceId = row['verified_device_id'] as String?,
      verificationRequestId = row['verification_request_id'] as String?,
      evidenceDeadline = _date(row['evidence_deadline']),
      closedAt = _date(row['closed_at']),
      failureReason = row['failure_reason'] as String?;

  final String qrSessionId, customerId, binId, sessionStatus;
  final DateTime expiredAt, createdAt;
  final DateTime? verifiedAt, evidenceDeadline, closedAt;
  final String? verifiedDeviceId, verificationRequestId, failureReason;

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
      binId = row['bin_id'] as String,
      qrSessionId = row['qr_session_id'] as String,
      itemType = row['item_type'] as String,
      disposalStatus = row['disposal_status'] as String,
      disposedAt = DateTime.parse(row['disposed_at'] as String),
      recordedByDeviceId = row['recorded_by_device_id'] as String?,
      deviceEventId = row['device_event_id'] as String?,
      verifiedAt = _date(row['verified_at']);

  final String disposalId, customerId, binId, qrSessionId;
  final String itemType, disposalStatus;
  final DateTime disposedAt;
  final String? recordedByDeviceId, deviceEventId;
  final DateTime? verifiedAt;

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

/// Complete bin and location dictionary attributes for the selection view.
class DisposalBin {
  DisposalBin.fromMap(Map<String, dynamic> row)
    : binId = row['bin_id'] as String,
      locationId = row['location_id'] as String,
      binCode = row['bin_code'] as String,
      fillLevel = (row['fill_level'] as num).toDouble(),
      status = row['status'] as String,
      lastUpdated = DateTime.parse(row['last_updated'] as String),
      location = DisposalBinLocation.fromMap(
        Map<String, dynamic>.from(row['bin_location'] as Map),
      );

  final String binId, locationId, binCode, status;
  final double fillLevel;
  final DateTime lastUpdated;
  final DisposalBinLocation location;
}

class DisposalBinLocation {
  DisposalBinLocation.fromMap(Map<String, dynamic> row)
    : locationId = row['location_id'] as String,
      locationName = row['location_name'] as String,
      address = row['address'] as String,
      latitude = (row['latitude'] as num).toDouble(),
      longitude = (row['longitude'] as num).toDouble(),
      operatingStatus = row['operating_status'] as String;

  final String locationId, locationName, address, operatingStatus;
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
