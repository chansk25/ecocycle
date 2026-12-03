import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/smart_bin_disposal_data.dart';
import 'smart_bin_disposal_store.dart';

/// Coordinates transient QR secrets, authenticated reads and lifecycle recovery.
class SmartBinDisposalController extends ChangeNotifier {
  SmartBinDisposalController(this.store, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final SmartBinDisposalStore store;
  final DateTime Function() _clock;
  final Stopwatch _elapsed = Stopwatch();
  final ValueNotifier<int> countdown = ValueNotifier(0);
  final ValueNotifier<int?> depositCountdown = ValueNotifier(null);
  String? _lastSessionLabel;
  bool _lastWaitingForBin = false;
  bool _refreshing = false, _refreshAgain = false;
  StreamSubscription<String?>? _auth;
  StreamSubscription<void>? _changes;
  Timer? _timer, _qrExpiry;
  String? _owner, _watchedCustomer, _payload;
  DateTime? _serverTime, _receivedAt;
  bool _disposed = false, _active = false, _trusted = false;
  int _version = 0, _ticks = 0, _limit = 30;

  List<DisposalBin> bins = [];
  List<SmartBinDisposal> records = [];
  List<TrayRecovery> recoveries = [];
  // Keep the latest server row for history, even after its receipt is dismissed.
  DisposalQrSession? session;
  DisposalQrSession? _currentSession;
  DisposalQrSession? get currentSession => _currentSession;
  DisposalStationState? _completion;
  DisposalStationState? get completion => _completion;
  String? _visitSessionId, _dismissedSessionId;
  String? _requestedBinCode;
  String? _rejectedScanSessionId;
  bool _checkingRejectedScan = false;
  String? _endedBinCode;
  String? selectedBinId, readError, _actionError;
  String? get actionError => _actionError;
  String? get error => _actionError ?? readError;
  bool _refreshingQr = false;
  bool get refreshingQr => _refreshingQr;
  bool get rejectedQrScanned =>
      _rejectedScanSessionId != null &&
      _rejectedScanSessionId == currentSession?.qrSessionId &&
      _isRejectedQr(currentSession);
  bool loading = false, busy = false, hasMore = false;

  DateTime get now {
    if (_serverTime == null || _receivedAt == null) return _clock();
    final wall = _clock().difference(_receivedAt!);
    final elapsed = wall > _elapsed.elapsed ? wall : _elapsed.elapsed;
    return _serverTime!.add(elapsed);
  }

  int get remainingSeconds {
    final milliseconds =
        currentSession?.expiredAt.difference(now).inMilliseconds ?? 0;
    return milliseconds <= 0 ? 0 : (milliseconds / 1000).ceil();
  }

  String? get qrPayload =>
      _active && _trusted && !busy && currentSession?.usableAt(now) == true
      ? _payload
      : null;

  bool get stationActive =>
      _active && _trusted && !busy && _owner == store.userId;

  bool get operationOpen =>
      currentSession?.sessionStatus == 'used' &&
      currentSession?.closedAt == null &&
      (currentSession?.evidenceDeadline?.isAfter(now) ?? false);

  int? get depositSeconds {
    final session = currentSession;
    final verified = session?.verifiedAt;
    final deadline = session?.evidenceDeadline;
    if (verified == null || deadline == null || session!.closedAt != null) {
      return null;
    }
    final standard = verified.add(const Duration(minutes: 5));
    final end = deadline.isBefore(standard) ? deadline : standard;
    final milliseconds = end.difference(now).inMilliseconds;
    return milliseconds <= 0 ? 0 : (milliseconds / 1000).ceil();
  }

  bool get needsTrayRecovery => recoveries.any(
    (r) => selectedBinId == null
        ? r.sessionId == currentSession?.qrSessionId
        : selectedBinId == r.binCode &&
              (currentSession == null ||
                  r.sessionId == currentSession?.qrSessionId),
  );

  bool get waitingForBinAfterEnd =>
      _endedBinCode != null &&
      bins.any(
        (b) =>
            b.binCode == _endedBinCode &&
            b.binCode == selectedBinId &&
            (!['normal', 'almost_full'].contains(b.status) ||
                b.fillLevel >= 90 ||
                b.lastUpdated.isBefore(
                  now.subtract(const Duration(minutes: 5)),
                ) ||
                b.lastUpdated.isAfter(now.add(const Duration(seconds: 5)))),
      );

  bool get renewingQr =>
      currentSession?.binCode == selectedBinId &&
      (currentSession?.sessionStatus == 'active' ||
          currentSession?.sessionStatus == 'expired');

  bool get canCreate =>
      !busy &&
      !loading &&
      _completion == null &&
      store.userId != null &&
      selectedBinId != null &&
      !needsTrayRecovery &&
      !waitingForBinAfterEnd &&
      !operationOpen;

  bool get canCancel =>
      !busy && !loading && currentSession?.sessionStatus == 'active';

  SmartBinDisposal? get currentDisposal {
    for (final record in records) {
      if (record.qrSessionId == currentSession?.qrSessionId) return record;
    }
    return null;
  }

  void start({bool active = true}) {
    _owner = store.userId;
    _auth = store.accountChanges.listen((owner) {
      if (owner == _owner) return;
      _qrExpiry?.cancel();
      _owner = owner;
      _version++;
      _changes?.cancel();
      _changes = null;
      _watchedCustomer = null;
      _payload = null;
      _trusted = false;
      _serverTime = null;
      _receivedAt = null;
      _elapsed.reset();
      session = _currentSession = null;
      _completion = null;
      _visitSessionId = _dismissedSessionId = null;
      _rejectedScanSessionId = null;
      _endedBinCode = null;
      records = [];
      recoveries = [];
      bins = [];
      selectedBinId = null;
      _requestedBinCode = null;
      _limit = 30;
      hasMore = false;
      loading = busy = _refreshing = _refreshAgain = false;
      _refreshingQr = false;
      _actionError = null;
      readError = owner == null
          ? 'Please sign in to use Smart Bin disposal.'
          : null;
      _publish();
      if (_active && owner != null) unawaited(refresh());
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_active) return;
      if (remainingSeconds == 0 || currentSession?.sessionStatus != 'active') {
        _payload = null;
      }
      countdown.value = remainingSeconds;
      final depositEnded = depositCountdown.value != 0 && depositSeconds == 0;
      depositCountdown.value = depositSeconds;
      if (currentSession?.labelAt(now) != _lastSessionLabel ||
          waitingForBinAfterEnd != _lastWaitingForBin ||
          depositEnded) {
        _publish();
      }
      // Recovery for missed Realtime events and bin monitoring. This is a
      // data read, not a user-visible reload or a new QR session.
      if (++_ticks % 10 == 0) unawaited(refresh(background: true));
      if (_ticks % 2 == 0) unawaited(_checkRejectedQrScan());
    });
    setActive(active);
  }

