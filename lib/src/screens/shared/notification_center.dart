import 'package:ecocycle/src/widgets/app_notice.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/notification_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/notification_store.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/motion.dart';
import 'notification_destinations.dart';

/// Bell with an unread count. Opens the notification center.
class NotificationBell extends StatefulWidget {
  const NotificationBell({
    super.key,
    this.store,
    this.color,
    this.admin = false,
  });
  final bool admin;

  final NotificationStore? store;
  final Color? color;

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell>
    with WidgetsBindingObserver {
  NotificationStore? _store;
  StreamSubscription<List<AppNotification>>? _subscription;
  int _unread = 0, _epoch = 0;
  StreamSubscription<String?>? _auth;
  Timer? _syncTimer;
  bool _foreground = true, _syncing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bind();
    _syncTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (_foreground) unawaited(_sync());
    });
  }

  void _bind() {
    _auth?.cancel();
    try {
      _store =
          widget.store ?? SupabaseNotificationStore(Supabase.instance.client);
    } catch (_) {
      // Supabase is not initialised (widget tests and previews).
      _store = null;
    }
    final source = _store;
    if (source case NotificationAccountSource accountSource) {
      _auth = accountSource.notificationAccountChanges.listen((_) {
        _epoch++;
        if (mounted) setState(() => _unread = 0);
        _listen();
        unawaited(_sync());
      });
    }
    _listen();
    unawaited(_sync());
  }

  @override
  void didUpdateWidget(NotificationBell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.store != widget.store) {
      _unread = 0;
      _bind();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _listen();
      unawaited(_sync());
    }
  }

  Future<void> _sync() async {
    if (_syncing || _store == null) return;
    _syncing = true;
    try {
      await _store!.syncReminders();
    } catch (_) {
      /* A failed reminder sync does not hide stored alerts. */
    } finally {
      _syncing = false;
    }
  }

  void _listen() {
    final request = ++_epoch;
    _subscription?.cancel();
    final store = _store;
    if (store == null) return;
    try {
      _subscription = store.watch().listen(
        (rows) {
          if (mounted && request == _epoch) {
            setState(() => _unread = rows.where((row) => row.unread).length);
          }
        },
        // A missing migration or a dropped connection hides the count only.
        onError: (Object _) {
          if (mounted && request == _epoch) setState(() => _unread = 0);
        },
      );
    } catch (_) {
      _subscription = null;
    }
  }

  @override
  void dispose() {
    _epoch++;
    _auth?.cancel();
    _syncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _open() async {
    final store = _store;
    if (store == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) =>
            NotificationCenterPage(store: store, admin: widget.admin),
      ),
    );
    // Realtime may have paused while the page was open.
    if (mounted) _listen();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _unread == 0 ? 'Notifications' : 'Notifications, $_unread unread',
    onPressed: _open,
    icon: Badge(
      isLabelVisible: _unread > 0,
      backgroundColor: context.colors.red,
      textColor: Theme.of(context).colorScheme.onError,
      label: Text(_unread > 99 ? '99+' : '$_unread'),
      child: Icon(AppIcons.bell, color: widget.color ?? context.colors.ink),
    ),
  );
}

class NotificationCenterPage extends StatefulWidget {
  const NotificationCenterPage({
    super.key,
    required this.store,
    this.admin = false,
    this.onOpen,
  });
  final bool admin;
  final Future<void> Function(BuildContext, AppNotification)? onOpen;

  final NotificationStore store;

  @override
  State<NotificationCenterPage> createState() => _NotificationCenterPageState();
}

class _NotificationCenterPageState extends State<NotificationCenterPage> {
  StreamSubscription<List<AppNotification>>? _subscription;
  List<AppNotification>? _rows;
  Object? _error;
  bool _loading = false;
  Completer<void>? _refreshed;
  String _filter = 'all';
  final _readHere = <String>{};
  StreamSubscription<String?>? _auth;
  int _epoch = 0;
  bool _opening = false;

  static const _filters = [
    ('all', 'All'),
    ('smart_bin', 'Smart Bin'),
    ('collection', 'Collection'),
    ('market', 'Market'),
    ('reward', 'Reward'),
    ('announcement', 'Notices'),
  ];

