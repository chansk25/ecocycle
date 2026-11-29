import 'dart:convert';
import 'dart:typed_data';

String disposalItemTypeTitle(String itemType) => switch (itemType) {
  'usb_cable' => 'USB cable',
  'wired_earphones' => 'Wired earphones',
  'phone_charger' => 'Phone charger',
  'computer_mouse' => 'Computer mouse',
  'unclassified' => 'Awaiting item recognition',
  _ => itemType.replaceAll('_', ' '),
};

enum DisposalItemCategory {
  mouse('computer_mouse', 'Computer mouse'),
  charger('phone_charger', 'Phone charger');

  const DisposalItemCategory(this.code, this.label);
  final String code, label;

  static DisposalItemCategory? fromCode(Object? value) =>
      values.where((category) => category.code == value).firstOrNull;
}

/// Dictionary names map directly to camelCase; approved deviations are in the data contract.
class DisposalQrSession {
  DisposalQrSession.fromMap(Map<String, dynamic> row)
    : qrSessionId = row['qr_session_id'] as String,
      customerId = row['customer_id'] as String,
      binCode = row['bin_code'] as String,
      declaredCategory = DisposalItemCategory.fromCode(
        row['declared_category'],
      ),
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
  final DisposalItemCategory? declaredCategory;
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
      if (failureReason == 'no_disposal_event') {
        return 'Unsuccessful disposal attempt';
      }
      if (failureReason == 'tray_not_received_ended') return 'Attempt ended';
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
      failureReason =
          (row['qr_code_session'] as Map?)?['failure_reason'] as String?,
      recordedByDeviceId = row['recorded_by_device_id'] as String?,
      deviceEventId = row['device_event_id'] as String?,
      rewardPointsAwarded = (row['awarded_points'] as num?)?.toInt(),
      rewardPointsReversed = (row['reversed_points'] as num?)?.toInt(),
      verifiedAt = _date(row['verified_at']),
      isDemo = row['is_demo'] as bool? ?? false;

  final String disposalId, customerId, binCode, qrSessionId;
  final String itemType, disposalStatus;
  final DateTime disposedAt;
  final String? recordedByDeviceId, deviceEventId, failureReason;
  final DateTime? verifiedAt;
  final int? rewardPointsAwarded, rewardPointsReversed;
  final bool isDemo;

  bool get submittedForReview => failureReason == 'tray_result_review';
  bool get timedOut =>
      disposalStatus == 'rejected' && failureReason == 'no_disposal_event';
  bool get endedByCustomer =>
      disposalStatus == 'rejected' &&
      (failureReason == 'intake_ended' ||
          failureReason == 'tray_not_received_ended');

  String get customerStatusLabel => switch (disposalStatus) {
    'accepted' => 'Successful',
    'rejected' => 'Unsuccessful',
    'pending' => 'Checking your disposal',
    _ => 'Result unavailable',
  };

  bool get hardwareMouse =>
      !isDemo && recordedByDeviceId != null && itemType == 'computer_mouse';
  bool get hasStationItem =>
      !isDemo &&
      recordedByDeviceId != null &&
      DisposalItemCategory.fromCode(itemType) != null;

  String get itemLabel => itemType == 'unclassified'
      ? 'Awaiting item recognition'
      : itemType.replaceAll('_', ' ');

  String get statusLabel => switch (disposalStatus) {
    'pending' when submittedForReview => 'Pending review',
    'pending' =>
      hardwareMouse ? 'Pending confirmation' : 'Pending verification',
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
    this.recoveries = const [],
  });
  final String customerId;
  final DisposalQrSession? session;
  final List<SmartBinDisposal> records;
  final bool hasMore;
  final List<TrayRecovery> recoveries;
}

class TrayRecovery {
  TrayRecovery.fromMap(Map<String, dynamic> row)
    : sessionId = row['qr_session_id'] as String,
      binCode = row['bin_code'] as String,
      category = DisposalItemCategory.fromCode(row['declared_category']),
      createdAt = DateTime.parse(row['created_at'] as String),
      stage = switch (row['stage']) {
        'tray_not_received' => StationStage.trayNotReceived,
        'tray_result_missing' => StationStage.trayResultMissing,
        'timeout_retrieve' => StationStage.timeoutRetrieve,
        'timeout_end' => StationStage.timeoutEnd,
        'timeout_opening' => StationStage.timeoutOpening,
        'timeout_closing' => StationStage.timeoutClosing,
        _ => throw const FormatException('Unknown tray recovery'),
      };
  final String sessionId, binCode;
  final DisposalItemCategory? category;
  final DateTime createdAt;
  final StationStage stage;
}

