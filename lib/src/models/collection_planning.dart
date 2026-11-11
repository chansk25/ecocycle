import 'collector_schedule.dart';

class CollectionServiceArea {
  CollectionServiceArea.fromMap(Map<String, dynamic> m)
    : id = m['service_area_id'] as String,
      name = m['name'] as String,
      latitude = (m['latitude'] as num).toDouble(),
      longitude = (m['longitude'] as num).toDouble(),
      radiusKm = (m['radius_km'] as num).toDouble(),
      active = m['is_active'] == true,
      createdBy = m['created_by'] as String?,
      updatedBy = m['updated_by'] as String?,
      createdAt = DateTime.tryParse(m['created_at'] as String? ?? ''),
      updatedAt = DateTime.tryParse(m['updated_at'] as String? ?? '');
  final String id, name;
  final double latitude, longitude, radiusKm;
  final bool active;
  final String? createdBy, updatedBy;
  final DateTime? createdAt, updatedAt;
}

class CollectorWeeklyTemplate {
  CollectorWeeklyTemplate.fromMap(Map<String, dynamic> m)
    : id = m['template_id'] as String,
      collectorId = m['collector_id'] as String,
      areaId = m['service_area_id'] as String,
      weeklySlots = {
        for (final e in (m['weekly_slots'] as Map).entries)
          int.parse(e.key as String): List<String>.from(e.value as List),
      },
      effectiveFrom = DateTime.parse(m['effective_from'] as String),
      effectiveTo = DateTime.tryParse(m['effective_to'] as String? ?? ''),
      active = m['is_active'] == true,
      autoExtend = m['auto_extend'] == true,
      createdBy = m['created_by'] as String?,
      updatedBy = m['updated_by'] as String?,
      createdAt = DateTime.tryParse(m['created_at'] as String? ?? ''),
      updatedAt = DateTime.tryParse(m['updated_at'] as String? ?? ''),
      lastGeneratedAt = DateTime.tryParse(
        m['last_generated_at'] as String? ?? '',
      ),
      lastError = m['last_generation_error'] as String?;
  final String id, collectorId, areaId;
  final Map<int, List<String>> weeklySlots;
  final DateTime effectiveFrom;
  final DateTime? effectiveTo, createdAt, updatedAt, lastGeneratedAt;
  final String? createdBy, updatedBy, lastError;
  final bool active, autoExtend;
}

class CollectionPlanningData {
  CollectionPlanningData.fromMap(Map<String, dynamic> m)
    : areas = (m['areas'] as List)
          .map(
            (a) => CollectionServiceArea.fromMap(
              Map<String, dynamic>.from(a as Map),
            ),
          )
          .toList(),
      templates = (m['templates'] as List)
          .map(
            (t) => CollectorWeeklyTemplate.fromMap(
              Map<String, dynamic>.from(t as Map),
            ),
          )
          .toList(),
      today = DateTime.parse(m['today'] as String),
      legacySlots = (m['legacy_slots'] as num?)?.toInt() ?? 0;
  final List<CollectionServiceArea> areas;
  final List<CollectorWeeklyTemplate> templates;
  final DateTime today;
  final int legacySlots;
}

class CollectionPlanPreview {
  CollectionPlanPreview.fromMap(Map<String, dynamic> m)
    : rows = (m['rows'] as List)
          .map((r) => Map<String, dynamic>.from(r as Map))
          .toList(),
      days = (m['days_to_publish'] as num).toInt(),
      canPublish = m['can_publish'] == true,
      token = m['preview_token'] as String;
  final List<Map<String, dynamic>> rows;
  final int days;
  final bool canPublish;
  final String token;
}

Map<String, dynamic> collectionPlanRequest({
  required String collectorId,
  required DateTime from,
  required DateTime to,
  String mode = 'batch',
  String? areaId,
  Iterable<int> weekdays = const [1, 2, 3, 4, 5, 6, 7],
  List<String> slots = scheduleSlots,
  bool fillOnly = true,
  String note = '',
}) => {
  'collector_id': collectorId,
  'from': scheduleDate(from),
  'to': scheduleDate(to),
  'mode': mode,
  'service_area_id': areaId,
  'weekdays': weekdays.toList()..sort(),
  'slots': slots,
  'fill_only': fillOnly,
  'note': note,
};
