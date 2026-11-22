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
  bool _refreshing = false, _refreshAgain = false;
  StreamSubscription<String?>? _auth;
  StreamSubscription<void>? _changes;
  Timer? _timer, _qrExpiry;
  String? _owner, _watchedCustomer, _payload, _currentSessionId;
  DateTime? _serverTime, _receivedAt;
  bool _disposed = false, _active = false, _trusted = false;
  int _version = 0, _ticks = 0, _limit = 30;

  List<DisposalBin> bins = [];
  List<SmartBinDisposal> records = [];
  DisposalQrSession? session;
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
    final milliseconds = session?.expiredAt.difference(now).inMilliseconds ?? 0;
    return milliseconds <= 0 ? 0 : (milliseconds / 1000).ceil();
  }

  String? get qrPayload =>
      _active && _trusted && !busy && session?.usableAt(now) == true
      ? _payload
      : null;

  bool get stationActive =>
      _active && _trusted && !busy && _owner == store.userId;

  bool get operationOpen =>
      session?.sessionStatus == 'used' &&
      session?.closedAt == null &&
      (session?.evidenceDeadline?.isAfter(now) ?? false);

  bool get categoryLocked =>
      operationOpen ||
      (session?.usableAt(now) == true && session?.declaredCategory != null);

  bool get renewingQr =>
      session?.binCode == selectedBinId &&
      (session?.sessionStatus == 'active' ||
          session?.sessionStatus == 'expired');

  DisposalItemCategory? get selectedCategory => categoryLocked
      ? session?.declaredCategory
      : _draftCategory ?? (renewingQr ? session?.declaredCategory : null);

  bool get canCreate =>
      !busy &&
      !loading &&
      store.userId != null &&
      selectedBinId != null &&
      selectedCategory != null &&
      !operationOpen;

  bool get canCancel =>
      !busy && !loading && currentSession?.sessionStatus == 'active';

  /// Completed sessions stay in history. Only a resumed or newly started
  /// workflow (including its result during this visit) occupies the QR card.
  DisposalQrSession? get currentSession =>
      session?.qrSessionId == _currentSessionId ? session : null;

  bool _canResume(DisposalQrSession? value, List<SmartBinDisposal> history) {
    if (value == null) return false;
    final record = history
        .where((r) => r.qrSessionId == value.qrSessionId)
        .firstOrNull;
    if (record != null) return record.disposalStatus == 'pending';
    return value.usableAt(now) ||
        (value.sessionStatus == 'used' &&
            value.closedAt == null &&
            (value.evidenceDeadline?.isAfter(now) ?? false));
  }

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
      session = null;
      _currentSessionId = null;
      _draftCategory = null;
      records = [];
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
      if (remainingSeconds == 0 || session?.sessionStatus != 'active') {
        _payload = null;
      }
      countdown.value = remainingSeconds;
      if (session?.labelAt(now) != _lastSessionLabel) {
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
    if (!active &&
        !busy &&
        currentSession != null &&
        !_canResume(session, records)) {
      selectedBinId = null;
    }
    // Every visit revalidates what can still be resumed. A result that arrived
    // while away belongs in history, rather than becoming the new QR prompt.
    _currentSessionId = null;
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
    if (busy || session?.usableAt(now) == true || operationOpen) return;
    if (selectedBinId != id) _actionError = null;
    selectedBinId = id;
    if (!_canResume(session, records)) _currentSessionId = null;
    binSelectionNotice = null;
    _publish();
  }

  void selectCategory(DisposalItemCategory category) {
    if (busy || categoryLocked || selectedCategory == category) return;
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
    if (session?.usableAt(now) == true || operationOpen) {
      if (session!.binCode != id) {
        binSelectionNotice =
            'You already have a disposal session at another bin. Finish or cancel that session before selecting a different bin.';
      }
    } else if (bins.any((bin) => bin.binCode == id)) {
      selectedBinId = id;
      if (!_canResume(session, records)) _currentSessionId = null;
      _actionError = null;
    } else {
      binSelectionNotice =
          'This bin could not be selected. Reload the bin list or choose another bin.';
    }
    return true;
  }

  bool _valid(int version, String? owner) =>
      !_disposed && version == _version && owner == store.userId;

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
      if (snapshot.session?.qrSessionId != session?.qrSessionId ||
          snapshot.session?.usableAt(now) != true) {
        _payload = null;
      }
      session = snapshot.session;
      if (categoryLocked) _draftCategory = null;
      records = snapshot.records;
      if (session?.qrSessionId != _currentSessionId) {
        _currentSessionId = _canResume(session, records)
            ? session?.qrSessionId
            : null;
      }
      hasMore = snapshot.hasMore;
      if (session?.usableAt(now) == true || operationOpen) {
        selectedBinId = bins.any((bin) => bin.binCode == session!.binCode)
            ? session!.binCode
            : null;
      }
      readError = null;
      _trusted = true;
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
      session = issued.session;
      _currentSessionId = issued.session.qrSessionId;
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
          .cancel(session!.qrSessionId)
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
    _lastSessionLabel = session?.labelAt(now);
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
    _currentSessionId,
    selectedBinId,
    selectedCategory,
    binSelectionNotice,
    error,
    readError,
    hasMore,
    _trusted,
    _payload,
    if (session case final s?)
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
