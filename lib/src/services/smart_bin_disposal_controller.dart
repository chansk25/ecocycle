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
  String? _endedBinCode;
  DisposalItemCategory? _draftCategory;
  String? selectedBinId, readError, _actionError;
  String? _requestedBinId, binSelectionNotice;
  String? get actionError => _actionError;
  String? get error => _actionError ?? readError;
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

  bool get categoryLocked =>
      operationOpen ||
      (currentSession?.usableAt(now) == true &&
          currentSession?.declaredCategory != null);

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

  DisposalItemCategory? get selectedCategory => categoryLocked
      ? currentSession?.declaredCategory
      : _draftCategory ??
            (renewingQr ? currentSession?.declaredCategory : null);

  bool get canCreate =>
      !busy &&
      !loading &&
      _completion == null &&
      store.userId != null &&
      selectedBinId != null &&
      selectedCategory != null &&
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
      _endedBinCode = null;
      _draftCategory = null;
      records = [];
      recoveries = [];
      bins = [];
      selectedBinId = null;
      _requestedBinId = binSelectionNotice = null;
      _limit = 30;
      hasMore = false;
      loading = busy = _refreshing = _refreshAgain = false;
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
      if (currentSession?.labelAt(now) != _lastSessionLabel ||
          waitingForBinAfterEnd != _lastWaitingForBin) {
        _publish();
      }
      // Recovery for missed Realtime events and bin monitoring. This is a
      // data read, not a user-visible reload or a new QR session.
      if (++_ticks % 10 == 0) unawaited(refresh(background: true));
    });
    setActive(active);
  }

  void setActive(bool active) {
    if (_active == active) return;
    _active = active;
    _trusted = false;
    if (!active) {
      _visitSessionId = null;
      if (_completion != null ||
          (!busy &&
              currentSession != null &&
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

  void selectBin(String? id) {
    if (busy ||
        _completion != null ||
        currentSession?.usableAt(now) == true ||
        operationOpen) {
      return;
    }
    _selectAvailableBin(id);
    _publish();
  }

  void _selectAvailableBin(String? id) {
    if (currentSession != null &&
        !_canResume(currentSession, currentDisposal)) {
      final category = selectedBinId == id ? selectedCategory : null;
      _clearAttempt(dismiss: true);
      _draftCategory = category;
    }
    if (selectedBinId != id) _actionError = null;
    selectedBinId = id;
    binSelectionNotice = null;
  }

  void selectCategory(DisposalItemCategory category) {
    if (busy ||
        _completion != null ||
        categoryLocked ||
        selectedCategory == category) {
      return;
    }
    _draftCategory = category;
    _actionError = null;
    _publish();
  }

  /// A navigation request selects only after the authenticated snapshot is read.
  /// It never creates a QR or replaces an ongoing disposal authorization.
  void requestBin(String? id) {
    if (_disposed || id == null) return;
    _requestedBinId = id;
    if (_resolveRequestedBin()) _publish();
  }

  bool _resolveRequestedBin() {
    final id = _requestedBinId;
    if (id == null || !_active || loading || _refreshing || busy) return false;
    _requestedBinId = null;
    binSelectionNotice = null;
    if (store.userId == null) return true;
    if (currentSession?.usableAt(now) == true || operationOpen) {
      if (currentSession!.binCode != id) {
        binSelectionNotice =
            'You already have a disposal session at another bin. Finish or cancel that session before selecting a different bin.';
      }
    } else if (bins.any((bin) => bin.binCode == id)) {
      _selectAvailableBin(id);
      _actionError = null;
    } else {
      binSelectionNotice =
          'This bin could not be selected. Reload the bin list or choose another bin.';
    }
    return true;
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
    _draftCategory = null;
    _actionError = null;
    binSelectionNotice = null;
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
    if (state.stage == StationStage.intakeEnded ||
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
    if (record != null) {
      return record.disposalStatus == 'pending' && !record.submittedForReview;
    }
    return candidate.usableAt(now) ||
        (candidate.sessionStatus == 'used' &&
            candidate.closedAt == null &&
            (candidate.evidenceDeadline?.isAfter(now) ?? false)) ||
        recoveries.any((r) => r.sessionId == candidate.qrSessionId);
  }

  void _presentSession(DisposalSnapshot snapshot, SmartBinDisposal? record) {
    final candidate = snapshot.session;
    final id = candidate?.qrSessionId;
    _endedBinCode = candidate?.failureReason == 'tray_not_received_ended'
        ? candidate?.binCode
        : null;
    final canResume = _canResume(candidate, record);
    if (candidate != null &&
        (id == _dismissedSessionId ||
            candidate.failureReason == 'intake_ended' ||
            candidate.failureReason == 'tray_result_review' ||
            record?.submittedForReview == true ||
            (!canResume && _visitSessionId != id))) {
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
      if (categoryLocked) _draftCategory = null;
      records = snapshot.records;
      hasMore = snapshot.hasMore;
      if (currentSession?.usableAt(now) == true || operationOpen) {
        selectedBinId =
            bins.any((bin) => bin.binCode == currentSession!.binCode)
            ? currentSession!.binCode
            : null;
      } else if (currentSession?.failureReason == 'tray_not_received_ended' &&
          bins.any((b) => b.binCode == currentSession!.binCode)) {
        selectedBinId ??= currentSession!.binCode;
        if (selectedBinId == currentSession!.binCode) {
          _draftCategory ??= currentSession!.declaredCategory;
        }
      }
      readError = null;
      _trusted = true;
      if (receipt != null) observeStation(candidate!.qrSessionId, receipt);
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
        _resolveRequestedBin();
        if (!background || !listEquals(previous, _viewData())) _publish();
        if (_refreshAgain) {
          _refreshAgain = false;
          unawaited(refresh(background: true));
        }
      }
    }
  }

  Future<void> create() async {
    if (!canCreate) return;
    _qrExpiry?.cancel();
    final version = ++_version;
    final owner = store.userId;
    // A mutation supersedes a background read; its late response must not
    // restore the previous session or discard the freshly issued secret.
    _refreshing = _refreshAgain = false;
    final requestTime = Stopwatch()..start();
    busy = true;
    _payload = null;
    _trusted = false;
    _actionError = null;
    _publish();
    try {
      final issued = await store
          .create(selectedBinId!, selectedCategory!)
          .timeout(const Duration(seconds: 15));
      if (!_valid(version, owner)) return;
      session = _currentSession = issued.session;
      _visitSessionId = _active ? issued.session.qrSessionId : null;
      _dismissedSessionId = null;
      _completion = null;
      _draftCategory = null;
      // Subtract the entire request duration conservatively. A slow network
      // must never lengthen a QR's server-issued lifetime.
      _serverTime = issued.serverTime.add(requestTime.elapsed);
      _receivedAt = _clock();
      _elapsed
        ..reset()
        ..start();
      _payload = issued.payload;
      _trusted = true;
      // Remove the inline and full-screen code at the server deadline,
      // even between periodic ticks or while a status read is outstanding.
      _qrExpiry = Timer(issued.session.expiredAt.difference(now), () {
        if (_payload == null) return;
        _payload = null;
        _publish();
      });
    } catch (failure) {
      if (!_valid(version, owner)) return;
      _actionError = disposalErrorMessage(failure);
    } finally {
      if (_valid(version, owner)) {
        busy = false;
        _resolveRequestedBin();
        _publish();
      }
    }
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
        _resolveRequestedBin();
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
    selectedCategory,
    binSelectionNotice,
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
        r.submittedForReview,
        r.disposedAt,
        r.recordedByDeviceId,
        r.deviceEventId,
        r.verifiedAt,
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
    super.dispose();
  }
}
