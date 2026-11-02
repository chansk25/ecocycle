import 'home_collection_data.dart';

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

class CollectorAssignmentOption {
  const CollectorAssignmentOption({
    required this.collector,
    required this.eligible,
    this.reason,
    this.scheduleId,
  });
  final CollectorAccount collector;
  final bool eligible;
  final String? reason;
  final String? scheduleId;
  factory CollectorAssignmentOption.fromMap(Map<String, dynamic> row) =>
      CollectorAssignmentOption(
        collector: CollectorAccount.fromMap(row),
        eligible: row['eligible'] == true,
        reason: row['reason'] as String?,
        scheduleId: row['schedule_id'] as String?,
      );
}

class ScheduleTask {
  ScheduleTask.fromMap(Map<String, dynamic> row)
    : bookingId = row['booking_id'] as String,
      taskId = row['pickup_task_id'] as String,
      status = row['task_status'] as String,
      address = row['pickup_address'] as String,
      customerName = row['customer_name'] as String? ?? 'Customer',
      deviceName = row['device_name'] as String? ?? 'Device';
  final String bookingId, taskId, status, address, customerName, deviceName;
  String get reference => 'BK-${bookingId.substring(0, 8).toUpperCase()}';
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
      tasks = (row['tasks'] as List? ?? [])
          .map((e) => ScheduleTask.fromMap(Map<String, dynamic>.from(e as Map)))
          .toList();
  final String id, collectorId, slot;
  final DateTime date;
  final bool working;
  final String? note;
  final List<ScheduleTask> tasks;
}

class ScheduleCapacity {
  ScheduleCapacity.fromMap(Map<String, dynamic> row)
    : date = DateTime.parse(row['work_date'] as String),
      slot = row['time_slot'] as String,
      capacity = (row['capacity'] as num).toInt(),
      booked = (row['booked'] as num).toInt();
  final DateTime date;
  final String slot;
  final int capacity, booked;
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
      today = DateTime.parse(row['today'] as String);
  final List<CollectorAccount> collectors;
  final List<CollectorScheduleEntry> entries;
  final List<ScheduleCapacity> capacity;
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
