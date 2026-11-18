import 'dart:async';
import 'package:flutter/foundation.dart';
import '../models/smart_bin_demo_data.dart';
import 'smart_bin_demo_store.dart';

class SmartBinDemoController extends ChangeNotifier {
  SmartBinDemoController(this.store) {
    _owner = store.userId;
    _auth = store.accountChanges.listen((owner) {
      if (_owner == owner) return;
      _owner = owner;
      _epoch++;
      data = null;
      payload = selectedCustomer = error = null;
      busy = loading = false;
      notifyListeners();
      unawaited(refresh());
    });
    _poll = Timer.periodic(
      const Duration(seconds: 10),
      (_) => refresh(silent: true),
    );
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_disposed && data?.session?.sessionStatus == 'active') {
        notifyListeners();
      }
    });
    unawaited(refresh());
  }
  final SmartBinDemoStore store;
  SmartBinDemoData? data;
  String? error, payload, selectedCustomer, _owner;
  bool busy = false, loading = false, _disposed = false;
  int _epoch = 0;
  late final StreamSubscription<String?> _auth;
  late final Timer _poll;
  late final Timer _ticker;
  final Stopwatch _elapsed = Stopwatch();
  DateTime get now => data?.serverTime.add(_elapsed.elapsed) ?? DateTime.now();
  void _accept(SmartBinDemoData value) {
    final priorSession = data?.session?.qrSessionId;
    data = value;
    _elapsed
      ..reset()
      ..start();
    if (value.qrPayload != null) {
      payload = value.qrPayload;
    } else if (!value.canUse ||
        value.session?.sessionStatus != 'active' ||
        priorSession != value.session?.qrSessionId) {
      payload = null;
    }
    if (value.isAdmin) selectedCustomer = value.customerId;
    error = null;
  }

  Future<void> refresh({bool silent = false, String? customerId}) async {
    if (_disposed || busy || loading) return;
    if (customerId != null) {
      selectedCustomer = customerId;
      data = null;
    }
    final epoch = ++_epoch;
    final owner = store.userId;
    loading = true;
    if (!silent) notifyListeners();
    try {
      final value = await store.load(customerId: selectedCustomer);
      if (_disposed || epoch != _epoch || owner != store.userId) return;
      _accept(value);
    } catch (e) {
      if (_disposed || epoch != _epoch) return;
      // Hide previously allowed data when switch/access/network checks fail.
      data = null;
      payload = null;
      error = smartBinDemoError(e);
    } finally {
      if (!_disposed && epoch == _epoch) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Future<bool> _run(Future<SmartBinDemoData> Function() action) async {
    if (_disposed || busy || store.userId == null) return false;
    final epoch = ++_epoch;
    final owner = store.userId;
    loading = false;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final value = await action();
      if (_disposed || epoch != _epoch || owner != store.userId) return false;
      _accept(value);
      return true;
    } catch (e) {
      if (!_disposed && epoch == _epoch) {
        error = smartBinDemoError(e);
        payload = null;
        data = null;
      }
      return false;
    } finally {
      if (!_disposed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  Future<bool> step(String action, [Map<String, dynamic> params = const {}]) =>
      _run(() => store.step(action, params));
  Future<bool> access(String email, bool enabled) =>
      _run(() => store.access(email, enabled));
  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _auth.cancel();
    _poll.cancel();
    _ticker.cancel();
    super.dispose();
  }
}