  @override
  void initState() {
    super.initState();
    final source = widget.store;
    if (source case NotificationAccountSource accountSource) {
      _auth = accountSource.notificationAccountChanges.listen((_) {
        _epoch++;
        _subscription?.cancel();
        if (_refreshed != null && !_refreshed!.isCompleted) {
          _refreshed!.complete();
        }
        _loading = false;
        setState(() {
          _rows = null;
          _error = null;
          _readHere.clear();
          _filter = 'all';
        });
        unawaited(_refresh());
      });
    }
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (_loading) {
      await _refreshed?.future;
      return;
    }
    final request = ++_epoch;
    final refreshed = Completer<void>();
    _refreshed = refreshed;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // Cancelling stops delivery immediately. Network channel cleanup can
      // finish later; it must not hold up the replacement subscription.
      unawaited(_subscription?.cancel());
      // A new watch performs a fresh query and continues receiving realtime.
      // Keep the last rows, chosen filter and optimistic read state visible.
      _subscription = widget.store.watch().listen(
        (rows) {
          if (!mounted || request != _epoch) return;
          setState(() {
            _rows = rows;
            _error = null;
          });
          if (!refreshed.isCompleted) refreshed.complete();
        },
        onError: (Object error) {
          if (!mounted || request != _epoch) return;
          setState(() => _error = error);
          if (!refreshed.isCompleted) refreshed.complete();
        },
        onDone: () {
          if (!refreshed.isCompleted) refreshed.complete();
        },
      );
      await refreshed.future.timeout(const Duration(seconds: 30));
    } catch (error) {
      if (mounted && request == _epoch) setState(() => _error = error);
    } finally {
      if (mounted && request == _epoch) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _epoch++;
    _auth?.cancel();
    unawaited(_subscription?.cancel());
    final refreshed = _refreshed;
    if (refreshed != null && !refreshed.isCompleted) refreshed.complete();
    super.dispose();
  }

  bool _isUnread(AppNotification row) =>
      row.unread && !_readHere.contains(row.id);

  Future<bool> _markRead(AppNotification row) async {
    if (!_isUnread(row)) return true;
    final request = _epoch;
    setState(() => _readHere.add(row.id));
    try {
      await widget.store.markRead([row.id]);
      return mounted && request == _epoch;
    } catch (error) {
      if (!mounted || request != _epoch) return false;
      setState(() => _readHere.remove(row.id));
      _message(notificationErrorMessage(error));
      return false;
    }
  }

  Future<void> _openRelated(AppNotification row) async {
    if (_opening) return;
    final request = _epoch;
    _opening = true;
    try {
      if (!await _markRead(row) || !mounted || request != _epoch) return;
      await (widget.onOpen ??
          (context, row) => openNotificationDestination(
            context,
            row,
            admin: widget.admin,
          ))(context, row);
    } catch (_) {
      if (mounted) {
        _message(
          'This record is unavailable. It may have been removed or your access changed.',
        );
      }
    } finally {
      _opening = false;
    }
  }

  Future<void> _markAll(List<AppNotification> rows) async {
    final unread = rows.where(_isUnread).map((row) => row.id).toList();
    if (unread.isEmpty) return;
    final request = _epoch;
    setState(() => _readHere.addAll(unread));
    try {
      await widget.store.markAllRead();
    } catch (error) {
      if (!mounted || request != _epoch) return;
      setState(() => _readHere.removeAll(unread));
      _message(notificationErrorMessage(error));
    }
  }

