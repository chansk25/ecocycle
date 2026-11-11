import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/collection_planning.dart';
import 'home_collection_store.dart' show collectionErrorMessage;

abstract class CollectionPlanningStore {
  Future<CollectionPlanningData> load();
  Future<void> saveArea(Map<String, dynamic> area);
  Future<void> saveTemplate(Map<String, dynamic> template);
  Future<CollectionPlanPreview> preview(Map<String, dynamic> request);
  Future<void> publish(Map<String, dynamic> request, String token);
  Future<int> extend();
}

class SupabaseCollectionPlanningStore implements CollectionPlanningStore {
  SupabaseCollectionPlanningStore(this.client);
  final SupabaseClient client;
  @override
  Future<CollectionPlanningData> load() async => CollectionPlanningData.fromMap(
    Map<String, dynamic>.from(
      await client.rpc('admin_collection_planning') as Map,
    ),
  );
  @override
  Future<void> saveArea(Map<String, dynamic> area) async {
    await client.rpc('admin_save_collection_area', params: {'p_area': area});
  }

  @override
  Future<void> saveTemplate(Map<String, dynamic> template) async {
    await client.rpc(
      'admin_save_schedule_template',
      params: {'p_template': template},
    );
  }

  @override
  Future<CollectionPlanPreview> preview(Map<String, dynamic> request) async =>
      CollectionPlanPreview.fromMap(
        Map<String, dynamic>.from(
          await client.rpc(
                'admin_plan_collector_schedule',
                params: {'p_request': request},
              )
              as Map,
        ),
      );
  @override
  Future<void> publish(Map<String, dynamic> request, String token) async {
    await client.rpc(
      'admin_plan_collector_schedule',
      params: {
        'p_request': request,
        'p_publish': true,
        'p_preview_token': token,
      },
    );
  }

  @override
  Future<int> extend() async =>
      (await client.rpc('admin_extend_collection_schedules') as num).toInt();
}

String collectionPlanningError(Object error) {
  if (error is PostgrestException &&
      ['PGRST202', 'PGRST205', '42P01'].contains(error.code)) {
    return 'Collection planning is not installed yet. Ask the administrator to run collector_planning_20261110.sql in Supabase, then refresh.';
  }
  return collectionErrorMessage(error);
}
