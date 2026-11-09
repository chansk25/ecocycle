import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/services/appraisal_evidence_service.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/appraisal_evidence_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _check = {
  'check_id': 'check',
  'appraisal_id': 'appraisal',
  'photo_path': 'customer/photo.jpg',
  'prediction': 'cracked',
  'confidence': 0.87,
  'model_version': 'screen-v1',
  'image_sha256': 'client-claimed-hash',
  'declared_screen_condition': 'flawless',
  'confirmed_screen_condition': 'cracked',
  'consistency_status': 'possible_mismatch',
  'user_decision': 'changed_answer',
  'reason': 'Possible crack in the customer photo.',
  'created_at': '2026-11-06T00:00:00Z',
};
const _evidence = AppraisalEvidence(
  itemId: 'item',
  appraisalId: 'appraisal',
  photoPath: 'customer/photo.jpg',
  declaredScreenCondition: 'flawless',
  confirmedScreenCondition: 'cracked',
  imageCheck: _check,
);

class _Service implements AppraisalEvidenceService {
  AppraisalEvidence? result;
  Object? failure;
  bool photoFails = false;
  Completer<AppraisalEvidence?>? pending;
  final loads = <String>[];
  final signedPaths = <String>[];

  @override
  Future<AppraisalEvidence?> load(String itemId) async {
    loads.add(itemId);
    if (failure case final error?) throw error;
    if (pending case final request?) return request.future;
    return result;
  }

  @override
  Future<String> signedPhotoUrl(String path) async {
    signedPaths.add(path);
    if (photoFails) throw const StorageException('Photo removed');
    return 'https://example.invalid/signed.jpg';
  }
}

Widget _host({
  AppraisalEvidenceService? service,
  bool dark = false,
  double scale = 1,
}) => MaterialApp(
  theme: dark ? AppTheme.dark : AppTheme.light,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(
    body: AppraisalEvidenceButton(itemId: 'item', service: service),
  ),
);

Future<void> _open(WidgetTester tester, _Service service) async {
  await tester.pumpWidget(_host(service: service));
  expect(service.loads, isEmpty);
  await tester.tap(find.text('Customer photo & check'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('default button builds without initializing Supabase', (
    tester,
  ) async {
    await tester.pumpWidget(_host());
    expect(find.text('Customer photo & check'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads only on tap and handles an absent record', (tester) async {
    final service = _Service()..pending = Completer<AppraisalEvidence?>();
    await tester.pumpWidget(_host(service: service));
    expect(service.loads, isEmpty);
    await tester.tap(find.text('Customer photo & check'));
    await tester.pump();
    expect(service.loads, ['item']);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    service.pending!.complete(null);
    await tester.pumpAndSettle();
    expect(
      find.text('No saved appraisal evidence is available for this device.'),
      findsOneWidget,
    );
    expect(service.signedPaths, isEmpty);
  });

  testWidgets('legacy appraisal keeps saved answer without inventing a check', (
    tester,
  ) async {
    final service = _Service()
      ..result = const AppraisalEvidence(
        itemId: 'item',
        confirmedScreenCondition: 'minor_scratches',
      );
    await _open(tester, service);
    expect(find.text('Light scratches'), findsOneWidget);
    expect(find.text('Not recorded'), findsOneWidget);
    expect(find.textContaining('No image check was saved.'), findsOneWidget);
    expect(
      find.text('No customer photo was saved with this appraisal.'),
      findsOneWidget,
    );
    expect(find.text('Reported model confidence'), findsNothing);
    expect(service.signedPaths, isEmpty);
  });

  testWidgets('legacy photo still gets a signed read without an image check', (
    tester,
  ) async {
    final service = _Service()
      ..result = const AppraisalEvidence(
        itemId: 'item',
        photoPath: 'legacy/photo.jpg',
      )
      ..photoFails = true;
    await _open(tester, service);
    expect(service.signedPaths, ['legacy/photo.jpg']);
    expect(find.textContaining('No image check was saved.'), findsOneWidget);
    expect(find.textContaining('photo is unavailable'), findsOneWidget);
  });

  testWidgets(
    'photo failure retains advisory evidence and confidence is not accuracy',
    (tester) async {
      final service = _Service()
        ..result = _evidence
        ..photoFails = true;
      await _open(tester, service);
      expect(service.signedPaths, ['customer/photo.jpg']);
      expect(find.text('Flawless'), findsOneWidget);
      expect(find.text('Cracked'), findsNWidgets(2));
      expect(find.text('screen-v1'), findsOneWidget);
      expect(find.textContaining('client-reported/advisory'), findsOneWidget);
      expect(find.text('0.87 (not measured accuracy)'), findsOneWidget);
      expect(find.text('Changed answer'), findsOneWidget);
      expect(find.textContaining('photo is unavailable'), findsOneWidget);
    },
  );

  testWidgets('missing migration is a readable error and retry reloads', (
    tester,
  ) async {
    final service = _Service()
      ..failure = const PostgrestException(
        message: 'missing',
        code: 'PGRST202',
      );
    await _open(tester, service);
    expect(
      find.text(
        'Appraisal evidence is not available yet. Please try again later.',
      ),
      findsOneWidget,
    );
    service.failure = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(service.loads, ['item', 'item']);
    expect(find.textContaining('No saved appraisal evidence'), findsOneWidget);
  });

  testWidgets(
    'closing during a read does not update disposed state or sign a photo',
    (tester) async {
      final service = _Service()..pending = Completer<AppraisalEvidence?>();
      await tester.pumpWidget(_host(service: service));
      await tester.tap(find.text('Customer photo & check'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.byTooltip('Close dialog'));
      await tester.pump(const Duration(milliseconds: 400));
      service.pending!.complete(_evidence);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(service.signedPaths, isEmpty);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'viewer fits narrow ${dark ? 'dark' : 'light'} layout with large text',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(320, 568);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final service = _Service()
          ..result = _evidence
          ..photoFails = true;
        await tester.pumpWidget(
          _host(service: service, dark: dark, scale: 1.6),
        );
        await tester.tap(find.text('Customer photo & check'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(find.text('0.87 (not measured accuracy)'));
        expect(tester.takeException(), isNull);
      },
    );
  }

  test(
    'service uses item RPC and a 60-second private-bucket signature only',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/rest/v1/rpc/staff_appraisal_evidence') {
            return http.Response(
              jsonEncode({
                'item_id': 'item',
                'appraisal_id': 'appraisal',
                'photo_path': 'customer/photo.jpg',
                'declared_screen_condition': 'flawless',
                'confirmed_screen_condition': 'cracked',
                'image_check': _check,
              }),
              200,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          expect(
            request.url.path,
            '/storage/v1/object/sign/ecocycle-appraisals/customer/photo.jpg',
          );
          return http.Response(
            jsonEncode({
              'signedURL':
                  '/object/sign/ecocycle-appraisals/customer/photo.jpg?token=test',
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);
      final service = SupabaseAppraisalEvidenceService(client);
      final result = await service.load('item');
      expect(result!.imageCheck, _check);
      expect(result.declaredScreenCondition, 'flawless');
      expect(result.confirmedScreenCondition, 'cracked');
      final url = await service.signedPhotoUrl(result.photoPath!);
      expect(url, contains('token=test'));
      expect(requests, hasLength(2));
      expect(jsonDecode(requests[0].body), {'p_item_id': 'item'});
      expect(jsonDecode(requests[1].body), {'expiresIn': 60});
    },
  );
}
