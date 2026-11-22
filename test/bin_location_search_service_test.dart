import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/services/bin_location_search_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<SupabaseClient> clientFor(
  Future<http.Response> Function(http.Request) handler, {
  bool signedIn = true,
}) async {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final token =
      '${part({'alg': 'HS256'})}.${part({'sub': 'admin-1', 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
    httpClient: MockClient((r) async {
      if (r.url.path.endsWith('/token')) {
        return http.Response(
          jsonEncode({
            'access_token': token,
            'refresh_token': 'refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': 'admin-1',
              'email': 'admin@example.invalid',
              'aud': 'authenticated',
              'role': 'authenticated',
              'created_at': '2026-01-01T00:00:00Z',
            },
          }),
          200,
          request: r,
          headers: {'content-type': 'application/json'},
        );
      }
      if (r.url.path.endsWith('/logout')) {
        return http.Response('', 204, request: r);
      }
      return handler(r);
    }),
  );
  addTearDown(client.dispose);
  if (signedIn) {
    await client.auth.signInWithPassword(
      email: 'admin@example.invalid',
      password: 'TestPass9',
    );
  }
  return client;
}

const result = {
  'latitude': 2.46862,
  'longitude': 102.90533,
  'label': 'Campus',
  'address': 'Campus, Segamat',
};
http.Response response(http.Request r, Object data, {int status = 200}) =>
    http.Response(
      jsonEncode(data),
      status,
      request: r,
      headers: {'content-type': 'application/json'},
    );

void main() {
  test(
    'location search sends trimmed query and parses exact selected coordinates',
    () async {
      final client = await clientFor((r) async {
        expect(r.url.path, endsWith('/search-bin-locations'));
        expect(jsonDecode(r.body), {'query': 'Campus Segamat'});
        return response(r, {
          'results': [result],
        });
      });
      final matches = await SupabaseBinLocationSearchService(
        client,
      ).search(' Campus Segamat ');
      expect(matches.single.point.latitude, 2.46862);
      expect(matches.single.point.longitude, 102.90533);
      expect(matches.single.address, 'Campus, Segamat');
    },
  );
  test('anonymous and invalid queries make no location request', () async {
    var calls = 0;
    final client = await clientFor((r) async {
      calls++;
      return response(r, {});
    }, signedIn: false);
    await expectLater(
      SupabaseBinLocationSearchService(client).search('Segamat'),
      throwsA(isA<BinLocationSearchException>()),
    );
    await client.auth.signInWithPassword(
      email: 'admin@example.invalid',
      password: 'TestPass9',
    );
    for (final query in ['ab', 'x' * 201]) {
      await expectLater(
        SupabaseBinLocationSearchService(client).search(query),
        throwsA(isA<BinLocationSearchException>()),
      );
    }
    expect(calls, 0);
  });
  test(
    'malformed search matches and out-of-range coordinates cannot become pins',
    () async {
      Object data = {
        'results': [result],
      };
      final client = await clientFor((r) async => response(r, data));
      for (final invalid in [
        {'latitude': 91, ...result, 'longitude': 181},
        {...result, 'latitude': '2.5'},
        {...result, 'address': ''},
        {'results': null},
      ]) {
        data = invalid.containsKey('results')
            ? invalid
            : {
                'results': [invalid],
              };
        await expectLater(
          SupabaseBinLocationSearchService(client).search('Segamat'),
          throwsA(isA<BinLocationSearchException>()),
        );
      }
    },
  );
  test('search HTTP failures show safe, actionable messages', () async {
    var status = 429;
    final client = await clientFor(
      (r) async =>
          response(r, {'error': 'provider apiKey=hidden'}, status: status),
    );
    for (final code in [401, 403, 429, 503]) {
      status = code;
      await expectLater(
        SupabaseBinLocationSearchService(client).search('Segamat'),
        throwsA(
          isA<BinLocationSearchException>().having(
            (e) => e.message,
            'message',
            allOf(isNot(contains('hidden')), isNot(contains('apiKey'))),
          ),
        ),
      );
    }
  });
  test(
    'late search results are discarded after the account signs out',
    () async {
      final started = Completer<void>(), reply = Completer<http.Response>();
      late http.Request request;
      final client = await clientFor((r) {
        request = r;
        started.complete();
        return reply.future;
      });
      final future = SupabaseBinLocationSearchService(client).search('Segamat');
      final checked = expectLater(
        future,
        throwsA(isA<BinLocationSearchException>()),
      );
      await started.future;
      await client.auth.signOut(scope: SignOutScope.local);
      reply.complete(
        response(request, {
          'results': [result],
        }),
      );
      await checked;
    },
  );
}
