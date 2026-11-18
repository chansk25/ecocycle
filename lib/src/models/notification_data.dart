class AppNotification {
  const AppNotification({
    required this.id,
    required this.category,
    required this.eventKey,
    required this.title,
    required this.body,
    required this.createdAt,
    this.subsystem = 'home_collection',
    this.relatedType,
    this.relatedId,
    this.readAt,
    this.relatedCode,
    this.recipientId,
    this.announcementId,
    this.dedupeKey,
  });

  final String id;

  /// `collection`, `market`, `reward`, `smart_bin` or `announcement`.
  final String category;
  final String eventKey;
  final String title;
  final String body;
  final DateTime createdAt;
  final String subsystem;
  final String? relatedType;
  final String? relatedId;
  final DateTime? readAt;
  final String? relatedCode, recipientId, announcementId, dedupeKey;

  bool get unread => readAt == null;

  factory AppNotification.fromMap(Map<String, dynamic> row) => AppNotification(
    id: row['notification_id'] as String,
    category: row['category'] as String,
    eventKey: row['event_key'] as String,
    title: row['title'] as String,
    body: row['body'] as String,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
    subsystem: row['subsystem'] as String? ?? 'home_collection',
    relatedType: row['related_type'] as String?,
    relatedId: row['related_id'] as String?,
    readAt: row['read_at'] == null
        ? null
        : DateTime.parse(row['read_at'] as String).toLocal(),
    relatedCode: row['related_code'] as String?,
    recipientId: row['recipient_id'] as String?,
    announcementId: row['announcement_id'] as String?,
    dedupeKey: row['dedupe_key'] as String?,
  );
}

/// An automatic notification type that an admin can switch on or off.
class NotificationSetting {
  const NotificationSetting({
    required this.eventKey,
    required this.category,
    required this.audience,
    required this.label,
    required this.enabled,
  });

  final String eventKey;
  final String category;

  /// `customer`, `collector` or `admin`.
  final String audience;
  final String label;
  final bool enabled;

  factory NotificationSetting.fromMap(Map<String, dynamic> row) =>
      NotificationSetting(
        eventKey: row['event_key'] as String,
        category: row['category'] as String,
        audience: row['audience'] as String,
        label: row['label'] as String,
        enabled: row['enabled'] as bool,
      );
}

class Announcement {
  const Announcement({
    required this.id,
    required this.subsystem,
    required this.audience,
    required this.title,
    required this.body,
    required this.recipientCount,
    required this.createdAt,
  });

  final String id;
  final String subsystem;
  final String audience;
  final String title;
  final String body;
  final int recipientCount;
  final DateTime createdAt;

  factory Announcement.fromMap(Map<String, dynamic> row) => Announcement(
    id: row['announcement_id'] as String,
    subsystem: row['subsystem'] as String,
    audience: row['audience'] as String,
    title: row['title'] as String,
    body: row['body'] as String,
    recipientCount: (row['recipient_count'] as num?)?.toInt() ?? 0,
    createdAt: DateTime.parse(row['created_at'] as String).toLocal(),
  );
}

const announcementSubsystems = <String, String>{
  'home_collection': 'Home Collection',
  'smart_bin': 'Smart Bin',
  'general': 'General',
};

const announcementAudiences = <String, String>{
  'everyone': 'Everyone (customers and collectors)',
  'customers': 'All customers',
  'collectors': 'All collectors',
  'active_pickups': 'Customers with an active pickup',
};
