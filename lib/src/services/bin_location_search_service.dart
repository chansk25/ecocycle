import 'dart:async';

import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Transient geocoder matches, not stored Smart Bin or location entities.
class BinLocationMatch {
  const BinLocationMatch({
    required this.point,
    required this.label,
    required this.address,
  });
  final LatLng point;
  final String label, address;
}

abstract interface class BinLocationSearchService {
  Future<List<BinLocationMatch>> search(String query);
}

class BinLocationSearchException implements Exception {
  const BinLocationSearchException(this.message);
  final String message;
}

class SupabaseBinLocationSearchService implements BinLocationSearchService {
  const SupabaseBinLocationSearchService(this.client);
  final SupabaseClient client;

  @override
  Future<List<BinLocationMatch>> search(String query) async {
    final owner = client.auth.currentUser?.id;
    if (owner == null) {
      throw const BinLocationSearchException(
        'Sign in again to search locations.',
      );
    }
    final text = query.trim();
    if (text.length < 3 || text.length > 200) {
      throw const BinLocationSearchException(
        'Enter a location or address using 3–200 characters.',
      );
    }
    try {
      final response = await client.functions
          .invoke('search-bin-locations', body: {'query': text})
          .timeout(const Duration(seconds: 15));
      if (client.auth.currentUser?.id != owner) {
        throw const BinLocationSearchException(
          'Your account changed. Close the map and sign in again.',
        );
      }
      final data = response.data;
      if (response.status != 200 || data is! Map || data['results'] is! List) {
        throw const BinLocationSearchException(
          'Location search is unavailable. Try again or tap the map.',
        );
      }
      return (data['results'] as List).take(5).map((row) {
        if (row is! Map ||
            row['latitude'] is! num ||
            row['longitude'] is! num ||
            row['label'] is! String ||
            row['address'] is! String) {
          throw const BinLocationSearchException(
            'The search returned an invalid location. Try again or tap the map.',
          );
        }
        final lat = (row['latitude'] as num).toDouble(),
            lon = (row['longitude'] as num).toDouble();
        final label = (row['label'] as String).trim(),
            address = (row['address'] as String).trim();
        if (!lat.isFinite ||
            !lon.isFinite ||
            lat < -90 ||
            lat > 90 ||
            lon < -180 ||
            lon > 180 ||
            label.isEmpty ||
            address.isEmpty) {
          throw const BinLocationSearchException(
            'The search returned an invalid location. Try again or tap the map.',
          );
        }
        return BinLocationMatch(
          point: LatLng(lat, lon),
          label: label,
          address: address,
        );
      }).toList();
    } on FunctionException catch (error) {
      throw BinLocationSearchException(switch (error.status) {
        401 => 'Sign in again to search locations.',
        403 => 'Only an active admin can search bin locations.',
        429 => 'Location search is busy. Wait a moment and try again.',
        _ => 'Location search is unavailable. Try again or tap the map.',
      });
    } on TimeoutException {
      throw const BinLocationSearchException(
        'Location search timed out. Try again or tap the map.',
      );
    }
  }
}
