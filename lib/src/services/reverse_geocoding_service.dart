import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class ReverseGeocodingService {
  Future<String?> addressAt(LatLng point);
}

class SupabaseReverseGeocodingService implements ReverseGeocodingService {
  const SupabaseReverseGeocodingService(this.client);

  final SupabaseClient client;

  @override
  Future<String?> addressAt(LatLng point) async {
    Future<FunctionResponse> request() => client.functions
        .invoke(
          'reverse-geocode',
          body: {'lat': point.latitude, 'lon': point.longitude},
        )
        .timeout(const Duration(seconds: 15));

    late final FunctionResponse response;
    try {
      response = await request();
    } on FunctionsHttpException catch (error) {
      if (error.status != 429) rethrow;
      await Future<void>.delayed(const Duration(seconds: 2));
      response = await request();
    }
    if (response.status != 200) {
      throw StateError('Address lookup unavailable.');
    }
    final data = response.data;
    if (data is! Map) return null;
    final address = data['address'];
    return address is String && address.trim().isNotEmpty
        ? address.trim()
        : null;
  }
}
