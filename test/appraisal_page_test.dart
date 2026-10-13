import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAppraisalStore implements AppraisalStore {
  AppraisalSubmission? submitted;
  AppraisalRecord? response;
  List<AppraisalRecord> history = [];
  int loadCount = 0;
  bool emptyCatalog = false;

  static const device = AppraisalCatalogItem(
    referenceId: 42,
    category: 'Smartphone',
    brand: 'Apple',
    model: 'iPhone 12',
    capacity: '128GB',
    tradeInReferenceRm: 1050,
  );

  @override
  Future<List<String>> brands(String category) async {
    loadCount++;
    if (emptyCatalog) return [];
    return category == 'Smartphone'
        ? ['Apple', 'Oppo', 'Samsung']
        : ['Apple', 'Samsung'];
  }

  @override
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  }) async {
    final names = brand == 'Apple'
        ? ['iPhone 12']
        : brand == 'Oppo'
        ? ['Reno 10 5G']
        : ['S23'];
    return names
        .where((name) => name.toLowerCase().contains(query.toLowerCase()))
        .toList();
  }

  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async => model == 'iPhone 12' ? [device] : [];

  @override
  Future<List<AppraisalRecord>> recent() async => history;

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async {
    submitted = submission;
    return response ??
        AppraisalRecord(
          appraisalId: 'appraisal-1',
          deviceName: submission.device.displayName,
          status: 'estimated',
          estimatedPrice: 893,
          finalPrice: null,
          referencePrice: 1050,
          grade: 'B',
          factor: 0.85,
          ruleVersion: 1,
          appraisedAt: DateTime(2026, 10, 10),
          adminNote: null,
        );
  }
}

Future<void> showAppraisal(
  WidgetTester tester,
  FakeAppraisalStore store,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: AppraisalPage(store: store)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapAfterScroll(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    220,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> selectDevice(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('choose-brand')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Apple').last);
  await tester.pumpAndSettle();
  await tester.drag(find.byType(ListView).first, const Offset(0, -280));
  await tester.pumpAndSettle();
  await tester.tap(find.text('iPhone 12').first);
  await tester.pumpAndSettle();
  await tapAfterScroll(tester, find.text('128GB').first);
  await tapAfterScroll(tester, find.byKey(const Key('continue-condition')));
}

Future<void> answerQuestion(
  WidgetTester tester,
  String key,
  String choice,
) async {
  final option = find.descendant(
    of: find.byKey(Key('question-$key')),
    matching: find.widgetWithText(ChoiceChip, choice),
  );
  await tapAfterScroll(tester, option);
}

Future<void> answerAll(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, 2200));
  await tester.pumpAndSettle();
  await answerQuestion(tester, 'unlocked', 'Yes');
  await answerQuestion(tester, 'screen', 'Light scratches');
  await answerQuestion(tester, 'body', 'Flawless');
  await answerQuestion(tester, 'biometric', 'Yes');
  await answerQuestion(tester, 'functions', 'Yes');
  await answerQuestion(tester, 'cameras', 'Yes');
  await answerQuestion(tester, 'battery', 'Healthy');
  await tapAfterScroll(
    tester,
    find.widgetWithText(ChoiceChip, 'None of these'),
  );
}

Future<void> tapSubmit(WidgetTester tester) =>
    tapAfterScroll(tester, find.byKey(const Key('get-buyback-estimate')));

