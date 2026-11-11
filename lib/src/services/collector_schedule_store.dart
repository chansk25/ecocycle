import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/collector_schedule.dart';

abstract class CollectorScheduleStore {
  Future<CollectorTimetable> load(
    DateTime from,
    DateTime to, {
    String? collectorId,
  });
  Future<void> saveDay(
    String collectorId,
    DateTime date,
    List<String> slots,
    String note,
  );
  Future<int> copyPreviousWeek(String collectorId, DateTime weekStart);
}

class SupabaseCollectorScheduleStore implements CollectorScheduleStore {
  SupabaseCollectorScheduleStore(this.client);
  final SupabaseClient client;
  @override
  Future<CollectorTimetable> load(
    DateTime from,
    DateTime to, {
    String? collectorId,
  }) async => CollectorTimetable.fromMap(
    Map<String, dynamic>.from(
      await client.rpc(
            'collector_timetable_planned',
            params: {
              'p_from': scheduleDate(from),
              'p_to': scheduleDate(to),
              'p_collector_id': collectorId,
            },
          )
          as Map,
    ),
  );
  @override
  Future<void> saveDay(
    String collectorId,
    DateTime date,
    List<String> slots,
    String note,
  ) async {
    await client.rpc(
      'admin_save_collector_schedule',
      params: {
        'p_collector_id': collectorId,
        'p_date': scheduleDate(date),
        'p_working_slots': slots,
        'p_note': note.trim(),
      },
    );
  }

  @override
  Future<int> copyPreviousWeek(String collectorId, DateTime weekStart) async =>
      (await client.rpc(
                'admin_copy_collector_week',
                params: {
                  'p_collector_id': collectorId,
                  'p_week_start': scheduleDate(weekStart),
                },
              )
              as num)
          .toInt();
}
