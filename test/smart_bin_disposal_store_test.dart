import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/services/smart_bin_disposal_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/smart_bin_fixtures.dart';

class Fixture {
  static const userId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  final now = DateTime.now().toUtc();
  final requests = <http.Request>[];
  String? missing;
  String missingCode = 'PGRST202';
  Completer<void>? pendingHistory;
  Object? acceptedItemsResponse = ['phone_charger', 'computer_mouse'];
  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': userId, 'role': 'authenticated', 'exp': now.millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path.split('/').last;
      if (path == missing) {
        return http.Response(
          jsonEncode({'code': missingCode, 'message': 'Backend absent'}),
          404,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      Object? body;
      switch (path) {
        case 'token':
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
        case 'customer':
          body = [
            {'customer_id': customerId},
          ];
        case 'smart_bin':
          body = [binRow(now)];
        case 'get_smart_bin_accepted_items':
          body = acceptedItemsResponse;
        case 'qr_code_session':
          body = [sessionRow(now)];
        case 'disposal_record':
          if (pendingHistory != null) await pendingHistory!.future;
          body = [disposalRow(now)];
        case 'create_smart_bin_qr_session':
          body = {
            ...sessionRow(now)..remove('customer_id'),
            'server_time': now.toIso8601String(),
            'qr_payload': qrPayload,
          };
        case 'cancel_smart_bin_qr_session':
        case 'logout':
          body = null;
        default:
          throw StateError('Unexpected $path');
      }
      return http.Response(
        jsonEncode(body),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  Future<void> signIn() async {
    await client.auth.signInWithPassword(
      email: 'alice@example.com',
      password: 'test-only',
    );
  }
}

void main() {
  late Fixture fixture;
  late SupabaseSmartBinDisposalStore store;
  setUp(() {
    fixture = Fixture();
    store = SupabaseSmartBinDisposalStore(fixture.client);
  });
  tearDown(() async {
    await fixture.client.dispose();
  });

  test(
    'all reads and RPCs require authentication before network access',
    () async {
      for (final call in <Future<Object?> Function()>[
        store.bins,
        store.acceptedItems,
        store.load,
        () => store.create(binCode),
        () => store.cancel(sessionId),
        () => store.detail(disposalId),
      ]) {
        await expectLater(call(), throwsA(isA<DisposalException>()));
      }
      expect(fixture.requests, isEmpty);
    },
  );

  test(
    'accepted items use the protected read RPC without customer or bin parameters',
    () async {
      await fixture.signIn();
      expect(await store.acceptedItems(), ['phone_charger', 'computer_mouse']);
      final request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/get_smart_bin_accepted_items');
      expect(jsonDecode(request.body), isEmpty);
    },
  );
  test(
    'malformed accepted-item responses are rejected rather than using a fixed list',
    () async {
      await fixture.signIn();
      fixture.acceptedItemsResponse = {
        'items': ['usb_cable'],
      };
      await expectLater(
        store.acceptedItems(),
        throwsA(isA<DisposalException>()),
      );
    },
  );
  test(
    'history and detail resolve customer through Auth user, never supplied identity',
    () async {
      await fixture.signIn();
      final snapshot = await store.load();
      final detail = await store.detail(disposalId);
      expect(snapshot.customerId, customerId);
      expect(detail!.customerId, customerId);
      expect(detail.qrSessionId, sessionId);
      expect(detail.itemType, 'unclassified');
      expect(detail.recordedByDeviceId, 'device');
      expect(detail.deviceEventId, 'event');
      final customerReads = fixture.requests.where(
        (r) => r.url.path.endsWith('/customer'),
      );
      for (final request in customerReads) {
        expect(request.url.queryParameters['user_id'], 'eq.${Fixture.userId}');
        expect(request.url.queryParameters['customer_status'], 'eq.active');
      }
      final records = fixture.requests
          .where((r) => r.url.path.endsWith('/disposal_record'))
          .toList();
      for (final request in records) {
        expect(request.url.queryParameters['customer_id'], 'eq.$customerId');
        expect(request.method, 'GET');
      }
      expect(records.last.url.queryParameters['disposal_id'], 'eq.$disposalId');
      expect(records.first.url.queryParameters['limit'], '31');
    },
  );

  test(
    'creation and cancellation use exact Phase 2A contracts and no device or reward calls',
    () async {
      await fixture.signIn();
      final qr = await store.create(binCode);
      expect(qr.payload, qrPayload);
      expect(qr.session.customerId, customerId);
      await store.cancel(sessionId);
      final rpc = fixture.requests
          .where((r) => r.url.path.contains('/rpc/'))
          .toList();
      expect(rpc.length, 2);
      expect(jsonDecode(rpc[0].body), {'p_bin_code': binCode});
      expect(jsonDecode(rpc[1].body), {'p_qr_session_id': sessionId});
      expect(
        rpc.every(
          (r) => r.headers['authorization'] == 'Bearer ${fixture.token}',
        ),
        isTrue,
      );
    },
  );

  test(
    'all merged bin and location attributes are read without a join',
    () async {
      await fixture.signIn();
      final bin = (await store.bins()).single;
      expect(bin.binCode, 'SB-JHR-001');
      expect(bin.location.locationName, 'Community Hall');
      expect(bin.lastUpdated, fixture.now);
      expect(bin.fillLevel, 40);
      final select = fixture.requests.last.url.queryParameters['select']!;
      expect(select, contains('location_name'));
      expect(select, isNot(contains('operating_status')));
      expect(select, isNot(contains('(')));
    },
  );

  test(
    'missing RPC stays an error, with an actionable deployment message',
    () async {
      await fixture.signIn();
      fixture.missing = 'create_smart_bin_qr_session';
      try {
        await store.create(binCode);
        fail('Must not invent a QR');
      } catch (error) {
        expect(disposalErrorMessage(error), contains('not available yet'));
      }
    },
  );

  for (final code in ['42703', 'PGRST204']) {
    test(
      'missing merged columns $code show a setup error instead of invented bins',
      () async {
        await fixture.signIn();
        fixture.missing = 'smart_bin';
        fixture.missingCode = code;
        try {
          await store.bins();
          fail('Expected a backend setup error');
        } catch (error) {
          expect(disposalErrorMessage(error), contains('not available yet'));
        }
      },
    );
  }

  test('late history response is rejected after logout', () async {
    await fixture.signIn();
    fixture.pendingHistory = Completer<void>();
    final loading = store.load();
    final rejected = expectLater(loading, throwsA(isA<DisposalException>()));
    while (!fixture.requests.any(
      (r) => r.url.path.endsWith('/disposal_record'),
    )) {
      await Future<void>.delayed(Duration.zero);
    }
    await fixture.client.auth.signOut(scope: SignOutScope.local);
    fixture.pendingHistory!.complete();
    await rejected;
  });

  test('backend errors are translated without exposing database details', () {
    for (final (message, expected) in [
      ('QR creation rate limit reached. Try again later.', '5 seconds'),
      ('Bin device is offline.', 'unavailable'),
      ('A disposal is already in progress.', 'already in progress'),
      ('No cancellable session.', 'can no longer be cancelled'),
      ('secret database detail', 'Could not confirm'),
    ]) {
      expect(
        disposalErrorMessage(PostgrestException(message: message)),
        contains(expected),
      );
    }
    expect(
      disposalErrorMessage(
        const PostgrestException(message: 'private', code: '42501'),
      ),
      contains('Access was denied'),
    );
  });
}
