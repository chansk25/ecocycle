import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeAppraisalStore implements AppraisalStore {
  AppraisalSubmission? previewed;
  AppraisalSubmission? submitted;
  AppraisalRecord? response;
  Object? submitError;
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
  Future<AppraisalRecord> savedAppraisal(String id) async =>
      history.firstWhere((r) => r.appraisalId == id);
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      history.skip(offset).take(limit).toList();

  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) async {
    previewed = submission;
    return response ??
        AppraisalRecord(
          appraisalId: '',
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

  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async {
    submitted = submission;
    if (submitError != null) throw submitError!;
    final previewRecord = await preview(submission);
    final saved = AppraisalRecord(
      appraisalId: 'appraisal-1',
      itemId: 'item-1',
      deviceName: previewRecord.deviceName,
      status: previewRecord.status,
      estimatedPrice: previewRecord.estimatedPrice,
      finalPrice: previewRecord.finalPrice,
      referencePrice: previewRecord.referencePrice,
      grade: previewRecord.grade,
      factor: previewRecord.factor,
      ruleVersion: previewRecord.ruleVersion,
      appraisedAt: previewRecord.appraisedAt,
      adminNote: previewRecord.adminNote,
      conditionAnswers: previewRecord.conditionAnswers,
      calculationBreakdown: previewRecord.calculationBreakdown,
    );
    history.insert(0, saved);
    return saved;
  }
}

Future<void> showAppraisal(
  WidgetTester tester,
  FakeAppraisalStore store, {
  ValueChanged<AppraisalRecord>? onContinue,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: AppraisalPage(store: store, onContinue: onContinue),
      ),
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
  if (key == 'battery') {
    final field = find.byKey(const Key('battery-health-percent'));
    await tester.scrollUntilVisible(
      field,
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field, switch (choice) {
      'Healthy' => '95',
      'Reduced capacity' => '85',
      _ => '75',
    });
    await tester.pumpAndSettle();
    return;
  }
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

class MixedCatalog extends FakeAppraisalStore {
  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async => [
    for (final (id, capacity) in [(3, '1TB'), (1, '256GB'), (2, '512GB')])
      AppraisalCatalogItem(
        referenceId: (brand == 'Apple' ? 10 : 20) + id,
        category: category,
        brand: brand,
        model: model,
        capacity: capacity,
        tradeInReferenceRm: 1000,
      ),
  ];
}

void main() {
  testWidgets(
    'storage order, device-specific draft and unavailable battery reading',
    (tester) async {
      await showAppraisal(tester, MixedCatalog());
      Future<void> brand(String name, String model) async {
        await tapAfterScroll(tester, find.byKey(const Key('choose-brand')));
        await tester.tap(find.text(name).last);
        await tester.pumpAndSettle();
        await tapAfterScroll(tester, find.widgetWithText(ListTile, model));
      }

      Future<void> storage(String value) async {
        await tapAfterScroll(tester, find.widgetWithText(ChoiceChip, value));
        await tapAfterScroll(
          tester,
          find.byKey(const Key('continue-condition')),
        );
      }

      await brand('Apple', 'iPhone 12');
      final chips = tester.widgetList<ChoiceChip>(find.byType(ChoiceChip));
      expect(chips.map((c) => (c.label as Text).data), [
        '256GB',
        '512GB',
        '1TB',
      ]);
      await storage('256GB');
      await answerQuestion(tester, 'screen', 'Light scratches');
      await answerQuestion(tester, 'battery', 'Healthy');
      final field = find.byKey(const Key('battery-health-percent'));
      await tester.enterText(field, '101');
      await tester.pump();
      expect(find.text('Enter a percentage from 0 to 100.'), findsOneWidget);
      await tapAfterScroll(
        tester,
        find.text('Battery health reading unavailable'),
      );
      expect(field, findsNothing);
      await tapAfterScroll(tester, find.widgetWithText(ChoiceChip, 'Weak'));
      await tester.drag(find.byType(ListView).first, const Offset(0, 4000));
      await tester.pumpAndSettle();
      await tapAfterScroll(tester, find.byKey(const Key('appraisal-step-0')));
      await storage('512GB');
      expect(find.text('0 of 8 answered'), findsOneWidget);
      await tester.scrollUntilVisible(
        field,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<TextFormField>(field).controller!.text, isEmpty);
      await tester.drag(find.byType(ListView).first, const Offset(0, 4000));
      await tester.pumpAndSettle();
      await tapAfterScroll(tester, find.byKey(const Key('appraisal-step-0')));
      await brand('Oppo', 'Reno 10 5G');
      await storage('256GB');
      await tapAfterScroll(tester, find.widgetWithText(ChoiceChip, 'Healthy'));
      expect(field, findsNothing);
      expect(find.text('Battery health reading unavailable'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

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

  testWidgets('Customer gets a preview without saving a quote', (tester) async {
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
    expect(store.previewed?.device.referenceId, 42);
    expect(store.previewed?.answers.screenCondition, 'minor_scratches');
    expect(store.previewed?.answers.unlocked, isTrue);
    expect(store.previewed?.answers.issues, isEmpty);
    expect(store.submitted, isNull);
    expect(store.history, isEmpty);
    expect(find.text('RM 893'), findsOneWidget);
    expect(find.text('85%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Estimate ready'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Estimate ready'), findsOneWidget);
    await tapAfterScroll(tester, find.text('Appraise another device'));
    expect(store.history, isEmpty);
    await tester.scrollUntilVisible(
      find.text('No estimates yet.'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('No estimates yet.'), findsOneWidget);
  });

  testWidgets('Quote is saved only when continuing to pickup details', (
    tester,
  ) async {
    final store = FakeAppraisalStore();
    AppraisalRecord? continued;
    await showAppraisal(
      tester,
      store,
      onContinue: (record) => continued = record,
    );
    await selectDevice(tester);
    await answerAll(tester);
    await tapSubmit(tester);
    expect(store.submitted, isNull);
    expect(store.history, isEmpty);
    expect(continued, isNull);
    await tapAfterScroll(tester, find.byKey(const Key('continue-booking')));
    expect(store.submitted?.device.referenceId, 42);
    expect(store.history, hasLength(1));
    expect(continued?.itemId, 'item-1');
  });

  testWidgets('Failed save keeps preview and permits retry', (tester) async {
    final store = FakeAppraisalStore()
      ..submitError = const AppraisalException('Save failed. Try again.');
    AppraisalRecord? continued;
    await showAppraisal(
      tester,
      store,
      onContinue: (record) => continued = record,
    );
    await selectDevice(tester);
    await answerAll(tester);
    await tapSubmit(tester);
    await tapAfterScroll(tester, find.byKey(const Key('continue-booking')));
    expect(find.text('Save failed. Try again.'), findsOneWidget);
    expect(store.history, isEmpty);
    expect(continued, isNull);
    store.submitError = null;
    await tapAfterScroll(tester, find.byKey(const Key('continue-booking')));
    expect(store.history, hasLength(1));
    expect(continued?.itemId, 'item-1');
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
    store.history = [store.response!];
    await showAppraisal(tester, store);
    await tapAfterScroll(tester, find.text('Reappraise'));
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

  testWidgets(
    'recent estimates expand, page past twenty, then collapse to the newest three',
    (tester) async {
      final store = FakeAppraisalStore()
        ..history = List.generate(
          23,
          (i) => AppraisalRecord(
            appraisalId: 'estimate-$i',
            deviceName: 'Device $i',
            status: 'estimated',
            estimatedPrice: 100,
            finalPrice: null,
            referencePrice: 100,
            grade: 'A',
            factor: 1,
            ruleVersion: 1,
            appraisedAt: DateTime(2026, 11, 23).subtract(Duration(days: i)),
            adminNote: null,
          ),
        );
      await showAppraisal(tester, store);
      await tester.scrollUntilVisible(
        find.text('View all').hitTestable(),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Device 2'), findsOneWidget);
      expect(find.text('Device 3'), findsNothing);
      Future<void> tapAction(String label) async {
        final button = find.text(label);
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pumpAndSettle();
      }

      await tapAction('View all');
      expect(find.text('Device 19'), findsOneWidget);
      await tapAction('Load older estimates');
      expect(find.text('Device 22'), findsOneWidget);
      expect(find.text('Load older estimates'), findsNothing);
      await tapAction('Show less');
      expect(find.text('Device 2'), findsOneWidget);
      expect(find.text('Device 3'), findsNothing);
    },
  );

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
    expect(store.previewed?.answers.issues, ['liquid_damage']);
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
    expect(store.previewed?.answers.issues, ['no_power']);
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
