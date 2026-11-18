import 'dart:convert';

import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _BookingFixture {
  final requests = <http.Request>[];
  static const userId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  static const itemId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  static const bookingId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';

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
            'email': 'alice@example.com',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        };
      } else if (path.endsWith('/create_customer_pickup_booking')) {
        body = bookingId;
      } else if (path.endsWith('/pickup_slot_availability_at')) {
        body = [
          {'slot': '09:00-11:00', 'capacity': 2, 'booked': 2, 'available': 0},
          {'slot': '11:00-13:00', 'capacity': 2, 'booked': 1, 'available': 1},
        ];
      } else if (path.endsWith('/change_customer_booking') ||
          path.endsWith('/customer_refresh_handover_code')) {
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
      .signInWithPassword(email: 'alice@example.com', password: 'GoodPass9')
      .then((_) {});
}

void main() {
  test('Booking RPC requires a signed-in user', () async {
    final fixture = _BookingFixture();
    addTearDown(fixture.client.dispose);
    await expectLater(
      SupabaseBookingStore(fixture.client).create(
        itemId: _BookingFixture.itemId,
        pickupAddress: '18 Jalan Maju, Segamat',
        pickupPoint: const LatLng(2.5149, 102.8158),
        pickupDate: DateTime(2026, 10, 15),
        pickupTime: '09:00-11:00',
        dataRemovalConfirmed: true,
        factoryResetAllowed: true,
        wipeCertificateRequested: false,
        payout: const PayoutDetails.cash(),
      ),
      throwsA(isA<BookingException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test(
    'Booking creation sends the visit, wipe consent and payout to the RPC',
    () async {
      final fixture = _BookingFixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseBookingStore(fixture.client);
      final id = await store.create(
        itemId: _BookingFixture.itemId,
        pickupAddress: ' 18 Jalan Maju, Segamat ',
        pickupPoint: const LatLng(2.5149, 102.8158),
        pickupDate: DateTime(2026, 10, 15),
        pickupTime: '09:00-11:00',
        dataRemovalConfirmed: true,
        factoryResetAllowed: true,
        wipeCertificateRequested: true,
        payout: const PayoutDetails.bank(
          accountName: ' Alice Tan ',
          accountRef: ' 1234 5678 90 ',
          bankName: 'Maybank',
        ),
      );
      expect(id, _BookingFixture.bookingId);
      final request = fixture.requests.last;
      expect(request.url.path, endsWith('/create_customer_pickup_booking'));
      expect(jsonDecode(request.body), {
        'p_item_id': _BookingFixture.itemId,
        'p_pickup_address': '18 Jalan Maju, Segamat',
        'p_pickup_date': '2026-10-15',
        'p_pickup_time': '09:00-11:00',
        'p_pickup_lat': 2.5149,
        'p_pickup_lng': 102.8158,
        'p_data_removal_confirmed': true,
        'p_factory_reset_allowed': true,
        'p_wipe_certificate_requested': true,
        'p_payout_method': 'bank_transfer',
        'p_payout_account_name': 'Alice Tan',
        'p_payout_account_ref': '1234 5678 90',
        'p_payout_bank_name': 'Maybank',
      });
      expect(request.body, isNot(contains('estimated_price')));
      expect(request.body, isNot(contains('customer_id')));
    },
  );

  test('Slot availability and a new handover code use guarded RPCs', () async {
    final fixture = _BookingFixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseBookingStore(fixture.client);
    final slots = await store.slotAvailability(DateTime(2026, 10, 22));
    expect(jsonDecode(fixture.requests.last.body), {
      'p_date': '2026-10-22',
      'p_lat': null,
      'p_lng': null,
    });
    expect(slots.first.full, isTrue);
    expect(slots.last.available, 1);
    await store.slotAvailability(
      DateTime(2026, 10, 22),
      pickupPoint: const LatLng(2.5149, 102.8158),
    );
    expect(jsonDecode(fixture.requests.last.body), {
      'p_date': '2026-10-22',
      'p_lat': 2.5149,
      'p_lng': 102.8158,
    });
    await store.refreshHandoverCode(_BookingFixture.bookingId);
    expect(
      fixture.requests.last.url.path,
      endsWith('/customer_refresh_handover_code'),
    );
    expect(jsonDecode(fixture.requests.last.body), {
      'p_booking_id': _BookingFixture.bookingId,
    });
  });

  test('Cancellation and rescheduling use the guarded RPC', () async {
    final fixture = _BookingFixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseBookingStore(fixture.client);
    await store.cancel(_BookingFixture.bookingId);
    expect(jsonDecode(fixture.requests.last.body), {
      'p_booking_id': _BookingFixture.bookingId,
      'p_action': 'cancel',
    });
    await store.reschedule(
      bookingId: _BookingFixture.bookingId,
      pickupDate: DateTime(2026, 10, 16),
      pickupTime: '14:00-16:00',
    );
    expect(jsonDecode(fixture.requests.last.body), {
      'p_booking_id': _BookingFixture.bookingId,
      'p_action': 'reschedule',
      'p_pickup_date': '2026-10-16',
      'p_pickup_time': '14:00-16:00',
    });
  });
}
