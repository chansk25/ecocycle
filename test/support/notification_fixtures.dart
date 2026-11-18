import 'dart:async';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/services/notification_store.dart';

class NotificationFixture
    implements NotificationStore, NotificationAccountSource {
  final accounts = StreamController<String?>.broadcast(sync: true);
  final streams = <StreamController<List<AppNotification>>>[];
  final read = <String>[];
  List<AppNotification> rows = [];
  @override
  String? notificationUserId = 'customer-a';
  @override
  Stream<String?> get notificationAccountChanges => accounts.stream;
  int syncs = 0;
  Object? readFailure;
  @override
  Stream<List<AppNotification>> watch() {
    final stream = StreamController<List<AppNotification>>();
    streams.add(stream);
    stream.add(rows);
    return stream.stream;
  }

  void change(String? id, List<AppNotification> next) {
    notificationUserId = id;
    rows = next;
    accounts.add(id);
  }

  @override
  Future<void> syncReminders() async {
    syncs++;
  }

  @override
  Future<void> markRead(List<String> ids) async {
    if (readFailure != null) throw readFailure!;
    read.addAll(ids);
  }

  @override
  Future<void> markAllRead() async {
    read.addAll(rows.map((r) => r.id));
  }

  Future<void> close() async {
    await accounts.close();
    for (final s in streams) {
      await s.close();
    }
  }

  List<NotificationSetting> settings = const [
    NotificationSetting(
      eventKey: 'sb_disposal_accepted',
      category: 'smart_bin',
      audience: 'customer',
      label: 'Smart Bin: item accepted',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'sb_bin_full',
      category: 'smart_bin',
      audience: 'admin',
      label: 'Smart Bin: full',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'sb_bin_disconnected',
      category: 'smart_bin',
      audience: 'admin',
      label: 'Smart Bin: disconnected',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'rw_points_earned',
      category: 'reward',
      audience: 'customer',
      label: 'Rewards: points earned',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'rw_voucher_expiring',
      category: 'reward',
      audience: 'customer',
      label: 'Vouchers: expire within three days',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'booking_confirmed',
      category: 'collection',
      audience: 'customer',
      label: 'Pickup confirmed',
      enabled: true,
    ),
  ];
  final settingsChanged = <(String, bool)>[];
  @override
  Future<List<NotificationSetting>> loadSettings() async => settings;
  @override
  Future<int> audienceCount(String audience) async => 12;
  @override
  Future<List<Announcement>> loadAnnouncements() async => [];
  @override
  Future<int> sendAnnouncement({
    required String subsystem,
    required String audience,
    required String title,
    required String body,
  }) async => 12;
  @override
  Future<void> deleteAnnouncement(String id) async {}
  @override
  Future<void> setSetting(String eventKey, bool enabled) async {
    settingsChanged.add((eventKey, enabled));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
