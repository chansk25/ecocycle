import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/inspection_pricing_data.dart';
import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/models/screen_photo_check.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Fixture {
  static const user = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  static const task = 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb';
  final requests = <http.Request>[];
  String failure = '';
  String token() {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': user, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.fixture';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'fixture-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((r) async {
      requests.add(r);
      final path = r.url.path;
      if (path.endsWith('/token')) {
        return response({
          'access_token': token(),
          'refresh_token': 'fixture',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': user,
            'email': 'collector@example.invalid',
            'aud': 'authenticated',
            'app_metadata': {},
            'user_metadata': {},
            'created_at': '2026-11-16T00:00:00Z',
          },
        });
      }
      if (path.contains('/storage/v1/object/')) {
        if (r.method == 'DELETE') return response([]);
        return response({'Key': path.split('/object/').last});
      }
      if (path.endsWith('/collector_submit_inspection_v3')) {
        if (failure == 'database') {
          return response({'code': 'P0001', 'message': 'Stale preview'}, 400);
        }
        if (failure == 'transport') {
          throw http.ClientException('Connection interrupted');
        }
        return http.Response('', 204, request: r);
      }
      if (path.endsWith('/collector_preview_inspection')) {
        return response({
          'recommended_price': 750,
          'preview_token': 'current-preview',
          'category': 'Smartphone',
          'original_estimate': 1000,
          'original_answers': {},
          'pricing_snapshot': {},
          'calculation_breakdown': {},
        });
      }
      if (path.endsWith('/staff_inspection_review')) return response(null);
      throw StateError('Unexpected request $path');
    }),
  );
  http.Response response(Object? value, [int status = 200]) => http.Response(
    jsonEncode(value),
    status,
    headers: {'content-type': 'application/json'},
    request: requests.last,
  );
  late final store = SupabaseOnsiteCollectionStore(client);
  Future<void> login() async {
    await client.auth.signInWithPassword(
      email: 'collector@example.invalid',
      password: 'fixture-only',
    );
    requests.clear();
  }

  final bytes = Uint8List.fromList([255, 216, 255, 217]);
  OnsiteInspectionSubmission submission({
    bool wrongHash = false,
    List<Uint8List> supporting = const [],
  }) => OnsiteInspectionSubmission(
    taskId: task,
    answers: const AppraisalAnswers(
      unlocked: true,
      screenCondition: 'flawless',
      bodyCondition: 'flawless',
      battery: 'healthy',
      biometricOk: true,
      coreFunctionsOk: true,
      camerasOk: true,
      issues: [],
    ),
    report: 'Physical inspection performed for a synthetic service test.',
    proposedPrice: 750,
    proofJpeg: bytes,
    supportingPhotos: supporting,
    dataRemoval: 'customer_removed',
    previewToken: 'current-preview',
    imageCheck: InspectionPhotoCheck(
      result: ScreenPhotoResult(
        prediction: 'inconclusive',
        modelVersion: 'fixture-only',
        imageSha256: wrongHash ? 'wrong' : sha256.convert(bytes).toString(),
        reason: 'Synthetic result.',
      ),
      declaredScreen: 'flawless',
      confirmedScreen: 'flawless',
      resolutionNote:
          'Actual screen checked physically before sending the offer.',
    ),
  );
}

void main() {
  late _Fixture f;
  setUp(() async {
    f = _Fixture();
    await f.login();
  });
  tearDown(() => f.client.dispose());
  test('preview and staff read use the guarded RPC contracts', () async {
    final preview = await f.store.previewInspection(_Fixture.task, {
      'screen_condition': 'flawless',
    });
    expect(preview.recommendedPrice, 750);
    expect(preview.previewToken, 'current-preview');
    expect(await f.store.loadStaffReview('booking'), isNull);
    expect(jsonDecode(f.requests.last.body), {'p_booking_id': 'booking'});
  });
  test(
    'save binds uploaded object, exact photo hash and current preview',
    () async {
      await f.store.submitInspection(f.submission());
      expect(f.requests.length, 2);
      final payload = jsonDecode(f.requests.last.body) as Map;
      expect(
        f.requests.last.url.path,
        endsWith('/collector_submit_inspection_v3'),
      );
      expect(
        payload['p_proof_image_url'],
        startsWith('${_Fixture.user}/${_Fixture.task}/'),
      );
      expect(payload['p_preview_token'], 'current-preview');
      expect(
        payload['p_image_check']['image_sha256'],
        sha256.convert(f.bytes).toString(),
      );
      // Storage sends a multipart body with the JPEG bytes inside it.
      final upload = f.requests.first.bodyBytes;
      final start = upload.indexOf(255);
      expect(start, greaterThanOrEqualTo(0));
      expect(upload.sublist(start, start + f.bytes.length), f.bytes);
    },
  );
  test(
    'sends one selected AI image and two ordered supporting files',
    () async {
      await f.store.submitInspection(
        f.submission(
          supporting: [
            Uint8List.fromList([1, 2]),
            Uint8List.fromList([3, 4]),
          ],
        ),
      );
      final body = jsonDecode(f.requests.last.body);
      final paths = [body['p_proof_image_url'], ...body['p_supporting_photos']];
      expect(paths.toSet().length, 3);
      expect(
        f.requests
            .take(3)
            .map((r) => r.url.path.split('/ecocycle-pickup-proofs/').last),
        paths,
      );
      expect(
        body['p_image_check']['image_sha256'],
        sha256.convert(f.bytes).toString(),
      );
    },
  );
  test('changed photo is refused before any upload', () async {
    await expectLater(
      f.store.submitInspection(f.submission(wrongHash: true)),
      throwsException,
    );
    expect(f.requests, isEmpty);
  });
  test('database rejection cleans the unused proof', () async {
    f.failure = 'database';
    await expectLater(
      f.store.submitInspection(f.submission()),
      throwsA(isA<PostgrestException>()),
    );
    expect(f.requests.last.method, 'DELETE');
    final submitted = jsonDecode(f.requests[1].body)['p_proof_image_url'];
    expect(jsonDecode(f.requests.last.body)['prefixes'], [submitted]);
  });
  test('lost response preserves a possibly committed proof', () async {
    f.failure = 'transport';
    await expectLater(
      f.store.submitInspection(f.submission()),
      throwsException,
    );
    expect(f.requests.where((r) => r.method == 'DELETE'), isEmpty);
  });
}
