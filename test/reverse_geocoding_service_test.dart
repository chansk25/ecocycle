import 'dart:convert';

import 'package:ecocycle/src/services/reverse_geocoding_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const point = LatLng(1.86980, 102.94622);

SupabaseReverseGeocodingService service(
  Future<http.Response> Function(http.Request) respond,
) {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(respond),
  );
  addTearDown(client.dispose);
  return SupabaseReverseGeocodingService(client);
}

http.Response jsonResponse(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('a successful lookup keeps the exact selected coordinates', () async {
    final lookup = service((request) async {
      expect(request.method, 'POST');
      expect(request.url.path, '/functions/v1/reverse-geocode');
      expect(jsonDecode(request.body), {
        'lat': point.latitude,
        'lon': point.longitude,
      });
      return jsonResponse({'address': '  Jalan Setia Jaya 12, Johor  '});
    });
    expect(await lookup.addressAt(point), 'Jalan Setia Jaya 12, Johor');
  });

  test(
    'upstream HTTP 403 is a service failure, not a missing address',
    () async {
      var calls = 0;
      final lookup = service((_) async {
        calls++;
        return jsonResponse({
          'error': 'Address lookup unavailable.',
          'code': 'upstream_http',
          'upstream_status': 403,
        }, 503);
      });
      await expectLater(
        lookup.addressAt(point),
        throwsA(
          isA<AddressLookupException>().having(
            (e) => e.message,
            'message',
            contains('temporarily unavailable'),
          ),
        ),
      );
      expect(calls, 1);
    },
  );

  test(
    'a genuinely empty geocoder result remains a no-address result',
    () async {
      expect(
        await service(
          (_) async => jsonResponse({'address': null}),
        ).addressAt(point),
        isNull,
      );
    },
  );

  for (final body in [
    <String, Object?>{},
    {'address': 7},
    'not an address response',
  ]) {
    test(
      'malformed success payload is not treated as no-address: $body',
      () async {
        await expectLater(
          service((_) async => jsonResponse(body)).addressAt(point),
          throwsA(
            isA<AddressLookupException>().having(
              (e) => e.message,
              'message',
              contains('invalid response'),
            ),
          ),
        );
      },
    );
  }

  test(
    'a busy service gets one retry and returns the recovered address',
    () async {
      var calls = 0;
      final lookup = service(
        (_) async => ++calls == 1
            ? jsonResponse({'error': 'Please retry shortly.'}, 429)
            : jsonResponse({'address': 'Jalan Setia Jaya 12'}),
      );
      expect(await lookup.addressAt(point), 'Jalan Setia Jaya 12');
      expect(calls, 2);
    },
  );

  test('a repeatedly busy service stops after the bounded retry', () async {
    var calls = 0;
    final lookup = service((_) async {
      calls++;
      return jsonResponse({'error': 'Busy'}, 429);
    });
    await expectLater(
      lookup.addressAt(point),
      throwsA(
        isA<AddressLookupException>().having(
          (e) => e.message,
          'message',
          contains('busy'),
        ),
      ),
    );
    expect(calls, 2);
  });

  test(
    'an expired sign-in requests sign-in instead of reporting no address',
    () async {
      await expectLater(
        service(
          (_) async => jsonResponse({'error': 'Sign in again.'}, 401),
        ).addressAt(point),
        throwsA(
          isA<AddressLookupException>().having(
            (e) => e.message,
            'message',
            contains('Sign in again'),
          ),
        ),
      );
    },
  );

  test('network failure preserves a readable service error', () async {
    await expectLater(
      service(
        (_) async => throw http.ClientException('Offline'),
      ).addressAt(point),
      throwsA(isA<AddressLookupException>()),
    );
  });
}
