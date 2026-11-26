import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/screen_photo_check.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/screen_photo_analyzer_stub.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'appraisal_store_test.dart' show AppraisalFixture;
import 'appraisal_page_test.dart' show FakeAppraisalStore;

void main() {
  ScreenPhotoResult result(String value, {String hash = ''}) =>
      ScreenPhotoResult(
        prediction: value,
        modelVersion: 'pilot-1',
        imageSha256: hash,
        reason: 'Test evidence',
        confidence: .91,
      );
  test(
    'scratch pricing retains questionnaire severity and display failure',
    () {
      final check = result('scratches');
      for (final (answer, grade, consistency) in [
        ('flawless', 'minor_scratches', 'possible_mismatch'),
        ('minor_scratches', 'minor_scratches', 'consistent'),
        ('heavy_scratches', 'heavy_scratches', 'consistent'),
        ('cracked', 'heavy_scratches', 'possible_mismatch'),
        ('not_working', 'not_working', 'not_applicable'),
      ]) {
        expect(check.screenForPricing(answer), grade);
        expect(check.consistencyWith(answer), consistency);
        expect(result('inconclusive').screenForPricing(answer), answer);
      }
    },
  );
  test(
    'Comparison is limited to visible cracking, not other condition facts',
    () {
      expect(result('cracked').consistencyWith('cracked'), 'consistent');
      expect(
        result('cracked').consistencyWith('minor_scratches'),
        'possible_mismatch',
      );
      expect(
        result('no_obvious_crack').consistencyWith('cracked'),
        'possible_mismatch',
      );
      expect(
        result('no_obvious_crack').consistencyWith('heavy_scratches'),
        'consistent',
      );
      expect(
        result('no_obvious_crack').consistencyWith('not_working'),
        'not_applicable',
      );
      expect(
        result('inconclusive').consistencyWith('flawless'),
        'inconclusive',
      );
    },
  );
  test(
    'Unsupported platforms return inconclusive evidence, never invented cracks',
    () async {
      final photo = Uint8List.fromList([1, 2, 3]);
      final response = await createAnalyzer().analyze(
        photo,
        category: 'Smartphone',
      );
      expect(response.prediction, 'inconclusive');
      expect(response.title, 'AI check not run on this device');
      expect(result('inconclusive').title, 'Photo check inconclusive');
      expect(response.confidence, isNull);
      expect(response.imageSha256, sha256.convert(photo).toString());
    },
  );

  const answers = AppraisalAnswers(
    unlocked: true,
    screenCondition: 'cracked',
    bodyCondition: 'flawless',
    battery: 'healthy',
    biometricOk: true,
    coreFunctionsOk: true,
    camerasOk: true,
    issues: [],
  );
  for (final withEvidence in [false, true]) {
    test('Retry reads the committed quote without a duplicate create: '
        'evidence=$withEvidence', () async {
      final fixture = AppraisalFixture()..failedRecordReads = 1;
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final photo = Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
      final submission = AppraisalSubmission(
        device: FakeAppraisalStore.device,
        answers: answers,
        photoJpeg: photo,
        imageCheck: withEvidence
            ? AppraisalImageCheck(
                result: result(
                  'cracked',
                  hash: sha256.convert(photo).toString(),
                ),
                declaredScreenCondition: 'cracked',
                confirmedScreenCondition: 'cracked',
                userDecision: 'not_needed',
              )
            : null,
      );
      final store = SupabaseAppraisalStore(fixture.client);
      await expectLater(
        store.submit(submission),
        throwsA(isA<PostgrestException>()),
      );
      final saved = await store.submit(submission);
      expect(saved.appraisalId, AppraisalFixture.quoteId);
      expect(
        fixture.requests.where(
          (r) => r.url.path.contains('/rpc/create_customer_appraisal'),
        ),
        hasLength(1),
      );
      expect(
        fixture.requests.where((r) => r.url.path.startsWith('/storage/')),
        hasLength(1),
      );
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/price_appraisal')),
        hasLength(2),
      );
    });
  }
  test(
    'Preview sends only answers; evidence is persisted atomically on Continue',
    () async {
      final fixture = AppraisalFixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final photo = Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
      final check = AppraisalImageCheck(
        result: result('cracked', hash: sha256.convert(photo).toString()),
        declaredScreenCondition: 'flawless',
        confirmedScreenCondition: 'cracked',
        userDecision: 'changed_answer',
      );
      final submission = AppraisalSubmission(
        device: FakeAppraisalStore.device,
        answers: answers,
        photoJpeg: photo,
        imageCheck: check,
      );
      final store = SupabaseAppraisalStore(fixture.client);
      await store.preview(submission);
      expect(
        fixture.requests.where((r) => r.url.path.contains('/storage/')),
        isEmpty,
      );
      final preview = jsonDecode(fixture.requests.last.body) as Map;
      expect(preview.containsKey('p_image_check'), false);
      await store.submit(submission);
      final save = fixture.requests.singleWhere(
        (r) =>
            r.url.path.endsWith('/create_customer_appraisal_with_image_check'),
      );
      final payload = jsonDecode(save.body) as Map;
      expect(payload['p_screen_condition'], 'cracked');
      expect(payload['p_image_check'], check.toJson());
      expect(payload.containsKey('estimated_price'), false);
    },
  );
  test(
    'An old photo check cannot be saved with a replaced photo or answer',
    () async {
      final fixture = AppraisalFixture();
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final before = fixture.requests.length;
      final store = SupabaseAppraisalStore(fixture.client);
      for (final mismatchedPhoto in [true, false]) {
        final photo = Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
        await expectLater(
          store.submit(
            AppraisalSubmission(
              device: FakeAppraisalStore.device,
              answers: answers,
              photoJpeg: photo,
              imageCheck: AppraisalImageCheck(
                result: result(
                  'cracked',
                  hash: mismatchedPhoto
                      ? 'old'
                      : sha256.convert(photo).toString(),
                ),
                declaredScreenCondition: 'flawless',
                confirmedScreenCondition: mismatchedPhoto
                    ? 'cracked'
                    : 'flawless',
                userDecision: 'kept_answer',
              ),
            ),
          ),
          throwsA(isA<AppraisalException>()),
        );
      }
      expect(fixture.requests.length, before);
    },
  );
}
