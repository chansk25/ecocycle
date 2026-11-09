import 'package:flutter/foundation.dart';

/// Tracks manual reloads of the currently mounted bin views.
class SmartBinRefreshController extends ChangeNotifier {
  final _reloaders = <AsyncCallback>{};
  bool _refreshing = false, _disposed = false;
  bool get refreshing => _refreshing;

  void register(AsyncCallback reload) => _reloaders.add(reload);
  void unregister(AsyncCallback reload) => _reloaders.remove(reload);

  Future<void> refresh() async {
    if (_refreshing || _disposed) return;
    _refreshing = true;
    notifyListeners();
    try {
      await Future.wait(_reloaders.toList().map((reload) => reload()));
    } finally {
      _refreshing = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _reloaders.clear();
    super.dispose();
  }
}
