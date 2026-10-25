import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

abstract class ReverseGeocodingService {
  Future<String?> addressAt(LatLng point);
}

class AddressLookupException implements Exception {
  const AddressLookupException(this.message);

  final String message;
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

    try {
      late final FunctionResponse response;
      for (var attempt = 0; ; attempt++) {
        try {
          response = await request();
          break;
        } on FunctionException catch (error) {
          if (error.status == 429 && attempt == 0) {
            await Future<void>.delayed(const Duration(seconds: 2));
            continue;
          }
          // Never log request URLs, coordinates, credentials or raw error bodies.
          if (kDebugMode) debugPrint('Address lookup HTTP ${error.status}');
          throw AddressLookupException(switch (error.status) {
            401 || 403 =>
              'Sign in again to look up this address. Your map pin is kept.',
            429 =>
              'Address lookup is busy. Please try again shortly. Your map pin is kept.',
            _ =>
              'Address lookup is temporarily unavailable. Your map pin is kept; enter the address manually or try again.',
          });
        }
      }
      final data = response.data;
      if (response.status != 200 ||
          data is! Map ||
          !data.containsKey('address')) {
        throw const AddressLookupException(
          'The address service returned an invalid response. Your map pin is kept; please try again.',
        );
      }
      final address = data['address'];
      if (address == null) return null;
      if (address is! String) {
        throw const AddressLookupException(
          'The address service returned an invalid response. Your map pin is kept; please try again.',
        );
      }
      return address.trim().isEmpty ? null : address.trim();
    } on TimeoutException {
      throw const AddressLookupException(
        'Address lookup timed out. Your map pin is kept; check your connection and try again.',
      );
    }
  }
}
