import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/admin_tier_benefits_section.dart';
import 'package:ecocycle/src/screens/admin/admin_rewards_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';

void main() {
  late MemoryRewardStore store;
  setUp(() => store = MemoryRewardStore());
  tearDown(() => store.close());
  Future<void> open(
    WidgetTester tester, {
    ThemeData? theme,
    double scale = 1,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: AdminTierBenefitsSection(store: store),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> edit(
    WidgetTester tester, {
    String silver = '10',
    String gold = '20',
  }) async {
    await tester.tap(find.byTooltip('Edit level benefits'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Silver points discount (%)'),
      silver,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Gold points discount (%)'),
      gold,
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
  }

  test('policy retains six fields and uses whole-point example rounding', () {
    final p = store.benefitPolicy;
    expect(p.policyId, true);
    expect(p.updatedBy, isNull);
    expect(p.updatedAt.year, 2026);
    expect(p.exampleCost('basic'), 300);
    expect(p.exampleCost('silver'), 285);
    expect(p.exampleCost('gold'), 270);
    expect(p.exampleCost('gold', standard: 301), 271);
    expect(p.exampleCost('gold', standard: 1), 1);
  });
  test('customer quote keeps all original offer snapshot fields unchanged', () {
    final original = offerRow();
    final offer = RewardOffer.fromMap({
      ...original,
      'benefit_quote': {
        'base_points_cost': 500,
        'points_cost': 475,
        'tier_level': 'silver',
        'discount_percent': 5,
        'policy_revision': 1,
      },
    });
    expect(offer.pointsCost, 500);
    expect(offer.customerPointsCost, 475);
    expect(offer.pointsSaved, 25);
    expect(offer.toMap().length, 18);
    expect(offer.toMap().containsKey('benefit_quote'), false);
  });
  testWidgets(
    'admin benefit changes confirm once and send the expected revision',
    (tester) async {
      await open(tester);
      expect(find.text('5% fewer points'), findsOneWidget);
      await edit(tester);
      expect(store.benefitEdits, isEmpty);
      expect(find.text('Save level benefits?'), findsOneWidget);
      await tester.tap(find.text('Confirm changes'));
      await tester.pumpAndSettle();
      expect(store.benefitEdits.single, (10, 20, 1));
      expect(find.text('Benefits updated successfully!'), findsOneWidget);
      expect(store.benefitPolicy.revision, 2);
    },
  );
  testWidgets(
    'level benefit editing is accessible from the admin Rewards page',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: AdminRewardsPage(
              store: store,
              voucherStore: MemoryAdminOfferStore(store),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Level benefits'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Edit level benefits'));
      await tester.tap(find.byTooltip('Edit level benefits'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Silver points discount (%)'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.benefitEdits, isEmpty);
    },
  );
  testWidgets('cancelled benefit confirmation writes nothing', (tester) async {
    await open(tester);
    await edit(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.benefitEdits, isEmpty);
    expect(store.benefitPolicy.silverPercent, 5);
  });
  testWidgets('rates must be whole percentages with Gold at least Silver', (
    tester,
  ) async {
    await open(tester);
    await edit(tester, silver: '20', gold: '10');
    expect(find.text('Gold must be at least Silver.'), findsOneWidget);
    expect(store.benefitEdits, isEmpty);
    expect(find.text('Save level benefits?'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Silver points discount (%)'),
      '1.5',
    );
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole percentage from 0 to 50.'), findsOneWidget);
  });
  testWidgets('stale settings fail clearly without claiming success', (
    tester,
  ) async {
    await open(tester);
    await edit(tester);
    store.failure = const PostgrestException(
      message: 'Level benefits changed. Refresh before editing.',
      code: '40001',
    );
    await tester.tap(find.text('Confirm changes'));
    await tester.pumpAndSettle();
    expect(store.benefitEdits, isEmpty);
    expect(find.text('Benefits update unsuccessful'), findsOneWidget);
    expect(
      find.text('Level benefits changed. Refresh and try again.'),
      findsOneWidget,
    );
  });
  testWidgets(
    'account changes close benefit editing and prevent stale writes',
    (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Edit level benefits'));
      await tester.pumpAndSettle();
      store.switchAccount('another-user');
      await tester.pumpAndSettle();
      expect(find.byType(TextFormField), findsNothing);
      expect(store.benefitEdits, isEmpty);
    },
  );
  testWidgets(
    'benefit cards and form fit a narrow dark screen with enlarged text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await open(tester, theme: AppTheme.dark, scale: 1.4);
      await tester.ensureVisible(find.byTooltip('Edit level benefits'));
      await tester.tap(find.byTooltip('Edit level benefits'));
      await tester.pumpAndSettle();
      expect(find.text('Save changes'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
