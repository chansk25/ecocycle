import 'dart:convert';

import 'package:ecocycle/src/services/home_collection_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:latlong2/latlong.dart';

class _Fixture {
  int temporaryFailures = 0;
  final requests = <http.Request>[];
  static const userId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  static const bookingId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  static const collectorId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
  static const taskId = 'dddddddd-dddd-dddd-dddd-dddddddddddd';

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
            'email': 'staff@example.com',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        };
      } else if (path.endsWith('/home_collection_jobs')) {
        if (temporaryFailures > 0) {
          temporaryFailures--;
          throw http.ClientException('Connection interrupted');
        }
        body = [
          {
            'booking_id': bookingId,
            'customer_id': userId,
            'item_id': taskId,
            'pickup_address': '18 Jalan Maju, Segamat',
            'pickup_date': '2026-10-20',
            'pickup_time': '09:00-11:00',
            'booking_status': 'assigned',
            'created_at': '2026-10-18T02:00:00Z',
            'customer_name': 'Customer A',
            'device_name': 'iPhone 16',
            'pickup_task_id': taskId,
            'collector_id': collectorId,
            'task_status': 'assigned',
            'wipe_started_at': '2026-10-24T02:00:00Z',
            'wipe_completed_at': '2026-10-24T03:00:00Z',
            'wipe_note': 'Verified at facility',
          },
        ];
      } else if (path.endsWith('/pickup_exception') &&
          request.method == 'GET') {
        body = [];
      } else if (path.endsWith('/admin_decide_booking') ||
          path.endsWith('/admin_assign_pickup') ||
          path.endsWith('/collector_advance_pickup') ||
          path.endsWith('/collector_mark_arrival') ||
          path.endsWith('/admin_start_data_wipe') ||
          path.endsWith('/admin_issue_wipe_certificate') ||
          path.endsWith('/admin_finalize_pickup_price')) {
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
      .signInWithPassword(email: 'staff@example.com', password: 'GoodPass9')
      .then((_) {});
}

void main() {
  test(
    'collector job reads recover from one transient connection failure',
    () async {
      final fixture = _Fixture()..temporaryFailures = 1;
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseHomeCollectionStore(
        fixture.client,
        CollectionRole.collector,
      );
      expect((await store.loadJobs()).single.bookingId, _Fixture.bookingId);
      expect(
        fixture.requests.where(
          (r) => r.url.path.endsWith('/home_collection_jobs'),
        ),
        hasLength(2),
      );
    },
  );
  test('wipe actions send only the booking ID to the guarded RPCs', () async {
    final fixture = _Fixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseHomeCollectionStore(
      fixture.client,
      CollectionRole.admin,
    );
    await store.startDataWipe(_Fixture.bookingId);
    expect(fixture.requests.last.url.path, endsWith('/admin_start_data_wipe'));
    expect(jsonDecode(fixture.requests.last.body), {
      'p_booking_id': _Fixture.bookingId,
    });
    await store.issueWipeCertificate(_Fixture.bookingId);
    expect(
      fixture.requests.last.url.path,
      endsWith('/admin_issue_wipe_certificate'),
    );
    expect(jsonDecode(fixture.requests.last.body), {
      'p_booking_id': _Fixture.bookingId,
    });
    final first = store.loadJobs();
    final second = store.loadJobs();
    expect(identical(first, second), isTrue);
    final job = (await first).single;
    expect(job.wipeStartedAt, DateTime.parse('2026-10-24T02:00:00Z').toLocal());
    expect(
      job.wipeCompletedAt,
      DateTime.parse('2026-10-24T03:00:00Z').toLocal(),
    );
    expect(job.wipeNote, 'Verified at facility');
    expect(
      fixture.requests.where(
        (r) => r.url.path.endsWith('/home_collection_jobs'),
      ),
      hasLength(1),
    );
  });

  test('unsigned client cannot call staff RPCs', () async {
    final fixture = _Fixture();
    addTearDown(fixture.client.dispose);
    final store = SupabaseHomeCollectionStore(
      fixture.client,
      CollectionRole.admin,
    );
    await expectLater(
      store.decideBooking(_Fixture.bookingId, 'confirm'),
      throwsA(isA<CollectionException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test(
    'admin requests contain booking and chosen collector but no user role',
    () async {
      final fixture = _Fixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseHomeCollectionStore(
        fixture.client,
        CollectionRole.admin,
      );
      await store.decideBooking(_Fixture.bookingId, 'confirm');
      expect(fixture.requests.last.url.path, endsWith('/admin_decide_booking'));
      expect(jsonDecode(fixture.requests.last.body), {
        'p_booking_id': _Fixture.bookingId,
        'p_action': 'confirm',
      });
      await store.assignPickup(_Fixture.bookingId, _Fixture.collectorId);
      expect(jsonDecode(fixture.requests.last.body), {
        'p_booking_id': _Fixture.bookingId,
        'p_collector_id': _Fixture.collectorId,
      });
      await store.finalizePrice(_Fixture.bookingId, 700, 'Screen inspected');
      expect(jsonDecode(fixture.requests.last.body), {
        'p_booking_id': _Fixture.bookingId,
        'p_final_price': 700.0,
        'p_admin_note': 'Screen inspected',
      });
    },
  );

  test('collector progress identifies only the task and next state', () async {
    final fixture = _Fixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseHomeCollectionStore(
      fixture.client,
      CollectionRole.collector,
    );
    await store.advancePickup(_Fixture.taskId, 'en_route');
    expect(
      fixture.requests.last.url.path,
      endsWith('/collector_advance_pickup'),
    );
    expect(jsonDecode(fixture.requests.last.body), {
      'p_pickup_task_id': _Fixture.taskId,
      'p_next_status': 'en_route',
      'p_proof_image_url': null,
      'p_demo': false,
    });
    final jobs = await store.loadJobs();
    expect(jobs.single.pickupTaskId, _Fixture.taskId);
    expect(jobs.single.customerName, 'Customer A');
  });

  test('arrival sends the GPS reading for the server distance check', () async {
    final fixture = _Fixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseHomeCollectionStore(
      fixture.client,
      CollectionRole.collector,
    );
    await store.markArrival(
      _Fixture.taskId,
      position: PositionSample(
        point: const LatLng(2.52, 102.82),
        accuracyMeters: 12,
        sampledAt: DateTime.utc(2026, 10, 20, 2),
      ),
    );
    expect(fixture.requests.last.url.path, endsWith('/collector_mark_arrival'));
    expect(jsonDecode(fixture.requests.last.body), {
      'p_pickup_task_id': _Fixture.taskId,
      'p_latitude': 2.52,
      'p_longitude': 102.82,
      'p_accuracy_m': 12,
      'p_sampled_at': '2026-10-20T02:00:00.000Z',
      'p_demo': false,
    });
    await store.markArrival(_Fixture.taskId, demo: true);
    expect(jsonDecode(fixture.requests.last.body), {
      'p_pickup_task_id': _Fixture.taskId,
      'p_latitude': null,
      'p_longitude': null,
      'p_accuracy_m': null,
      'p_sampled_at': null,
      'p_demo': true,
    });
  });
}
