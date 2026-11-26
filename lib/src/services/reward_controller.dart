import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import '../models/reward_data.dart';
import 'reward_store.dart';

class RewardController extends ChangeNotifier {
  RewardController(this.store) {
    _owner = store.userId;
    _auth = store.accountChanges.listen((id) {
      if (id == _owner) return;
      _owner = id;
      _epoch++;
      account = null;
      transactions = [];
      error = null;
      hasMore = false;
      newActivityAvailable = false;
      loading = false;
      _requestInFlight = false;
      _backendUnavailable = false;
      source = null;
      type = null;
      from = null;
      to = null;
      notifyListeners();
      unawaited(refresh());
    });
    // Reads use RPCs to avoid exposing internal ledger evidence through table
    // subscriptions. Poll only while this page is active; never replace content.
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (_active && !_requestInFlight && !_backendUnavailable) {
        unawaited(refresh(silent: true));
      }
    });
  }
  final RewardStore store;
  late final StreamSubscription<String?> _auth;
  late final Timer _timer;
  String? _owner;
  int _epoch = 0;
  bool _disposed = false, _active = true;
  bool _requestInFlight = false, _backendUnavailable = false;
  static const _readTimeout = Duration(seconds: 15);
  RewardAccount? account;
  List<RewardTransaction> transactions = [];
  bool loading = false, hasMore = false;
  bool newActivityAvailable = false;
  String? error, source, type;
  DateTime? from, to;
  void setActive(bool active) {
    _active = active;
  }

  Future<void> refresh({bool silent = false}) async {
    if (_disposed || (silent && _backendUnavailable)) return;
    if (_requestInFlight) {
      // A manual refresh can show progress for the current background request
      // without starting another request. Completion must clear that progress.
      if (!silent && !loading) {
        loading = true;
        error = null;
        notifyListeners();
      }
      return;
    }
    final epoch = ++_epoch;
    _requestInFlight = true;
    loading = !silent;
    if (!silent) {
      error = null;
      notifyListeners();
    }
    try {
      final wallet = await store.wallet().timeout(_readTimeout);
      if (_disposed || epoch != _epoch) return;
      final history = await store
          .history(
            wallet.rewardAccountId,
            source: source,
            type: type,
            from: from,
            to: to,
          )
          .timeout(_readTimeout);
      if (_disposed || epoch != _epoch) return;
      final preservePages = silent && transactions.length > 20;
      final historyChanged = !listEquals(
        transactions
            .take(preservePages ? 20 : transactions.length)
            .map((t) => t.rewardTransactionId)
            .toList(),
        history.rows.map((t) => t.rewardTransactionId).toList(),
      );
      final showNewActivity =
          preservePages && (newActivityAvailable || historyChanged);
      final itemDetailsChanged =
          !preservePages &&
          !listEquals(
            transactions
                .map(
                  (t) => (
                    t.disposalItemType,
                    t.marketplaceItems.join('\n'),
                    t.voucherTitle,
                  ),
                )
                .toList(),
            history.rows
                .map(
                  (t) => (
                    t.disposalItemType,
                    t.marketplaceItems.join('\n'),
                    t.voucherTitle,
                  ),
                )
                .toList(),
          );
      final changed =
          !listEquals(account?.pendingPurchases, wallet.pendingPurchases) ||
          account?.totalPoints != wallet.totalPoints ||
          account?.lifetimeEarnedPoints != wallet.lifetimeEarnedPoints ||
          account?.displayName != wallet.displayName ||
          account?.tierLevel != wallet.tierLevel ||
          account?.updatedAt != wallet.updatedAt ||
          error != null ||
          itemDetailsChanged ||
          showNewActivity != newActivityAvailable ||
          (!preservePages && (historyChanged || hasMore != history.hasMore));
      account = wallet;
      newActivityAvailable = showNewActivity;
      if (!preservePages) {
        transactions = history.rows;
        hasMore = history.hasMore;
      }
      error = null;
      final wasVisible = loading;
      loading = false;
      _requestInFlight = false;
      _backendUnavailable = false;
      if (wasVisible || changed) notifyListeners();
    } catch (e) {
      if (_disposed || epoch != _epoch) return;
      final wasVisible = loading;
      loading = false;
      _requestInFlight = false;
      _backendUnavailable =
          e is PostgrestException &&
          const ['PGRST202', 'PGRST205', '42P01', '42883'].contains(e.code);
      final nextError = _readError(e);
      final changed = error != nextError;
      error = nextError;
      if (wasVisible || changed) notifyListeners();
    }
  }

  Future<void> filter({
    String? source,
    String? type,
    DateTime? from,
    DateTime? to,
  }) async {
    _epoch++;
    loading = false;
    _requestInFlight = false;
    this.source = source;
    this.type = type;
    this.from = from;
    this.to = to;
    transactions = [];
    hasMore = false;
    await refresh();
  }

  Future<void> more() async {
    if (_disposed ||
        _requestInFlight ||
        !hasMore ||
        account == null ||
        transactions.isEmpty) {
      return;
    }
    final epoch = _epoch;
    loading = true;
    _requestInFlight = true;
    error = null;
    notifyListeners();
    try {
      final page = await store
          .history(
            account!.rewardAccountId,
            before: transactions.last,
            source: source,
            type: type,
            from: from,
            to: to,
          )
          .timeout(_readTimeout);
      if (_disposed || epoch != _epoch) return;
      final seen = transactions.map((t) => t.rewardTransactionId).toSet();
      transactions = [
        ...transactions,
        ...page.rows.where((t) => seen.add(t.rewardTransactionId)),
      ];
      hasMore = page.hasMore;
    } catch (e) {
      if (!_disposed && epoch == _epoch) error = _readError(e);
    }
    if (!_disposed && epoch == _epoch) {
      loading = false;
      _requestInFlight = false;
      notifyListeners();
    }
  }

  String _readError(Object error) => error is TimeoutException
      ? 'Loading rewards took too long. Please try again.'
      : rewardErrorMessage(error);

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    _timer.cancel();
    _auth.cancel();
    super.dispose();
  }
}
