import 'dart:async';
import 'package:flutter/foundation.dart';
import 'smart_bin_admin_store.dart';

/// Keeps searches, pages and existing rows stable during background updates.
class SmartBinAdminController extends ChangeNotifier {
  SmartBinAdminController(
    this.store,
    this.section, {
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       sort = _defaultSort(section),
       owner = store.userId {
    _auth = store.accountChanges.listen((id) {
      if (id == owner) return;
      owner = id;
      _epoch++;
      _events?.cancel();
      _debounce?.cancel();
      rows = [];
      _clearConnections();
      hasMore = false;
      loaded = false;
      loading = false;
      showLoading = false;
      _pending = false;
      offset = 0;
      search = '';
      status = 'all';
      period = 'all';
      sort = _defaultSort(section);
      accessDenied = id == null;
      error = null;
      notifyListeners();
      _watch();
      unawaited(refresh());
    });
    _watch();
    _poll = Timer.periodic(const Duration(seconds: 15), (_) {
      _pollTicks++;
      if (section == SmartBinAdminSection.bins || _pollTicks % 4 == 0) {
        unawaited(refresh(silent: true));
      }
    });
    _expiry = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = _connectionStates;
      if (!mapEquals(current, _lastConnections)) {
        _lastConnections = current;
        notifyListeners();
      }
    });
    unawaited(refresh());
  }

  final SmartBinAdminStore store;
  final DateTime Function() _clock;
  final Stopwatch _connectionElapsed = Stopwatch();
  SmartBinConnectionSnapshot? _connections;
  DateTime? _connectionsReceivedAt;
  Map<String, bool> _lastConnections = {};
  bool connectionsUnavailable = false;
  bool lifecycleAvailable = false;
  Set<String> deletableCodes = {};
  int _pollTicks = 0;

  bool? connected(String code) {
    final snapshot = _connections;
    final receivedAt = _connectionsReceivedAt;
    if (snapshot == null ||
        receivedAt == null ||
        !snapshot.deadlines.containsKey(code)) {
      return null;
    }
    final deadline = snapshot.deadlines[code];
    if (deadline == null) return false;
    final wallElapsed = _clock().difference(receivedAt);
    final elapsed = wallElapsed > _connectionElapsed.elapsed
        ? wallElapsed
        : _connectionElapsed.elapsed;
    final now = snapshot.serverTime.add(snapshot.responseDelay).add(elapsed);
    return now.isBefore(deadline);
  }

  Map<String, bool> get _connectionStates => {
    for (final code in _connections?.deadlines.keys ?? <String>[])
      code: connected(code)!,
  };

  void _clearConnections() {
    lifecycleAvailable = false;
    deletableCodes = {};
    _connections = null;
    _connectionsReceivedAt = null;
    _connectionElapsed.reset();
    _connectionElapsed.stop();
    _lastConnections = {};
    connectionsUnavailable = false;
  }

  SmartBinAdminSection section;
  String? owner, error;
  String search = '', status = 'all', period = 'all';
  String sort;

  static String _defaultSort(SmartBinAdminSection section) => switch (section) {
    SmartBinAdminSection.bins => 'name_asc',
    SmartBinAdminSection.disposals => 'recorded_desc',
    SmartBinAdminSection.sessions => 'code_asc',
  };
  int offset = 0;
  List<Object> rows = [];
  bool loaded = false, loading = false, hasMore = false, accessDenied = false;
  bool showLoading = false;
  int _epoch = 0;
  bool _disposed = false, _pending = false;
  late StreamSubscription<String?> _auth;
  StreamSubscription<void>? _events;
  Timer? _debounce, _poll, _expiry;

  void _watch() {
    if (owner == null) return;
    _events = store.changes().listen(
      (_) => _schedule(),
      onError: (Object e) {
        if (smartBinAdminAccessDenied(e)) {
          _epoch++;
          rows = [];
          _clearConnections();
          hasMore = false;
          loading = false;
          showLoading = false;
          accessDenied = true;
          error = smartBinAdminError(e);
          notifyListeners();
        }
        // Silent polling also recovers missed Realtime messages.
      },
    );
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => refresh(silent: true),
    );
  }

  void filter({
    String? search,
    String? status,
    String? sort,
    String? period,
    SmartBinAdminSection? section,
  }) {
    _epoch++;
    this.search = section != null ? '' : (search ?? this.search);
    this.status = section != null ? 'all' : (status ?? this.status);
    this.period = section != null ? 'all' : (period ?? this.period);
    this.sort = section != null ? _defaultSort(section) : (sort ?? this.sort);
    this.section = section ?? this.section;
    offset = 0;
    rows = [];
    _clearConnections();
    hasMore = false;
    loaded = false;
    loading = false;
    showLoading = false;
    _pending = false;
    error = null;
    notifyListeners();
    _schedule();
  }

  void page(int value) {
    if (value < 0) return;
    _epoch++;
    offset = value;
    loading = false;
    _pending = false;
    rows = [];
    _clearConnections();
    loaded = false;
    unawaited(refresh());
  }

  Future<void> refresh({bool silent = false}) async {
    if (_disposed) return;
    if (loading) {
      _pending = true;
      return;
    }
    final request = ++_epoch;
    loading = true;
    showLoading = !silent || !loaded;
    if (!silent) error = null;
    // Silent refresh never replaces rows with a loading screen/spinner.
    if (!silent || !loaded) notifyListeners();
    try {
      final result = await store.load(
        section,
        search: search,
        status: status,
        sort: sort,
        period: period,
        offset: offset,
      );
      if (_disposed || request != _epoch || owner != store.userId) return;
      rows = result.rows;
      _connections = result.connections;
      _connectionsReceivedAt = _clock();
      _connectionElapsed.reset();
      _connectionElapsed.start();
      connectionsUnavailable = result.connectionsUnavailable;
      lifecycleAvailable = result.lifecycleAvailable;
      deletableCodes = result.deletableCodes;
      _lastConnections = _connectionStates;
      hasMore = result.hasMore;
      loaded = true;
      accessDenied = false;
      error = null;
    } catch (e) {
      if (_disposed || request != _epoch) return;
      error = smartBinAdminError(e);
      if (smartBinAdminAccessDenied(e)) {
        accessDenied = true;
        rows = [];
        _clearConnections();
        hasMore = false;
      }
    } finally {
      if (!_disposed && request == _epoch) {
        loading = false;
        showLoading = false;
        notifyListeners();
        if (_pending) {
          _pending = false;
          _schedule();
        }
      }
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch++;
    _auth.cancel();
    _events?.cancel();
    _debounce?.cancel();
    _poll?.cancel();
    _expiry?.cancel();
    _connectionElapsed.stop();
    super.dispose();
  }
}
