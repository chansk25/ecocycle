import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/home_collection_data.dart';
import 'home_collection_store.dart';

/// One live subscription, with an explicit refresh that retains the last
/// successful result. Refresh taps share one request until it settles.
class CollectionJobsController extends ChangeNotifier {
  CollectionJobsController(this.store) {
    _subscription = store.watchJobs().listen(
      (value) {
        if (_refresh != null || _disposed) return;
        jobs = value;
        loading = false;
        error = null;
        notifyListeners();
      },
      onError: (Object failure) {
        if (_refresh != null || _disposed) return;
        error = failure;
        loading = false;
        notifyListeners();
      },
    );
  }

  final HomeCollectionStore store;
  late final StreamSubscription<List<CollectionJob>> _subscription;
  List<CollectionJob>? jobs;
  Object? error;
  bool loading = true;
  bool _disposed = false;
  Future<void>? _refresh;

  Future<void> refresh() {
    if (_refresh case final pending?) return pending;
    final completion = Completer<void>();
    _refresh = completion.future;
    loading = true;
    error = null;
    notifyListeners();
    _load(completion);
    return completion.future;
  }

  /// A write may finish while an older refresh is still reading. Wait for
  /// that request, then fetch a result that includes the completed write.
  Future<void> refreshAfterChange() async {
    if (_refresh case final pending?) await pending;
    if (!_disposed) await refresh();
  }

  Future<void> _load(Completer<void> completion) async {
    try {
      final value = await store.loadJobs();
      if (!_disposed) jobs = value;
    } catch (failure) {
      if (!_disposed) error = failure;
    } finally {
      _refresh = null;
      if (!_disposed) {
        loading = false;
        notifyListeners();
      }
      completion.complete();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription.cancel();
    super.dispose();
  }
}
