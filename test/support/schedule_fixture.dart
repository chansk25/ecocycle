import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/services/collector_schedule_store.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const scheduleCollectorId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
final scheduleToday = DateTime(2026, 11, 2);
final scheduleDay = DateTime(2026, 11, 3);

class MemoryScheduleStore implements CollectorScheduleStore {
  bool onlySelf = false;
  String? saveError;
  final calls = <String>[];
  final people = <Map<String, dynamic>>[
    {
      'collector_id': scheduleCollectorId,
      'user_id': 'u1',
      'full_name': 'Aiman Collector',
      'name': 'Aiman Collector',
      'vehicle_no': 'JJK 1234',
      'assigned_area': 'Batu Pahat',
      'availability_status': 'available',
    },
    {
      'collector_id': 'collector-2',
      'user_id': 'u2',
      'full_name': 'Mei Collector',
      'name': 'Mei Collector',
      'vehicle_no': 'JST 2248',
      'assigned_area': 'Batu Pahat',
      'availability_status': 'unavailable',
    },
  ];
  late final rows = <Map<String, dynamic>>[
    for (var day = 2; day <= 8; day++)
      for (var person = 0; person < 2; person++)
        for (var slot = 0; slot < 4; slot++)
          {
            'schedule_id': '$day-$person-$slot',
            'collector_id': people[person]['collector_id'],
            'work_date': scheduleDate(DateTime(2026, 11, day)),
            'time_slot': scheduleSlots[slot],
            'schedule_status': slot == 2 && person == 0 ? 'off' : 'working',
            'note': 'Batu Pahat home collections',
            'tasks': day == 3 && person == 0 && slot == 0
                ? [
                    {
                      'booking_id': 'a18e2401-0000-0000-0000-000000000001',
                      'pickup_task_id': 'task-1',
                      'task_status': 'assigned',
                      'pickup_address': '18 Jalan Maju, Batu Pahat',
                      'customer_name': 'Demo Customer',
                      'device_name': 'Apple iPhone 15 128GB',
                    },
                  ]
                : <Map<String, dynamic>>[],
          },
  ];
  @override
  Future<CollectorTimetable> load(
    DateTime from,
    DateTime to, {
    String? collectorId,
  }) async {
    calls.add('load:${scheduleDate(from)}:${scheduleDate(to)}');
    return CollectorTimetable.fromMap({
      'today': scheduleDate(scheduleToday),
      'collectors': onlySelf ? [people.first] : people,
      'entries': rows
          .where(
            (r) =>
                (!onlySelf || r['collector_id'] == scheduleCollectorId) &&
                DateTime.parse(r['work_date'] as String).compareTo(from) >= 0 &&
                DateTime.parse(r['work_date'] as String).compareTo(to) <= 0,
          )
          .toList(),
      'capacity': [
        for (
          var day = from;
          !day.isAfter(to);
          day = day.add(const Duration(days: 1))
        )
          for (final slot in scheduleSlots)
            {
              'work_date': scheduleDate(day),
              'time_slot': slot,
              'capacity': rows
                  .where(
                    (r) =>
                        r['work_date'] == scheduleDate(day) &&
                        r['time_slot'] == slot &&
                        r['schedule_status'] == 'working',
                  )
                  .length,
              'booked': day == scheduleDay && slot == scheduleSlots.first
                  ? 1
                  : 0,
            },
      ],
    });
  }

  @override
  Future<void> saveDay(
    String collectorId,
    DateTime date,
    List<String> slots,
    String note,
  ) async {
    calls.add('save:$collectorId:${scheduleDate(date)}');
    if (saveError != null) {
      throw PostgrestException(message: saveError!, code: 'P0001');
    }
    for (final row in rows.where(
      (r) =>
          r['collector_id'] == collectorId &&
          r['work_date'] == scheduleDate(date),
    )) {
      row['schedule_status'] = slots.contains(row['time_slot'])
          ? 'working'
          : 'off';
      row['note'] = note;
    }
  }

  @override
  Future<int> copyPreviousWeek(String collectorId, DateTime weekStart) async {
    calls.add('copy:$collectorId:${scheduleDate(weekStart)}');
    return 7;
  }
}
