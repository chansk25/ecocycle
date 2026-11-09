import 'dart:convert';
import 'dart:typed_data';

import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AppraisalFixture {
  final requests = <http.Request>[];
  int failedRecordReads = 0;
  static const ownerId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  static const quoteId = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';

  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': ownerId, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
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
            'id': ownerId,
            'email': 'alice@example.com',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-10-01T00:00:00Z',
          },
        };
      } else if (path.endsWith('/appraisal_brands')) {
        body = [
          {'brand': 'Apple'},
          {'brand': 'Samsung'},
        ];
      } else if (path.endsWith('/appraisal_price_reference')) {
        body = request.url.queryParameters['select'] == 'model'
            ? request.url.queryParameters['brand'] == 'eq.Oppo'
                  ? [
                      {'model': 'Reno 10 5G'},
                      {'model': 'Reno 10 5G'},
                      {'model': 'Reno 10 Pro 5G'},
                    ]
                  : [
                      {'model': 'iPhone 12'},
                      {'model': 'iPhone 12'},
                      {'model': 'iPhone 13'},
                    ]
            : [
                {
                  'reference_id': 42,
                  'category': 'Smartphone',
                  'brand': 'Apple',
                  'model': 'iPhone 12',
                  'capacity': '128GB',
                  'trade_in_reference_rm': 1050,
                },
              ];
      } else if (path.startsWith('/storage/v1/object/ecocycle-appraisals/')) {
        body = {'Key': path.substring('/storage/v1/object/'.length)};
      } else if (path.endsWith('/create_customer_appraisal_v2') ||
          path.endsWith('/create_customer_appraisal_with_image_check')) {
        body = quoteId;
      } else if (path.endsWith('/preview_customer_appraisal_v2')) {
        body = {
          'estimated_price': 893,
          'reference_price': 1050,
          'grade': 'B',
          'rule_version': 2,
          'condition_answers': {'unlocked': true, 'issues': <String>[]},
          'calculation_breakdown': {'factor': 0.85},
        };
      } else if (path.endsWith('/price_appraisal')) {
        if (failedRecordReads > 0) {
          failedRecordReads--;
          return http.Response(
            jsonEncode({
              'code': 'QA_READ_FAILURE',
              'message': 'Simulated read failure after a committed create.',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        body = {
          'appraisal_id': quoteId,
          'estimated_price': 893,
          'final_price': null,
          'appraisal_status': 'estimated',
          'appraised_at': '2026-10-10T10:00:00Z',
          'admin_note': null,
          'grade': 'B',
          'reference_price': 1050,
          'rule_version': 1,
          'condition_answers': {'unlocked': true, 'issues': <String>[]},
          'calculation_breakdown': {'factor': 0.85},
          'e_waste_item': {
            'brand': 'Apple',
            'model': 'iPhone 12',
            'capacity': '128GB',
          },
        };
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
  test('No session cannot submit an appraisal', () async {
    final fixture = AppraisalFixture();
    addTearDown(fixture.client.dispose);
    final store = SupabaseAppraisalStore(fixture.client);
    await expectLater(
      store.submit(
        const AppraisalSubmission(
          device: AppraisalCatalogItem(
            referenceId: 42,
            category: 'Smartphone',
            brand: 'Apple',
            model: 'iPhone 12',
            capacity: '128GB',
            tradeInReferenceRm: 1050,
          ),
          answers: AppraisalAnswers(
            unlocked: true,
            screenCondition: 'minor_scratches',
            bodyCondition: 'flawless',
            battery: 'healthy',
            biometricOk: true,
            coreFunctionsOk: true,
            camerasOk: true,
            issues: [],
          ),
        ),
      ),
      throwsA(isA<AppraisalException>()),
    );
    expect(fixture.requests, isEmpty);
  });

  test('Preview uses server pricing without saving a quote or photo', () async {
    final fixture = AppraisalFixture();
    addTearDown(fixture.client.dispose);
    await fixture.signIn();
    final store = SupabaseAppraisalStore(fixture.client);
    final quote = await store.preview(
      AppraisalSubmission(
        device: const AppraisalCatalogItem(
          referenceId: 42,
          category: 'Smartphone',
          brand: 'Apple',
          model: 'iPhone 12',
          capacity: '128GB',
          tradeInReferenceRm: 1050,
        ),
        answers: const AppraisalAnswers(
          unlocked: true,
          screenCondition: 'minor_scratches',
          bodyCondition: 'flawless',
          battery: 'healthy',
          biometricOk: true,
          coreFunctionsOk: true,
          camerasOk: true,
          issues: [],
        ),
        photoJpeg: Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
      ),
    );
    expect(quote.estimatedPrice, 893);
    expect(quote.appraisalId, isEmpty);
    expect(quote.itemId, isNull);
    final requests = fixture.requests.skip(1).toList();
    expect(requests, hasLength(1));
    expect(
      requests.single.url.path,
      endsWith('/preview_customer_appraisal_v2'),
    );
    final payload = jsonDecode(requests.single.body) as Map<String, dynamic>;
    expect(payload['p_reference_id'], 42);
    expect(payload.keys, isNot(contains('p_image_path')));
    expect(payload.keys, isNot(contains('estimated_price')));
  });

  test(
    'Catalog filters and server-priced submission omit client price',
    () async {
      final fixture = AppraisalFixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseAppraisalStore(fixture.client);
      expect(await store.brands('Smartphone'), ['Apple', 'Samsung']);
      expect(
        await store.models(
          category: 'Smartphone',
          brand: 'Apple',
          query: 'IPHONE 12',
        ),
        ['iPhone 12'],
      );
      expect(
        await store.models(
          category: 'Smartphone',
          brand: 'Oppo',
          query: 'reno',
        ),
        ['Reno 10 5G', 'Reno 10 Pro 5G'],
      );
      expect(
        await store.models(category: 'Smartphone', brand: 'Oppo', query: 'PRO'),
        ['Reno 10 Pro 5G'],
      );
      expect(
        fixture.requests
            .where(
              (request) =>
                  request.url.path.endsWith('/appraisal_price_reference') &&
                  request.url.queryParameters['brand'] == 'eq.Oppo',
            )
            .length,
        1,
      );
      final devices = await store.variants(
        category: 'Smartphone',
        brand: 'Apple',
        model: 'iPhone 12',
      );
      expect(devices.single.referenceId, 42);
      final search = fixture.requests.singleWhere(
        (request) =>
            request.url.path.endsWith('/appraisal_price_reference') &&
            request.url.queryParameters['select'] != 'model',
      );
      expect(search.url.queryParameters['brand'], 'eq.Apple');
      expect(search.url.queryParameters['category'], 'eq.Smartphone');
      expect(search.url.queryParameters['model'], 'eq.iPhone 12');

      final quote = await store.submit(
        AppraisalSubmission(
          device: devices.single,
          answers: const AppraisalAnswers(
            unlocked: true,
            screenCondition: 'minor_scratches',
            bodyCondition: 'flawless',
            battery: 'healthy',
            biometricOk: true,
            coreFunctionsOk: true,
            camerasOk: true,
            issues: [],
          ),
          photoJpeg: Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]),
        ),
      );
      expect(quote.estimatedPrice, 893);
      expect(quote.conditionAnswers['unlocked'], isTrue);
      final upload = fixture.requests.singleWhere(
        (request) => request.url.path.startsWith(
          '/storage/v1/object/ecocycle-appraisals/',
        ),
      );
      expect(upload.url.path, contains('/${AppraisalFixture.ownerId}/'));
      final rpc = fixture.requests.singleWhere(
        (request) => request.url.path.endsWith('/create_customer_appraisal_v2'),
      );
      final payload = jsonDecode(rpc.body) as Map<String, dynamic>;
      expect(payload['p_reference_id'], 42);
      expect(payload['p_screen_condition'], 'minor_scratches');
      expect(payload['p_body_condition'], 'flawless');
      expect(payload['p_unlocked'], true);
      expect(payload['p_issues'], isEmpty);
      expect(
        payload['p_image_path'],
        startsWith('${AppraisalFixture.ownerId}/'),
      );
      expect(payload.keys, isNot(contains('estimated_price')));
      expect(payload.keys, isNot(contains('final_price')));
      expect(payload.keys, isNot(contains('customer_id')));
    },
  );
}