/// Customer-visible state for the latest tray capture in a verified session.
enum StationStage {
  ready('ready'),
  intakeOpening('intake_opening'),
  intakeOpen('intake_open'),
  intakeOpenFailed('intake_open_failed'),
  intakeEnding('intake_ending'),
  intakeEndFailed('intake_end_failed'),
  intakeEnded('intake_ended'),
  captureRequested('capture_requested'),
  capturing('capturing'),
  captureFailed('capture_failed'),
  itemMatched('item_matched'),
  itemMismatch('item_mismatch'),
  itemUncertain('item_uncertain'),
  categoryMissing('category_missing'),
  trayRequested('tray_requested'),
  trayOpening('tray_opening'),
  trayOpened('tray_opened'),
  mouseRewarded('mouse_rewarded'),
  mousePending('mouse_pending'),
  mouseRejected('mouse_rejected'),
  reviewPending('review_pending'),
  reviewApproved('review_approved'),
  reviewRejected('review_rejected'),
  trayNotReceived('tray_not_received'),
  trayResultMissing('tray_result_missing'),
  trayAttemptEnded('tray_attempt_ended'),
  trayFailed('tray_failed'),
  timeoutRetrieve('timeout_retrieve'),
  timeoutEnd('timeout_end'),
  timeoutOpening('timeout_opening'),
  timeoutClosing('timeout_closing'),
  expired('expired');

  const StationStage(this.wireName);
  final String wireName;

  bool get isMouseReceipt =>
      this == mouseRewarded || this == mousePending || this == mouseRejected;

  bool get isReceipt =>
      isMouseReceipt ||
      this == reviewPending ||
      this == reviewApproved ||
      this == reviewRejected;
  bool get isPending => this == mousePending || this == reviewPending;
  bool get needsRecovery =>
      this == trayNotReceived || this == trayResultMissing;
  bool get needsTimeoutRecovery =>
      this == timeoutRetrieve ||
      this == timeoutEnd ||
      this == timeoutOpening ||
      this == timeoutClosing;

  bool get terminal =>
      isReceipt ||
      this == intakeEnded ||
      this == trayAttemptEnded ||
      this == trayOpened ||
      this == trayFailed ||
      this == expired ||
      this == categoryMissing;
}

class DisposalStationState {
  const DisposalStationState(
    this.stage, {
    this.photo,
    this.captureId,
    this.detectedItem,
    this.trayEmpty = false,
    this.itemVisible = false,
    this.disposalId,
    this.points,
    this.pendingReason,
    this.trayBlockReason,
    this.creditedBasis,
    this.reviewNote,
    this.intakeEnabled = false,
    this.canRetrieve = false,
    this.retrievalOnly = false,
    this.canRecheck = false,
    this.recheckStatus,
  });
  final StationStage stage;
  final Uint8List? photo;
  final String? captureId;
  final DisposalItemCategory? detectedItem;
  final bool trayEmpty, itemVisible;
  final String? disposalId, pendingReason;
  final String? trayBlockReason;
  final String? creditedBasis, reviewNote, recheckStatus;
  final bool canRecheck, intakeEnabled, canRetrieve, retrievalOnly;
  final int? points;

  factory DisposalStationState.fromMap(Map<String, dynamic> row) {
    // A photo returned by an older backend has no recognition decision.
    final stage = row['stage'] == 'photo_ready'
        ? StationStage.itemUncertain
        : StationStage.values
              .where((s) => s.wireName == row['stage'])
              .firstOrNull;
    if (stage == null) throw const FormatException('Unknown station state');
    final disposalId = row['disposal_id'] as String?;
    final points = row['points'] as int?;
    if (stage.isReceipt &&
        (disposalId == null ||
            disposalId.isEmpty ||
            (switch (stage) {
              StationStage.mouseRewarded => points == null || points <= 0,
              StationStage.reviewApproved => points == null || points < 0,
              _ => points != 0,
            }))) {
      throw const FormatException('Invalid disposal receipt');
    }
    return DisposalStationState(
      stage,
      photo: decodePhoto(row['photo_base64']),
      captureId: row['capture_id'] as String?,
      detectedItem: DisposalItemCategory.fromCode(row['detected_item']),
      trayEmpty:
          stage == StationStage.itemUncertain &&
          row['detected_item'] == 'empty_tray',
      itemVisible:
          stage == StationStage.itemUncertain &&
          row['detected_item'] == 'unverified_item',
      disposalId: disposalId,
      points: points,
      pendingReason: row['pending_reason'] as String?,
      trayBlockReason: row['tray_block_reason'] as String?,
      creditedBasis: row['credited_basis'] as String?,
      reviewNote: row['review_note'] as String?,
      intakeEnabled: row['intake_enabled'] == true,
      canRetrieve: row['can_retrieve'] == true,
      retrievalOnly: row['retrieval_only'] == true,
      canRecheck:
          stage == StationStage.mousePending && row['can_recheck'] == true,
      recheckStatus: row['recheck_status'] as String?,
    );
  }

  static Uint8List? decodePhoto(Object? encoded) {
    if (encoded == null) return null;
    const maxBytes = 256 * 1024;
    if (encoded is! String || encoded.length > ((maxBytes + 2) ~/ 3) * 4) {
      throw const FormatException('Invalid station photo');
    }
    final bytes = base64Decode(encoded);
    if (bytes.length < 4 ||
        bytes.length > maxBytes ||
        bytes[0] != 0xff ||
        bytes[1] != 0xd8) {
      throw const FormatException('Invalid station photo');
    }
    return bytes;
  }
}

DateTime? _date(dynamic value) =>
    value == null ? null : DateTime.parse(value as String);

/// Approved eight-column directory; dictionary deviations are documented.
const smartBinDirectoryColumns =
    'bin_code,fill_level,status,last_updated,'
    'location_name,address,latitude,longitude';
