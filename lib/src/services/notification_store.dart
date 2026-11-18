import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/notification_data.dart';
import '../models/app_models.dart';
import 'error_messages.dart';

abstract class NotificationStore {
  /// The signed-in person's newest notifications, kept live.
  Stream<List<AppNotification>> watch();
  Future<void> markRead(List<String> ids);
  Future<void> markAllRead();

  /// Creates any due reminders (pickup tomorrow, quote expiring) for the
  /// signed-in person. Safe to call often; the server skips duplicates.
  Future<void> syncReminders();

  Future<List<Announcement>> loadAnnouncements();
  Future<int> audienceCount(String audience);
  Future<int> sendAnnouncement({
    required String subsystem,
    required String audience,
    required String title,
    required String body,
  });
  Future<void> deleteAnnouncement(String announcementId);
  Future<List<NotificationSetting>> loadSettings();
  Future<void> setSetting(String eventKey, bool enabled);
}

/// Optional identity events for stores backed by an authenticated session.
abstract class NotificationAccountSource {
  String? get notificationUserId;
  Stream<String?> get notificationAccountChanges;
}

class NotificationPageData {
  const NotificationPageData(this.rows, this.unread, {this.hasMore = false});
  final List<AppNotification> rows;
  final int unread;
  final bool hasMore;
}

abstract interface class NotificationHistorySource {
  Future<NotificationPageData> loadPage(AppNotification? before);
}

Stream<NotificationPageData> watchNotificationPage(
  NotificationStore store, {
  AppNotification? before,
}) => store.watch().asyncMap((recent) {
  if (store case NotificationHistorySource history
      when before != null || recent.length >= 100) {
    return history.loadPage(before);
  }
  return NotificationPageData(recent, recent.where((row) => row.unread).length);
});

class SupabaseNotificationStore
    implements
        NotificationStore,
        NotificationAccountSource,
        NotificationHistorySource {
  const SupabaseNotificationStore(
    this._client, {
    this.role = LoginRole.customer,
  });

  final LoginRole role;

  final SupabaseClient _client;

  @override
  String? get notificationUserId => _client.auth.currentUser?.id;
  @override
  Stream<String?> get notificationAccountChanges =>
      _client.auth.onAuthStateChange.map((_) => notificationUserId).distinct();

  String get _userId =>
      _client.auth.currentUser?.id ??
      (throw const NotificationException('Please log in again.'));

  @override
  Stream<List<AppNotification>> watch() => _client
      .from('notification')
      .stream(primaryKey: ['notification_id'])
      .eq('recipient_id', _userId)
      .order('created_at', ascending: false)
      .limit(100)
      .map((rows) => rows.map(AppNotification.fromMap).toList());

  @override
  Future<NotificationPageData> loadPage(AppNotification? before) async {
    _userId;
    final page =
        await _client.rpc(
              'my_notification_page',
              params: {
                'p_before_at': before?.createdAt.toUtc().toIso8601String(),
                'p_before_id': before?.id,
              },
            )
            as Map;
    final rows = (page['rows'] as List)
        .cast<Map<String, dynamic>>()
        .map(AppNotification.fromMap)
        .toList();
    return NotificationPageData(
      rows,
      (page['unread'] as num).toInt(),
      hasMore: page['has_more'] == true,
    );
  }

  @override
  Future<void> markRead(List<String> ids) async {
    if (ids.isEmpty) return;
    _userId;
    await _client.rpc(
      'mark_notifications_read',
      params: {'p_notification_ids': ids},
    );
  }

  @override
  Future<void> markAllRead() async {
    _userId;
    await _client.rpc('mark_notifications_read');
  }

  @override
  Future<void> syncReminders() async {
    _userId;
    await _client.rpc('sync_my_notifications');
    if (role == LoginRole.collector) return;
    try {
      await _client.rpc('sync_smart_bin_notifications');
    } on PostgrestException catch (e) {
      // Existing collection notifications remain usable during the SQL rollout.
      if (!['PGRST202', '42883'].contains(e.code)) rethrow;
    }
  }

  @override
  Future<List<Announcement>> loadAnnouncements() async {
    _userId;
    final rows = await _client
        .from('announcement')
        .select()
        .order('created_at', ascending: false)
        .limit(50);
    return rows.map(Announcement.fromMap).toList();
  }

  @override
  Future<int> audienceCount(String audience) async {
    _userId;
    final count = await _client.rpc(
      'admin_announcement_audience_count',
      params: {'p_audience': audience},
    );
    return (count as num).toInt();
  }

  @override
  Future<int> sendAnnouncement({
    required String subsystem,
    required String audience,
    required String title,
    required String body,
  }) async {
    _userId;
    final result = await _client.rpc(
      'admin_send_announcement',
      params: {
        'p_subsystem': subsystem,
        'p_audience': audience,
        'p_title': title.trim(),
        'p_body': body.trim(),
      },
    );
    return ((result as Map)['recipient_count'] as num).toInt();
  }

  @override
  Future<void> deleteAnnouncement(String announcementId) async {
    _userId;
    await _client.rpc(
      'admin_delete_announcement',
      params: {'p_announcement_id': announcementId},
    );
  }

  @override
  Future<List<NotificationSetting>> loadSettings() async {
    _userId;
    final rows = await _client
        .from('notification_setting')
        .select('event_key,category,audience,label,enabled')
        .order('event_key');
    return rows.map(NotificationSetting.fromMap).toList();
  }

  @override
  Future<void> setSetting(String eventKey, bool enabled) async {
    _userId;
    await _client.rpc(
      'admin_set_notification_setting',
      params: {'p_event_key': eventKey, 'p_enabled': enabled},
    );
  }
}

class NotificationException implements Exception {
  const NotificationException(this.message);
  final String message;
}

String notificationErrorMessage(Object error) {
  if (error is NotificationException) return error.message;
  if (isMissingDatabaseSetup(error)) {
    return setupMessage('Notifications', 'service_flow_setup.sql');
  }
  return friendlyErrorMessage(error);
}