void main() {
  test('Appraisal record reads saved price and device relationship', () {
    final record = AppraisalRecord.fromMap({
      'appraisal_id': 'one',
      'estimated_price': 893,
      'final_price': null,
      'appraisal_status': 'estimated',
      'appraised_at': '2026-10-10T10:00:00Z',
      'admin_note': null,
      'grade': 'B',
      'reference_price': 1050,
      'rule_version': 1,
      'calculation_breakdown': {'factor': 0.85},
      'e_waste_item': {
        'brand': 'Apple',
        'model': 'iPhone 12',
        'capacity': '128GB',
      },
    });
    expect(record.deviceName, 'Apple iPhone 12 128GB');
    expect(record.estimatedPrice, 893);
    expect(record.factor, 0.85);
  });

  testWidgets('Appraisal waits until its tab is active', (tester) async {
    final store = FakeAppraisalStore();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppraisalPage(active: false, store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.loadCount, 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AppraisalPage(active: true, store: store)),
      ),
    );
    await tester.pumpAndSettle();
    expect(store.loadCount, 1);
  });

  testWidgets('Empty catalog explains why a brand cannot be selected', (
    tester,
  ) async {
    await showAppraisal(tester, FakeAppraisalStore()..emptyCatalog = true);
    expect(
      find.textContaining('Load the appraisal catalog in Supabase'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.byKey(const Key('choose-brand')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('Selecting Oppo shows an Oppo model instead of an iPhone', (
    tester,
  ) async {
    await showAppraisal(tester, FakeAppraisalStore());
    await tester.tap(find.byKey(const Key('choose-brand')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Oppo').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('model-search')));
    await tester.pumpAndSettle();
    expect(find.text('Reno 10 5G'), findsOneWidget);
    expect(find.text('iPhone 12'), findsNothing);
  });

  testWidgets('Customer completes guided appraisal and gets saved quote', (
    tester,
  ) async {
    final store = FakeAppraisalStore();
    await showAppraisal(tester, store);
    await selectDevice(tester);
    await tapSubmit(tester);
    expect(
      find.text('Complete all eight condition questions.'),
      findsOneWidget,
    );
    await answerAll(tester);
    await tapSubmit(tester);
    expect(store.submitted?.device.referenceId, 42);
    expect(store.submitted?.answers.screenCondition, 'minor_scratches');
    expect(store.submitted?.answers.unlocked, isTrue);
    expect(store.submitted?.answers.issues, isEmpty);
    expect(find.text('RM 893'), findsOneWidget);
    expect(find.text('85%'), findsOneWidget);
  });

  testWidgets('Earlier unpriced record asks for a new estimate', (
    tester,
  ) async {
    final store = FakeAppraisalStore()
      ..response = AppraisalRecord(
        appraisalId: 'review-1',
        deviceName: FakeAppraisalStore.device.displayName,
        status: 'manual_review',
        estimatedPrice: null,
        finalPrice: null,
        referencePrice: 1050,
        grade: null,
        factor: null,
        ruleVersion: 1,
        appraisedAt: DateTime(2026, 10, 10),
        adminNote: null,
        conditionAnswers: const {
          'unlocked': true,
          'powers_on': false,
          'issues': ['no_power'],
        },
      );
    await showAppraisal(tester, store);
    await selectDevice(tester);
    await answerAll(tester);
    await tapSubmit(tester);
    expect(find.text('Estimate unavailable'), findsOneWidget);
    expect(find.textContaining('older record'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Details recorded'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Details recorded'), findsOneWidget);
    expect(find.text('RM 0'), findsNothing);
  });

  testWidgets('Saved quote opens from history and refreshes after repricing', (
    tester,
  ) async {
    AppraisalRecord record(double? amount) => AppraisalRecord(
      appraisalId: 'saved-quote',
      deviceName: FakeAppraisalStore.device.displayName,
      status: amount == null ? 'manual_review' : 'estimated',
      estimatedPrice: amount,
      finalPrice: null,
      referencePrice: 1050,
      grade: amount == null ? null : 'D',
      factor: amount == null ? null : 0.4851,
      ruleVersion: amount == null ? 1 : 2,
      appraisedAt: DateTime(2026, 10, 11),
      adminNote: null,
    );
    final store = FakeAppraisalStore()..history = [record(null)];
    await showAppraisal(tester, store);
    await tapAfterScroll(tester, find.text('Reappraise'));
    expect(find.text('Estimate unavailable'), findsOneWidget);
    store.history = [record(509)];
    await tester.tap(find.byTooltip('Refresh quote'));
    await tester.pumpAndSettle();
    expect(find.text('RM 509'), findsOneWidget);
  });

  testWidgets('Inspected final price replaces estimate in history detail', (
    tester,
  ) async {
    final store = FakeAppraisalStore()
      ..history = [
        AppraisalRecord(
          appraisalId: 'confirmed-quote',
          deviceName: FakeAppraisalStore.device.displayName,
          status: 'confirmed',
          estimatedPrice: 509,
          finalPrice: 450,
          referencePrice: 1050,
          grade: 'D',
          factor: 0.4851,
          ruleVersion: 2,
          appraisedAt: DateTime(2026, 10, 11),
          adminNote: null,
        ),
      ];
    await showAppraisal(tester, store);
    await tapAfterScroll(tester, find.text('RM 450'));
    expect(find.text('Your final buyback price'), findsOneWidget);
    expect(find.text('Original estimate'), findsOneWidget);
    expect(find.text('RM 450'), findsOneWidget);
  });

  testWidgets('Damaged device shows an RM quote and each adjustment', (
    tester,
  ) async {
    final store = FakeAppraisalStore()
      ..response = AppraisalRecord(
        appraisalId: 'liquid-1',
        deviceName: FakeAppraisalStore.device.displayName,
        status: 'estimated',
        estimatedPrice: 509,
        finalPrice: null,
        referencePrice: 1050,
        grade: 'D',
        factor: 0.4851,
        ruleVersion: 2,
        appraisedAt: DateTime(2026, 10, 11),
        adminNote: null,
        conditionAnswers: const {
          'unlocked': true,
          'screen_condition': 'flawless',
          'body_condition': 'minor_scratches',
          'battery': 'reduced',
          'issues': ['liquid_damage'],
        },
        calculationBreakdown: const {
          'method': 'condition_factors_v2',
          'factor': 0.4851,
          'components': {
            'unlocked': 1,
            'screen_condition': 1,
            'body_condition': 0.98,
            'battery': 0.90,
            'biometric_ok': 1,
            'core_functions_ok': 1,
            'cameras_ok': 1,
            'issues': {'liquid_damage': 0.55},
          },
        },
      );
    await showAppraisal(tester, store);
    await selectDevice(tester);
    await answerAll(tester);
    await tester.drag(find.byType(ListView).first, const Offset(0, 2200));
    await tester.pumpAndSettle();
    await answerQuestion(tester, 'body', 'Light scratches');
    await answerQuestion(tester, 'battery', 'Reduced capacity');
    await tapAfterScroll(
      tester,
      find.widgetWithText(FilterChip, 'Liquid damage'),
    );
    await tapSubmit(tester);
    expect(store.submitted?.answers.issues, ['liquid_damage']);
    expect(find.text('RM 509'), findsOneWidget);
    expect(find.text('49%'), findsOneWidget);
    expect(find.textContaining('Internal damage'), findsOneWidget);
    await tapAfterScroll(tester, find.byKey(const Key('price-breakdown')));
    expect(find.text('Body: Light scratches'), findsOneWidget);
    expect(find.text('Battery: Reduced capacity'), findsOneWidget);
    expect(find.text('Liquid damage'), findsOneWidget);
    expect(find.text('-45%'), findsOneWidget);
  });

  testWidgets('A serious issue is sent to the server instead of none', (
    tester,
  ) async {
    final store = FakeAppraisalStore();
    await showAppraisal(tester, store);
    await selectDevice(tester);
    await answerAll(tester);
    await tapAfterScroll(
      tester,
      find.widgetWithText(FilterChip, 'Does not power on'),
    );
    await tapSubmit(tester);
    expect(store.submitted?.answers.issues, ['no_power']);
  });

  testWidgets('Narrow screen with larger text has no layout errors', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.2)),
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(body: AppraisalPage(store: FakeAppraisalStore())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
