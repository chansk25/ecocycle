import 'dart:convert';

import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service_test.dart' show session;

/// A signed-in client whose Edge Function calls get [respond]'s answer.
Future<SupabaseClient> clientAnswering(
  http.Response Function(http.Request request) respond,
) async {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async => respond(request)),
  );
  final saved = session();
  await client.auth.recoverSession(
    jsonEncode({
      ...saved,
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    }),
  );
  return client;
}

http.Response jsonResponse(
  Object body,
  int status, {
  Map<String, String> headers = const {},
}) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json', ...headers},
);

void main() {
  for (final body in [
    {},
    {'state': 'unknown'},
    {'state': 'failed'},
  ]) {
    test('unexpected refund response never implies success: $body', () async {
      final client = await clientAnswering((_) => jsonResponse(body, 200));
      addTearDown(client.dispose);
      await expectLater(
        SupabaseMarketplaceStore(client).refundReturn('return-1'),
        throwsA(isA<MarketplaceCheckoutException>()),
      );
    });
  }
  test(
    'Dashboard refund is verified by Edge Function rather than trusted client RPC',
    () async {
      late http.Request sent;
      final client = await clientAnswering((r) {
        sent = r;
        return jsonResponse({'state': 'refunded'}, 200);
      });
      addTearDown(client.dispose);
      await SupabaseMarketplaceStore(
        client,
      ).recordManualRefund('return-1', 're_verified');
      expect(sent.url.path, endsWith('/functions/v1/marketplace-refund'));
      expect(jsonDecode(sent.body), {
        'return_id': 'return-1',
        'verify_refund_id': 're_verified',
      });
    },
  );

  test(
    'a refund function missing from Supabase says it is not deployed',
    () async {
      // The Supabase gateway answers an unknown function with a relay error.
      final client = await clientAnswering(
        (_) => jsonResponse(
          {'code': 'NOT_FOUND', 'message': 'Requested function was not found'},
          404,
          headers: {'x-relay-error': 'true'},
        ),
      );
      addTearDown(client.dispose);
      await expectLater(
        SupabaseMarketplaceStore(client).refundReturn('return-1'),
        throwsA(
          isA<MarketplaceCheckoutException>().having(
            (e) => e.message,
            'message',
            contains('not deployed'),
          ),
        ),
      );
    },
  );

  test('a refund the function refuses shows its reason', () async {
    final client = await clientAnswering(
      (_) =>
          jsonResponse({'error': 'Approve the request before refunding.'}, 409),
    );
    addTearDown(client.dispose);
    await expectLater(
      SupabaseMarketplaceStore(client).refundReturn('return-1'),
      throwsA(
        isA<MarketplaceCheckoutException>().having(
          (e) => e.message,
          'message',
          'Approve the request before refunding.',
        ),
      ),
    );
  });

  test('a pending Stripe refund is reported as not finished', () async {
    late http.Request sent;
    final client = await clientAnswering((request) {
      sent = request;
      return jsonResponse({'state': 'pending', 'refund_id': 're_1'}, 202);
    });
    addTearDown(client.dispose);
    expect(
      await SupabaseMarketplaceStore(client).refundReturn('return-1'),
      isFalse,
    );
    expect(sent.url.path, endsWith('/functions/v1/marketplace-refund'));
    expect(jsonDecode(sent.body), {'return_id': 'return-1'});
  });

  test('a recorded refund is reported as finished', () async {
    final client = await clientAnswering(
      (_) => jsonResponse({'state': 'refunded', 'refund_id': 're_1'}, 200),
    );
    addTearDown(client.dispose);
    expect(
      await SupabaseMarketplaceStore(client).refundReturn('return-1'),
      isTrue,
    );
  });
}
