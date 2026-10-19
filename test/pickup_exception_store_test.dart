import 'dart:convert';

import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/services/pickup_exception_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Fixture {
  static const userId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  static const bookingId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  static const taskId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  final requests = <http.Request>[];

  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': userId, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path;
      Object? body;
      if (path.endsWith('/token')) {
        body = {
          'access_token': token,
          'refresh_token': 'refresh',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': userId,
            'email': 'test@example.com',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        };
      } else if (path.endsWith('/customer_pickup_exception_details')) {
        body = {
          'booking_id': bookingId,
          'booking_status': 'exception_review',
          'pickup_task_id': taskId,
          'reason_code': 'no_show',
          'reported_at': '2026-10-18T04:00:00Z',
          'case_status': 'awaiting_customer',
          'pickup_address': '18 Jalan Maju, Segamat',
          'device_name': 'Apple iPhone 16 128GB',
          'contact_attempts': <Object>[],
        };
      } else if (path.endsWith('/customer_rebook_pickup_exception')) {
        body = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
      } else if (path.startsWith('/rest/v1/rpc/')) {
        body = null;
      } else {
        throw StateError('Unexpected ${request.method} $path');
      }
      return http.Response(
        jsonEncode(body),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );

  Future<void> signIn() => client.auth
      .signInWithPassword(email: 'test@example.com', password: 'GoodPass9')
      .then((_) {});
}

void main() {
  test('unsigned client cannot report or resolve a visit', () async {
    final fixture = _Fixture();
    addTearDown(fixture.client.dispose);
    final store = SupabasePickupExceptionStore(fixture.client);
    await expectLater(
      store.cancelBeforeInspection(_Fixture.bookingId, 'Cannot attend today'),
      throwsA(isA<PickupExceptionError>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test(
    'collector report sends evidence but never a client-decided distance',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabasePickupExceptionStore(fixture.client);
      final sampledAt = DateTime.utc(2026, 10, 18, 4, 0);
      await store.report(
        taskId: _Fixture.taskId,
        reasonCode: 'no_show',
        note: '  No one answered the door.  ',
        position: PositionSample(
          point: const LatLng(2.5200, 102.8200),
          accuracyMeters: 12,
          sampledAt: sampledAt,
        ),
      );
      expect(
        fixture.requests.last.url.path,
        endsWith('/collector_report_pickup_exception'),
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_pickup_task_id': _Fixture.taskId,
        'p_reason_code': 'no_show',
        'p_collector_note': 'No one answered the door.',
        'p_gps_lat': 2.5200,
        'p_gps_lng': 102.8200,
        'p_gps_accuracy_m': 12,
        'p_gps_sampled_at': sampledAt.toIso8601String(),
        'p_demo': false,
      });
    },
  );

  test(
    'customer response and rebooking carry the original booking ID',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabasePickupExceptionStore(fixture.client);
      final visit = await store.customerDetails(_Fixture.bookingId);
      expect(visit!.reasonCode, 'no_show');
      await store.customerRespond(
        _Fixture.bookingId,
        'dispute',
        '  I was home at the scheduled time.  ',
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_booking_id': _Fixture.bookingId,
        'p_action': 'dispute',
        'p_note': 'I was home at the scheduled time.',
      });
      final newId = await store.rebook(
        bookingId: _Fixture.bookingId,
        address: '  18 Jalan Maju, Segamat  ',
        point: const LatLng(2.5200, 102.8200),
        date: DateTime(2026, 10, 20),
        slot: '09:00-11:00',
      );
      expect(newId, 'dddddddd-dddd-dddd-dddd-dddddddddddd');
      expect(jsonDecode(fixture.requests.last.body), {
        'p_booking_id': _Fixture.bookingId,
        'p_pickup_address': '18 Jalan Maju, Segamat',
        'p_pickup_lat': 2.5200,
        'p_pickup_lng': 102.8200,
        'p_pickup_date': '2026-10-20',
        'p_pickup_time': '09:00-11:00',
      });
    },
  );
}