  void _message(String text) => AppNotice.show(
    context,
    text,
    title: 'Notification action unsuccessful',
    kind: NoticeKind.error,
  );

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <AppNotification>[];
    final unread = rows.where(_isUnread).length;
    final visible = _filter == 'all'
        ? rows
        : rows.where((row) => row.category == _filter).toList();
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(
            tooltip: 'Refresh notifications',
            onPressed: _loading ? null : _refresh,
            icon: const Icon(AppIcons.refresh),
          ),
          if (unread > 0)
            TextButton.icon(
              onPressed: () => _markAll(rows),
              icon: const Icon(AppIcons.checkCircle, size: 18),
              label: const Text('Mark all read'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [context.colors.bgTop, context.colors.bg],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: [
                SizedBox(
                  height: 4,
                  child: _loading
                      ? const LinearProgressIndicator(
                          key: Key('notifications-loading'),
                        )
                      : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact =
                          constraints.maxWidth < 420 ||
                          MediaQuery.textScalerOf(context).scale(1) > 1.2;
                      final badge = StatusBadge(
                        unread == 0 ? 'All read' : '$unread new',
                        color: unread == 0
                            ? context.colors.muted
                            : AppColors.green,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ScreenTitle(
                            title: 'Notification Center',
                            subtitle:
                                'Smart Bin, collection, marketplace and reward alerts',
                            trailing: compact ? null : badge,
                          ),
                          if (compact)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: badge,
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(
                    children: [
                      for (final filter in _filters) ...[
                        ChoiceChip(
                          label: Text(filter.$2),
                          selected: _filter == filter.$1,
                          showCheckmark: false,
                          onSelected: (_) =>
                              setState(() => _filter = filter.$1),
                        ),
                        const SizedBox(width: 8),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ClipRect(
                    child: RefreshIndicator(
                      onRefresh: _refresh,
                      child: ScrollConfiguration(
                        behavior: ScrollConfiguration.of(
                          context,
                        ).copyWith(overscroll: false),
                        child: ListView.builder(
                          key: const PageStorageKey('notification-list'),
                          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
                          physics: const AlwaysScrollableScrollPhysics(
                            parent: ClampingScrollPhysics(),
                          ),
                          itemCount:
                              _error != null || _rows == null || visible.isEmpty
                              ? 1
                              : visible.length,
                          itemBuilder: (context, index) {
                            if (_error != null) {
                              return _NoticeState(
                                icon: AppIcons.error,
                                title: 'Notifications unavailable',
                                detail: notificationErrorMessage(_error!),
                                onRetry: _loading ? null : _refresh,
                              );
                            }
                            if (_rows == null && _loading) {
                              return const Padding(
                                padding: EdgeInsets.only(top: 40),
                                child: Center(
                                  child: CircularProgressIndicator(),
                                ),
                              );
                            }
                            if (visible.isEmpty) {
                              return _NoticeState(
                                icon: AppIcons.bell,
                                title: _filter == 'all'
                                    ? 'No notifications yet'
                                    : 'Nothing here yet',
                                detail:
                                    'Disposal results, bin alerts, rewards and other updates appear here.',
                              );
                            }
                            final row = visible[index];
                            return Padding(
                              key: ValueKey(row.id),
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _NotificationCard(
                                notification: row,
                                unread: _isUnread(row),
                                onTap: () =>
                                    notificationActionLabel(
                                          row,
                                          admin: widget.admin,
                                        ) ==
                                        null
                                    ? _markRead(row)
                                    : _openRelated(row),
                                actionLabel: notificationActionLabel(
                                  row,
                                  admin: widget.admin,
                                ),
                                onOpen: () => _openRelated(row),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.notification,
    required this.unread,
    required this.onTap,
    this.actionLabel,
    this.onOpen,
  });

  final String? actionLabel;
  final VoidCallback? onOpen;
  final AppNotification notification;
  final bool unread;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, color) = notificationIcon(notification);
    final subsystem = notification.category == 'announcement'
        ? announcementSubsystems[notification.subsystem]
        : null;
    return Pressable(
      onTap: onTap,
      shadow: const [],
      hoverShadow: const [],
      pressedShadow: const [],
      pressedScale: 1,
      color: unread ? context.colors.panel : context.colors.field,
      border: Border.all(
        color: unread ? color.withValues(alpha: 0.35) : context.colors.lineSoft,
      ),
      semanticLabel: notification.title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SoftIcon(icon: icon, color: color, size: 44),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          notification.title,
                          style: TextStyle(
                            color: context.colors.ink,
                            fontSize: 15,
                            fontWeight: unread
                                ? FontWeight.w900
                                : FontWeight.w700,
                          ),
                        ),
                      ),
                      if (unread)
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    notification.body,
                    style: TextStyle(
                      color: context.colors.muted,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                  if (actionLabel != null)
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: onOpen,
                      icon: const Icon(Icons.arrow_forward, size: 16),
                      label: Text(actionLabel!),
                    ),
                  const SizedBox(height: 7),
                  Text(
                    [
                      ?subsystem,
                      notificationTime(notification.createdAt),
                    ].join(' · '),
                    style: TextStyle(
                      color: context.colors.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoticeState extends StatelessWidget {
  const _NoticeState({
    required this.icon,
    required this.title,
    required this.detail,
    this.onRetry,
  });

  final IconData icon;
  final String title;
  final String detail;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 34),
    child: Column(
      children: [
        SoftIcon(icon: icon, color: AppColors.green, size: 64),
        const SizedBox(height: 12),
        Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 5),
        Text(
          detail,
          textAlign: TextAlign.center,
          style: TextStyle(color: context.colors.muted),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 10),
          TextButton.icon(
            onPressed: onRetry,
            icon: const Icon(AppIcons.refresh),
            label: const Text('Retry'),
          ),
        ],
      ],
    ),
  );
}

(IconData, Color) notificationIcon(AppNotification notification) =>
    switch (notification.eventKey) {
      'collector_assigned' ||
      'task_assigned' ||
      'task_reassigned' ||
      'collector_en_route' => (AppIcons.truck, AppColors.green),
      'collector_arrived' => (AppIcons.mapPin, AppColors.green),
      'booking_received' ||
      'booking_confirmed' ||
      'admin_new_booking' ||
      'admin_booking_changed' => (AppIcons.calendarEvent, AppColors.blue),
      'booking_declined' ||
      'task_cancelled' ||
      'admin_booking_cancelled' => (AppIcons.close, AppColors.red),
      'offer_ready' ||
      'offer_accepted' ||
      'offer_declined' => (AppIcons.priceCheck, AppColors.amber),
      'collection_completed' => (AppIcons.checkCircle, AppColors.green),
      'visit_report' ||
      'visit_report_closed' ||
      'admin_exception' => (AppIcons.report, AppColors.amber),
      'payout_paid' || 'admin_payout_due' => (AppIcons.wallet, AppColors.green),
      'wipe_certificate' => (AppIcons.shieldCheck, AppColors.green),
      'pickup_reminder' ||
      'collector_reminder' ||
      'quote_expiring' => (AppIcons.time, AppColors.blue),
      'order_paid' || 'admin_new_order' => (AppIcons.receipt, AppColors.green),
      'order_shipped' => (AppIcons.package, AppColors.purple),
      'order_delivered' => (AppIcons.shoppingBag, AppColors.green),
      'sb_disposal_accepted' ||
      'sb_disposal_reviewed' => (AppIcons.checkCircle, AppColors.green),
      'sb_disposal_rejected' ||
      'sb_deposit_missing' => (AppIcons.close, AppColors.red),
      'sb_bin_full' || 'sb_bin_disconnected' => (AppIcons.trash, AppColors.red),
      'sb_bin_almost_full' ||
      'sb_pending_disposal' ||
      'sb_reward_missing' => (AppIcons.report, AppColors.amber),
      'sb_bin_space' || 'sb_bin_connected' => (AppIcons.trash, AppColors.green),
      'rw_points_earned' ||
      'rw_points_corrected' => (AppIcons.wallet, AppColors.green),
      'rw_tier_changed' => (AppIcons.gift, AppColors.purple),
      'rw_voucher_expiring' => (AppIcons.time, AppColors.amber),
      'rw_voucher_expired' ||
      'rw_voucher_cancelled' ||
      'rw_voucher_stock' => (AppIcons.gift, AppColors.red),
      'rw_voucher_redeemed' ||
      'rw_voucher_used' ||
      'rw_voucher_restored' => (AppIcons.gift, AppColors.green),
      'announcement' => (AppIcons.broadcast, AppColors.purple),
      _ => (AppIcons.bell, AppColors.green),
    };

String notificationTime(DateTime at, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(at);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
  if (diff.inHours < 24) return '${diff.inHours} h ago';
  if (diff.inHours < 48) return 'Yesterday';
  return formatDay(at, withYear: at.year != current.year);
}
