import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/services/smart_bin_demo_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/smart_bin_demo_fixtures.dart';

void main() {
  late SupabaseClient client;
  late SupabaseSmartBinDemoStore store;
  late List<http.Request> calls;
  Completer<void>? blocked;
  String? failure;
  setUp(() {
    calls = [];
    blocked = null;
    failure = null;
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    final token =
        '${part({'alg': 'HS256'})}.${part({'sub': 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
    client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        calls.add(request);
        final path = request.url.path.split('/').last;
        if (path == failure) {
          return http.Response(
            jsonEncode({'code': 'PGRST202', 'message': 'Function missing'}),
            404,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        Object? value;
        if (path == 'token') {
          value = {
            'access_token': token,
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa',
              'email': 'test@example.com',
              'app_metadata': {},
              'user_metadata': {},
              'created_at': '2026-01-01T00:00:00Z',
            },
          };
        } else if (path == 'logout') {
          value = null;
        } else {
          if (blocked != null) await blocked!.future;
          value = demoResponse();
        }
        return http.Response(
          jsonEncode(value),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    store = SupabaseSmartBinDemoStore(client);
  });
  tearDown(() async {
    await client.dispose();
  });
  Future<void> login() async {
    await client.auth.signInWithPassword(
      email: 'test@example.com',
      password: 'test-only',
    );
  }

  test('demo store denies anonymous calls before network access', () async {
    await expectLater(store.load(), throwsA(isA<SmartBinDemoException>()));
    await expectLater(
      store.step('create', {}),
      throwsA(isA<SmartBinDemoException>()),
    );
    expect(calls, isEmpty);
  });
  test('demo calls only fixed sandbox RPCs using the customer JWT', () async {
    await login();
    await store.load();
    await store.step('create', {'p_bin_code': 'BASE-BIN'});
    await store.access(' test@example.com ', true);
    final rpcs = calls.where((r) => r.url.path.contains('/rpc/')).toList();
    expect(rpcs.map((r) => r.url.path.split('/').last), [
      'get_smart_bin_demo',
      'smart_bin_demo_step',
      'admin_set_smart_bin_demo_access',
    ]);
    expect(jsonDecode(rpcs[1].body), {
      'p_action': 'create',
      'p_bin_code': 'BASE-BIN',
    });
    expect(jsonDecode(rpcs[2].body), {
      'p_email': 'test@example.com',
      'p_enabled': true,
    });
    expect(
      rpcs.every((r) => r.headers['authorization']!.startsWith('Bearer ')),
      isTrue,
    );
    expect(
      rpcs.any(
        (r) =>
            r.url.path.contains('reward_transaction') ||
            r.url.path.contains('device'),
      ),
      isFalse,
    );
  });
  test('missing demo installation has a readable setup error', () async {
    await login();
    failure = 'get_smart_bin_demo';
    try {
      await store.load();
      fail('Expected setup error');
    } catch (e) {
      expect(smartBinDemoError(e), contains('not installed yet'));
    }
  });
  test('a late demo RPC response is rejected after sign-out', () async {
    await login();
    blocked = Completer<void>();
    final future = store.load();
    final expected = expectLater(future, throwsA(isA<SmartBinDemoException>()));
    while (!calls.any((r) => r.url.path.endsWith('get_smart_bin_demo'))) {
      await Future<void>.delayed(Duration.zero);
    }
    await client.auth.signOut();
    blocked!.complete();
    await expected;
  });
}
