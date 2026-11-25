import 'home_collection_data.dart';
import 'service_flow_data.dart';

const scheduleSlots = [
  '09:00-11:00',
  '11:00-13:00',
  '14:00-16:00',
  '16:00-18:00',
];
String scheduleDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
DateTime kualaLumpurToday() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 8));
  return DateTime(now.year, now.month, now.day);
}

DateTime shiftEndUtc(DateTime date, String slot) {
  final end = slot.split('-').last.split(':');
  return DateTime.utc(
    date.year,
    date.month,
    date.day,
    int.parse(end.first) - 8,
    int.parse(end.last),
  );
}

bool shiftHasEnded(DateTime date, String slot, DateTime now) =>
    !now.isBefore(shiftEndUtc(date, slot));

class CustomerPickupWindow {
  CustomerPickupWindow(DateTime today)
    : first = DateTime(today.year, today.month, today.day + 1),
      last = DateTime(today.year, today.month, today.day + 30);
  final DateTime first, last;
  DateTime clamp(DateTime? value) {
    if (value == null || value.isBefore(first)) return first;
    return value.isAfter(last) ? last : value;
  }

  bool contains(DateTime value) =>
      !value.isBefore(first) && !value.isAfter(last);
}

class CollectorAssignmentOption {
  const CollectorAssignmentOption({
    required this.collector,
    required this.eligible,
    this.reason,
    this.scheduleId,
    this.recommended = false,
    this.dayTasks = 0,
    this.areaName,
    this.previousStopKm,
  });
  final CollectorAccount collector;
  final bool eligible;
  final String? reason;
  final String? scheduleId;
  final bool recommended;
  final int dayTasks;
  final String? areaName;
  final double? previousStopKm;
  factory CollectorAssignmentOption.fromMap(Map<String, dynamic> row) =>
      CollectorAssignmentOption(
        collector: CollectorAccount.fromMap(row),
        eligible: row['eligible'] == true,
        reason: row['reason'] as String?,
        scheduleId: row['schedule_id'] as String?,
        recommended: row['recommended'] == true,
        dayTasks: (row['day_tasks'] as num?)?.toInt() ?? 0,
        areaName: row['area_name'] as String?,
        previousStopKm: (row['previous_stop_km'] as num?)?.toDouble(),
      );
}

class ScheduleTask {
  ScheduleTask.fromMap(Map<String, dynamic> row)
    : bookingId = row['booking_id'] as String,
      taskId = row['pickup_task_id'] as String,
      status = row['task_status'] as String,
      address = row['pickup_address'] as String,
      customerName = row['customer_name'] as String? ?? 'Customer',
      deviceName = savedDeviceTitle(row['device_name'] as String?);
  final String bookingId, taskId, status, address, customerName, deviceName;
  String get reference => bookingRef(bookingId);
  String get label => switch (status) {
    'en_route' => 'On the way',
    'arrived' => 'Arrived',
    'awaiting_customer' => 'Awaiting customer',
    'completed' => 'Completed',
    'exception_review' => 'Exception review',
    _ => 'Assigned',
  };
}

class CollectorScheduleEntry {
  CollectorScheduleEntry.fromMap(Map<String, dynamic> row)
    : id = row['schedule_id'] as String,
      collectorId = row['collector_id'] as String,
      date = DateTime.parse(row['work_date'] as String),
      slot = row['time_slot'] as String,
      working = row['schedule_status'] == 'working',
      note = row['note'] as String?,
      serviceAreaId = row['service_area_id'] as String?,
      areaName = row['area_name'] as String?,
      binCode = row['bin_code'] as String?,
      binTaskId = row['bin_task_id'] as String?,
      templateId = row['template_id'] as String?,
      source = row['schedule_source'] as String? ?? 'legacy',
      createdBy = row['created_by'] as String?,
      updatedBy = row['updated_by'] as String?,
      createdAt = DateTime.tryParse(row['created_at'] as String? ?? ''),
      updatedAt = DateTime.tryParse(row['updated_at'] as String? ?? ''),
      tasks = (row['tasks'] as List? ?? [])
          .map((e) => ScheduleTask.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
  final String id, collectorId, slot;
  final DateTime date;
  final bool working;
  final String? binCode, binTaskId;
  final String? note, serviceAreaId, areaName, templateId, createdBy, updatedBy;
  final String source;
  final DateTime? createdAt, updatedAt;
  final List<ScheduleTask> tasks;
}

class ScheduleCapacity {
  ScheduleCapacity.fromMap(Map<String, dynamic> row)
    : date = DateTime.parse(row['work_date'] as String),
      slot = row['time_slot'] as String,
      capacity = (row['capacity'] as num).toInt(),
      booked = (row['booked'] as num).toInt(),
      binJobs = (row['bin_jobs'] as num?)?.toInt() ?? 0,
      areaName = row['area_name'] as String?,
      areaId = row['service_area_id'] as String?;
  final DateTime date;
  final String slot;
  final int capacity, booked, binJobs;
  final String? areaName, areaId;
  int get remaining => (capacity - booked).clamp(0, capacity);
  bool get understaffed => booked > capacity;
}

class CollectorTimetable {
  CollectorTimetable.fromMap(Map<String, dynamic> row)
    : collectors = (row['collectors'] as List)
          .map(
            (e) =>
                CollectorAccount.fromMap(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      entries = (row['entries'] as List)
          .map(
            (e) => CollectorScheduleEntry.fromMap(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
      capacity = (row['capacity'] as List? ?? [])
          .map(
            (e) =>
                ScheduleCapacity.fromMap(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
      areaCapacity = (row['area_capacity'] as List? ?? [])
          .map(
            (r) =>
                ScheduleCapacity.fromMap(Map<String, dynamic>.from(r as Map)),
          )
          .toList(),
      today = DateTime.parse(row['today'] as String);
  final List<CollectorAccount> collectors;
  final List<CollectorScheduleEntry> entries;
  final List<ScheduleCapacity> capacity, areaCapacity;
  final DateTime today;
  CollectorScheduleEntry? entry(
    String collectorId,
    DateTime date,
    String slot,
  ) => entries
      .where(
        (e) =>
            e.collectorId == collectorId &&
            scheduleDate(e.date) == scheduleDate(date) &&
            e.slot == slot,
      )
      .firstOrNull;
}