  bool _isRejectedQr(DisposalQrSession? session) =>
      session != null &&
      !session.isDemo &&
      (session.sessionStatus == 'expired' ||
          (session.sessionStatus == 'active' && !session.usableAt(now)) ||
          (session.sessionStatus == 'failed' &&
              session.failureReason == 'cancelled'));

  Future<void> _checkRejectedQrScan({bool immediately = false}) async {
    final candidate = currentSession;
    final owner = store.userId;
    if (!stationActive ||
        owner == null ||
        _checkingRejectedScan ||
        rejectedQrScanned ||
        candidate == null ||
        !_isRejectedQr(candidate)) {
      return;
    }
    // Check promptly after closure, then use the regular refresh cadence.
    final closedAt = candidate.closedAt ?? candidate.expiredAt;
    if (!immediately &&
        _ticks % 10 != 0 &&
        now.difference(closedAt) >= const Duration(minutes: 2)) {
      return;
    }
    _checkingRejectedScan = true;
    try {
      final scanned = await store
          .rejectedQrScanned(candidate.qrSessionId)
          .timeout(const Duration(seconds: 6));
      if (scanned &&
          !_disposed &&
          stationActive &&
          owner == store.userId &&
          currentSession?.qrSessionId == candidate.qrSessionId) {
        _rejectedScanSessionId = candidate.qrSessionId;
        _publish();
      }
    } catch (_) {
      // Scan feedback is optional. The QR status still comes from the session row.
    } finally {
      _checkingRejectedScan = false;
    }
  }

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    _trusted = false;
    if (!active) {
      _visitSessionId = null;
      _requestedBinCode = null;
      if (_completion != null ||
          (!busy &&
              currentSession != null &&
              !_isRejectedQr(currentSession) &&
              !_canResume(currentSession, currentDisposal))) {
        _clearAttempt(dismiss: true);
      }
    }
    // A read started before suspension must not validate a QR on resume.
    // Mutating calls still finish, but their secret remains hidden off-screen.
    if (!active && _refreshing) {
      _version++;
      loading = _refreshing = _refreshAgain = false;
    }
    _publish();
    if (active) unawaited(refresh());
  }

  void requestBinSelection(String binCode) {
    if (store.userId == null || busy) return;
    _requestedBinCode = binCode;
    unawaited(refresh(background: true));
  }

  bool get _canSelectBin =>
      !busy &&
      _completion == null &&
      currentSession?.usableAt(now) != true &&
      !operationOpen;

  void selectBin(String? id) {
    if (!_canSelectBin) return;
    _requestedBinCode = null;
    _selectBin(id);
    _publish();
  }

  void _selectBin(String? id) {
    if (currentSession != null &&
        !_canResume(currentSession, currentDisposal)) {
      _clearAttempt(dismiss: true);
    }
    if (selectedBinId != id) _actionError = null;
    selectedBinId = id;
  }

  bool _valid(int version, String? owner) =>
      !_disposed && version == _version && owner == store.userId;

  // Dismissing a receipt changes only this screen. A subsequent authenticated
  // read may legitimately return the same QR as the user's most recent one.
  void _clearAttempt({bool dismiss = false}) {
    if (dismiss) _dismissedSessionId = currentSession?.qrSessionId;
    _currentSession = null;
    _visitSessionId = null;
    _completion = null;
    _qrExpiry?.cancel();
    _payload = null;
    selectedBinId = null;
    _actionError = null;
  }

  void disposeAnotherItem() {
    if (_completion == null) return;
    _clearAttempt(dismiss: true);
    _publish();
  }

  void observeStation(String sessionId, DisposalStationState state) {
    if (!_active ||
        _owner != store.userId ||
        currentSession?.qrSessionId != sessionId) {
      return;
    }
    final closedTimeout =
        state.stage == StationStage.expired &&
        currentSession?.closedAt != null &&
        !recoveries.any((recovery) => recovery.sessionId == sessionId);
    if (closedTimeout ||
        state.stage == StationStage.intakeEnded ||
        state.stage == StationStage.trayAttemptEnded ||
        state.stage == StationStage.mouseRejected ||
        state.pendingReason == 'tray_result_missing' ||
        state.stage == StationStage.reviewPending ||
        state.creditedBasis == 'admin_review' ||
        state.stage == StationStage.reviewApproved ||
        state.stage == StationStage.reviewRejected) {
      _clearAttempt(dismiss: true);
      _publish();
      _onChange();
      return;
    }
    if (_visitSessionId != sessionId || _completion != null) return;
    if (state.stage == StationStage.trayOpened ||
        state.stage == StationStage.mouseRewarded) {
      _completion = state;
      _publish();
    }
  }

  bool _isFinished(DisposalQrSession candidate, SmartBinDisposal? record) =>
      candidate.sessionStatus == 'used' &&
      (candidate.closedAt != null || record?.hasStationItem == true);

  bool _canResume(DisposalQrSession? candidate, SmartBinDisposal? record) {
    if (candidate == null) return false;
    if (recoveries.any((r) => r.sessionId == candidate.qrSessionId)) {
      return true;
    }
    if (record != null) {
      return record.disposalStatus == 'pending' && !record.submittedForReview;
    }
    return candidate.usableAt(now) ||
        (candidate.sessionStatus == 'used' &&
            candidate.closedAt == null &&
            (candidate.evidenceDeadline?.isAfter(now) ?? false));
  }

  void _presentSession(DisposalSnapshot snapshot, SmartBinDisposal? record) {
    final candidate = snapshot.session;
    final id = candidate?.qrSessionId;
    _endedBinCode = candidate?.failureReason == 'tray_not_received_ended'
        ? candidate?.binCode
        : null;
    final canResume = _canResume(candidate, record);
    final finishedFailure =
        candidate?.closedAt != null &&
        record?.disposalStatus == 'rejected' &&
        !canResume;
    final showRejectedQr =
        _isRejectedQr(candidate) &&
        (selectedBinId == null || selectedBinId == candidate?.binCode);
    if (candidate != null &&
        (id == _dismissedSessionId ||
            finishedFailure ||
            candidate.failureReason == 'intake_ended' ||
            candidate.failureReason == 'tray_result_review' ||
            record?.submittedForReview == true ||
            (!canResume && _visitSessionId != id && !showRejectedQr))) {
      // Preserve a new bin/item draft across background refreshes of history.
      if (currentSession?.qrSessionId == id) _clearAttempt();
      _currentSession = null;
      _completion = null;
      return;
    }
    if (currentSession?.qrSessionId != id) _completion = null;
    _currentSession = candidate;
    if (canResume) _visitSessionId = id;
  }

  Future<void> refresh({bool background = false}) async {
    if (_disposed || !_active || busy || _refreshing) return;
    final version = ++_version;
    final owner = store.userId;
    final previous = _viewData();
    _refreshing = true;
    loading = !background;
    if (loading) _publish();
    try {
      // Keep real bin selection usable even before the Phase 2A tables exist.
      final availableBins = await store.bins().timeout(
        const Duration(seconds: 15),
      );
      if (!_valid(version, owner)) return;
      bins = availableBins;
      if (!bins.any((bin) => bin.binCode == selectedBinId)) {
        selectedBinId = null;
      }
      final snapshot = await store
          .load(limit: _limit)
          .timeout(const Duration(seconds: 15));
      if (!_valid(version, owner)) return;
      final candidate = snapshot.session;
      final record = snapshot.records
          .where((r) => r.qrSessionId == candidate?.qrSessionId)
          .firstOrNull;
      DisposalStationState? receipt;
      // Realtime may report closure before the tray panel's next poll. Read
      // the actual receipt, including charger completions with no history row.
      if (candidate != null &&
          candidate.qrSessionId == _visitSessionId &&
          candidate.failureReason == null &&
          !candidate.isDemo &&
          candidate.verifiedDeviceId != null &&
          _completion == null &&
          _isFinished(candidate, record) &&
          (record == null || record.disposalStatus == 'accepted')) {
        receipt = await store
            .stationState(candidate.qrSessionId, includePhoto: false)
            .timeout(const Duration(seconds: 12));
        if (!_valid(version, owner)) return;
      }
      if (snapshot.session?.qrSessionId != currentSession?.qrSessionId ||
          snapshot.session?.usableAt(now) != true) {
        _payload = null;
      }
      recoveries = snapshot.recoveries;
      session = candidate;
      _presentSession(snapshot, record);
      records = snapshot.records;
      hasMore = snapshot.hasMore;
      if (currentSession?.usableAt(now) == true || operationOpen) {
        selectedBinId =
            bins.any((bin) => bin.binCode == currentSession!.binCode)
            ? currentSession!.binCode
            : null;
      }
      readError = null;
      _trusted = true;
      if (receipt != null) observeStation(candidate!.qrSessionId, receipt);
      final requestedBinCode = _requestedBinCode;
      _requestedBinCode = null;
      if (requestedBinCode != null &&
          _canSelectBin &&
          bins.any((bin) => bin.binCode == requestedBinCode)) {
        _selectBin(requestedBinCode);
      }
      if (_watchedCustomer != snapshot.customerId) {
        _changes?.cancel();
        _watchedCustomer = snapshot.customerId;
        _changes = store
            .changes(snapshot.customerId)
            .listen(
              (_) {
                _onChange();
              },
              onError: (Object _) {
                // A read confirms state even when Realtime is unavailable.
                _onChange();
              },
            );
      }
    } catch (failure) {
      if (!_valid(version, owner)) return;
      _trusted = false;
      _payload = null;
      readError = disposalErrorMessage(failure);
    } finally {
      if (_valid(version, owner)) {
        loading = _refreshing = false;
        if (!background || !listEquals(previous, _viewData())) _publish();
        unawaited(_checkRejectedQrScan(immediately: true));
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh(background: true));
        }
      }
    }
  }

  Future<void> create() async {
    if (!canCreate) return;
    final previousSession = currentSession;
    final previousPayload = qrPayload;
    _qrExpiry?.cancel();
    final version = ++_version;
    final owner = store.userId;
    // A mutation supersedes a background read; its late response must not
    // restore the previous session or discard the freshly issued secret.
    _refreshing = _refreshAgain = false;
    final requestTime = Stopwatch()..start();
    _refreshingQr = renewingQr;
    busy = true;
    _payload = null;
    _trusted = false;
    _actionError = null;
    _publish();
    var recheckPreviousQr = false;
    try {
      final issued = await store
          .create(selectedBinId!)
          .timeout(const Duration(seconds: 15));
      if (!_valid(version, owner)) return;
      session = _currentSession = issued.session;
      _rejectedScanSessionId = null;
      _visitSessionId = _active ? issued.session.qrSessionId : null;
      _dismissedSessionId = null;
      _completion = null;
      // Subtract the entire request duration conservatively. A slow network
      // must never lengthen a QR's server-issued lifetime.
      _serverTime = issued.serverTime.add(requestTime.elapsed);
      _receivedAt = _clock();
      _elapsed
        ..reset()
        ..start();
      _setQrPayload(issued.payload, issued.session.expiredAt);
    } catch (failure) {
      if (!_valid(version, owner)) return;
      _actionError = disposalErrorMessage(failure);
      // The rate-limit rejection happens before any existing QR is replaced.
      // A network failure can have an unknown outcome, so it cannot restore it.
      if (isDisposalQrRateLimit(failure) &&
          _active &&
          previousPayload != null &&
          previousSession != null &&
          currentSession?.qrSessionId == previousSession.qrSessionId &&
          previousSession.usableAt(now)) {
        _setQrPayload(previousPayload, previousSession.expiredAt);
        _actionError = 'Refresh limit reached. No new QR code was issued.';
        recheckPreviousQr = true;
      }
    } finally {
      if (_valid(version, owner)) {
        _refreshingQr = false;
        busy = false;
        _publish();
        if (recheckPreviousQr) unawaited(refresh(background: true));
      }
    }
  }

  void _setQrPayload(String payload, DateTime expiresAt) {
    _payload = payload;
    _trusted = true;
    // Expire the code even between periodic ticks or during a status read.
    _qrExpiry = Timer(expiresAt.difference(now), () {
      if (_payload == null) return;
      _payload = null;
      _publish();
    });
  }

  Future<void> cancel() async {
    if (!canCancel) return;
    final version = ++_version;
    final owner = store.userId;
    _refreshing = _refreshAgain = false;
    busy = true;
    _payload = null;
    _trusted = false;
    _actionError = null;
    _publish();
    try {
      await store
          .cancel(currentSession!.qrSessionId)
          .timeout(const Duration(seconds: 15));
      if (!_valid(version, owner)) return;
      // Never manufacture a cancelled state. Fetch the actual row.
      busy = false;
      await refresh();
    } catch (failure) {
      if (!_valid(version, owner)) return;
      _actionError = disposalErrorMessage(failure);
    } finally {
      if (_valid(version, owner)) {
        busy = false;
        _publish();
      }
    }
  }

  Future<void> loadMore() async {
    if (!hasMore || busy || _refreshing) return;
    _limit += 30;
    await refresh();
  }

  void _publish() {
    countdown.value = remainingSeconds;
    depositCountdown.value = depositSeconds;
    _lastSessionLabel = currentSession?.labelAt(now);
    _lastWaitingForBin = waitingForBinAfterEnd;
    notifyListeners();
  }

  void _onChange() {
    if (_refreshing) {
      // Coalesce events received while reading rather than losing a scan or
      // deposit update until the next fallback poll.
      _refreshAgain = true;
    } else {
      unawaited(refresh(background: true));
    }
  }

  // Compare values rather than newly decoded object identities. An unchanged
  // poll should not rebuild AppPage, repaint its QR or disturb scroll position.
  List<Object?> _viewData() => [
    selectedBinId,
    error,
    readError,
    hasMore,
    _trusted,
    waitingForBinAfterEnd,
    _completion?.stage,
    _payload,
    for (final r in recoveries)
      (r.sessionId, r.binCode, r.category, r.stage, r.createdAt),
    if (currentSession case final s?)
      (
        s.qrSessionId,
        s.customerId,
        s.binCode,
        s.declaredCategory,
        s.sessionStatus,
        s.expiredAt,
        s.createdAt,
        s.verifiedAt,
        s.verifiedDeviceId,
        s.verificationRequestId,
        s.evidenceDeadline,
        s.closedAt,
        s.failureReason,
      ),
    for (final b in bins)
      (
        b.binCode,
        b.binCode,
        b.fillLevel,
        b.status,
        b.lastUpdated,
        b.location.locationName,
        b.location.address,
        b.location.latitude,
        b.location.longitude,
      ),
    for (final r in records)
      (
        r.disposalId,
        r.customerId,
        r.binCode,
        r.qrSessionId,
        r.itemType,
        r.disposalStatus,
        r.failureReason,
        r.disposedAt,
        r.recordedByDeviceId,
        r.deviceEventId,
        r.verifiedAt,
        r.rewardPointsAwarded,
        r.rewardPointsReversed,
      ),
  ];

  @override
  void dispose() {
    _disposed = true;
    _version++;
    _payload = null;
    _timer?.cancel();
    _qrExpiry?.cancel();
    _auth?.cancel();
    _changes?.cancel();
    _elapsed.stop();
    countdown.dispose();
    depositCountdown.dispose();
    super.dispose();
  }
}
