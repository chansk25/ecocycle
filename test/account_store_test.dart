import 'dart:convert';

import 'package:ecocycle/src/services/account_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AccountFixture {
  AccountFixture(this.id);

  final String id;
  final requests = <http.Request>[];
  late final profile = <String, dynamic>{
    'id': id,
    'display_name': 'Alice Tan',
    'email': 'alice@example.com',
    'phone': null,
    'address': null,
    'role': 'customer',
    'status': 'active',
    'created_at': '2026-10-01T00:00:00Z',
    'reward_points': 0,
    'avatar_path': null,
  };
  late final customer = <String, dynamic>{
    'customer_id': 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb',
    'user_id': id,
    'default_address': null,
    'preferred_contact': null,
    'customer_status': 'active',
    'created_at': '2026-10-01T00:00:00Z',
    'pickup_lat': null,
    'pickup_lng': null,
  };

  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': id, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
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
            'id': id,
            'email': 'alice@example.com',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        };
      } else if (path.endsWith('/profiles')) {
        if (request.method == 'PATCH') {
          profile.addAll(jsonDecode(request.body) as Map<String, dynamic>);
          body = {'id': id};
        } else {
          body = [profile];
        }
      } else if (path.endsWith('/customer')) {
        body = [customer];
      } else if (path.endsWith('/set_customer_pickup_address')) {
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        profile['address'] = params['new_address'];
        customer['default_address'] = params['new_address'];
        customer['preferred_contact'] = params['new_preferred_contact'];
        customer['pickup_lat'] = params['new_lat'];
        customer['pickup_lng'] = params['new_lng'];
        return http.Response('', 204, request: request);
      } else if (path.endsWith('/set_customer_avatar_path')) {
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        profile['avatar_path'] = params['new_path'];
        return http.Response('', 204, request: request);
      } else if (path.contains('/storage/v1/object/sign/ecocycle-avatars/')) {
        body = {
          'signedURL': '/object/sign/ecocycle-avatars/$id/photo.png?token=demo',
        };
      } else if (path.startsWith('/storage/v1/object/ecocycle-avatars/')) {
        body = {'Key': path.substring('/storage/v1/object/'.length)};
      } else if (path == '/storage/v1/object/ecocycle-avatars' &&
          request.method == 'DELETE') {
        body = <Object>[];
      } else {
        throw StateError('Unexpected request: ${request.method} $path');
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
      password: 'GoodPass9',
    );
  }
}

void main() {
  const ownerId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';

  test('No session cannot read or write customer account data', () async {
    final fixture = AccountFixture(ownerId);
    addTearDown(fixture.client.dispose);
    final store = SupabaseAccountStore(fixture.client);
    await expectLater(store.load(), throwsA(isA<AccountDataException>()));
    await expectLater(
      store.savePersonalInfo(fullName: 'Alice Tan'),
      throwsA(isA<AccountDataException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test('Read and edit only the signed-in profile identity', () async {
    final fixture = AccountFixture(ownerId);
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseAccountStore(fixture.client);
    final before = await store.load();
    expect(before.user.fullName, 'Alice Tan');
    expect(before.customer.userId, ownerId);
    expect(before.user.createdAt.year, 2026);

    final updated = await store.savePersonalInfo(
      fullName: 'Alice Lim',
      phoneNo: '+60123456789',
    );
    expect(updated.user.fullName, 'Alice Lim');
    expect(updated.user.phoneNo, '+60123456789');
    final write = fixture.requests.singleWhere((r) => r.method == 'PATCH');
    expect(write.url.queryParameters['id'], 'eq.$ownerId');
    expect(jsonDecode(write.body), {
      'display_name': 'Alice Lim',
      'phone': '+60123456789',
    });
    for (final read in fixture.requests.where((r) => r.method == 'GET')) {
      expect(
        read.url.queryParameters[read.url.path.endsWith('/customer')
            ? 'user_id'
            : 'id'],
        'eq.$ownerId',
      );
    }
  });

  test(
    'Pickup address saves the map point and both dictionary addresses',
    () async {
      final fixture = AccountFixture(ownerId);
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseAccountStore(fixture.client);
      final updated = await store.savePickupAddress(
        address: ' 18 Jalan Maju, Segamat, Johor ',
        point: const LatLng(2.5149, 102.8158),
        preferredContact: 'phone',
      );
      expect(updated.user.address, '18 Jalan Maju, Segamat, Johor');
      expect(updated.customer.defaultAddress, updated.user.address);
      expect(updated.customer.pickupPoint, const LatLng(2.5149, 102.8158));
      expect(updated.customer.preferredContact, 'phone');
      final rpc = fixture.requests.singleWhere(
        (r) => r.url.path.endsWith('/set_customer_pickup_address'),
      );
      expect(jsonDecode(rpc.body), {
        'new_address': '18 Jalan Maju, Segamat, Johor',
        'new_lat': 2.5149,
        'new_lng': 102.8158,
        'new_preferred_contact': 'phone',
      });
    },
  );

  test(
    'Avatar upload, signed read and removal stay under the user folder',
    () async {
      final fixture = AccountFixture(ownerId);
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseAccountStore(fixture.client);
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/7JkAAAAASUVORK5CYII=',
      );

      final uploaded = await store.saveAvatar(png);
      final path = uploaded.user.avatarPath!;
      expect(path, startsWith('$ownerId/'));
      expect(path, endsWith('.png'));
      expect(uploaded.avatarUrl, contains('/object/sign/ecocycle-avatars/'));
      final upload = fixture.requests.singleWhere(
        (request) =>
            request.method == 'POST' &&
            request.url.path.startsWith('/storage/v1/object/ecocycle-avatars/'),
      );
      expect(upload.url.path, endsWith(path));
      final imageStart = upload.bodyBytes.indexOf(png.first);
      expect(imageStart, greaterThanOrEqualTo(0));
      expect(
        upload.bodyBytes.sublist(imageStart, imageStart + png.length),
        png,
      );

      final removed = await store.removeAvatar();
      expect(removed.user.avatarPath, isNull);
      expect(removed.avatarUrl, isNull);
      final deletion = fixture.requests.singleWhere(
        (request) =>
            request.method == 'DELETE' &&
            request.url.path.endsWith('/ecocycle-avatars'),
      );
      expect(jsonDecode(deletion.body), {
        'prefixes': [path],
      });
    },
  );
}
