import 'package:ecocycle/src/models/collection_planning.dart';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/services/collection_planning_store.dart';
import 'package:ecocycle/src/services/home_collection_store.dart';
import 'schedule_fixture.dart';

class MemoryPlanningStore implements CollectionPlanningStore {
  final calls = <String>[];
  final requests = <Map<String, dynamic>>[];
  bool conflict = false;
  String? publishError;
  final areas = <Map<String, dynamic>>[
    {
      'service_area_id': 'area-segamat',
      'name': 'Segamat',
      'latitude': 2.5149,
      'longitude': 102.8158,
      'radius_km': 12,
      'is_active': true,
    },
    {
      'service_area_id': 'area-batu',
      'name': 'Batu Pahat',
      'latitude': 1.8548,
      'longitude': 102.9325,
      'radius_km': 10,
      'is_active': true,
    },
  ];
  late final templates = <Map<String, dynamic>>[
    {
      'template_id': 'template-a',
      'collector_id': scheduleCollectorId,
      'service_area_id': 'area-segamat',
      'weekly_slots': {
        for (var d = 1; d <= 7; d++)
          '$d': d <= 5
              ? scheduleSlots
              : d == 6
              ? scheduleSlots.take(2).toList()
              : <String>[],
      },
      'effective_from': scheduleDate(kualaLumpurToday()),
      'effective_to': null,
      'is_active': true,
      'auto_extend': true,
      'last_generated_at': '2026-11-10T00:10:00+08:00',
    },
  ];
  @override
  Future<CollectionPlanningData> load() async =>
      CollectionPlanningData.fromMap({
        'areas': areas,
        'templates': templates,
        'today': scheduleDate(kualaLumpurToday()),
        'legacy_slots': 0,
      });
  @override
  Future<void> saveArea(Map<String, dynamic> area) async {
    calls.add('area');
  }

  @override
  Future<void> saveTemplate(Map<String, dynamic> template) async {
    calls.add('template');
    templates.removeWhere((t) => t['collector_id'] == template['collector_id']);
    templates.add({...template, 'template_id': 'template-a'});
  }

  @override
  Future<CollectionPlanPreview> preview(Map<String, dynamic> request) async {
    calls.add('preview');
    requests.add(request);
    final from = DateTime.parse(request['from'] as String),
        to = DateTime.parse(request['to'] as String);
    final rows = <Map<String, dynamic>>[];
    for (var d = from; !d.isAfter(to); d = d.add(const Duration(days: 1))) {
      if (request['mode'] == 'batch' &&
          !(request['weekdays'] as List).contains(d.weekday)) {
        continue;
      }
      rows.add({
        'date': scheduleDate(d),
        'action': conflict ? 'conflict' : 'publish',
        'message': conflict
            ? 'Reassign the existing pickup before changing this slot.'
            : 'Ready to publish',
        'slots': request['mode'] == 'batch' ? request['slots'] : scheduleSlots,
        'area_name': 'Segamat',
        'service_area_id': 'area-segamat',
      });
    }
    return CollectionPlanPreview.fromMap({
      'rows': rows,
      'days_to_publish': conflict ? 0 : rows.length,
      'can_publish': !conflict && rows.isNotEmpty,
      'preview_token': 'preview-fixture',
    });
  }

  @override
  Future<void> publish(Map<String, dynamic> request, String token) async {
    if (publishError != null) throw CollectionException(publishError!);
    calls.add('publish:$token');
    requests.add(request);
  }

  @override
  Future<int> extend() async {
    calls.add('extend');
    return 1;
  }
}
