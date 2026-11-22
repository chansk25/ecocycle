import 'package:ecocycle/src/models/reward_voucher_data.dart';
import 'package:ecocycle/src/screens/admin/admin_reward_offers_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/reward_fixtures.dart';
import 'support/voucher_fixtures.dart';

void main() {
  late MemoryRewardStore rewards;
  late MemoryAdminOfferStore store;
  setUp(() {
    rewards = MemoryRewardStore();
    store = MemoryAdminOfferStore(rewards);
  });
  tearDown(() => rewards.close());
  Future<void> open(WidgetTester tester, {bool active = true}) async {
    store.catalogue = [
      RewardOffer.fromMap({...offerRow(), 'is_active': active}),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: AdminRewardOffersPage(store: store),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> edit(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Edit voucher'));
    await tester.pumpAndSettle();
  }

  Future<void> state(WidgetTester tester, {bool active = true}) async {
    await tester.tap(find.byTooltip('More voucher actions'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(active ? 'Deactivate voucher' : 'Activate voucher'),
    );
    await tester.pumpAndSettle();
  }

  Future<void> delete(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More voucher actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete voucher'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'create examples are hints, clear on focus, and cannot be submitted as data',
    (tester) async {
      await open(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Create voucher'));
      await tester.pumpAndSettle();
      for (final field in tester.widgetList<TextFormField>(
        find.byType(TextFormField),
      )) {
        expect(field.controller!.text, isEmpty);
      }
      expect(
        find.byKey(const ValueKey('voucher-field-offer_key')),
        findsNothing,
      );
      final key = find.byKey(const ValueKey('voucher-field-title'));
      expect(find.text('e.g. RM5 voucher'), findsOneWidget);
      await tester.tap(key);
      await tester.pumpAndSettle();
      expect(find.text('e.g. RM5 voucher'), findsNothing);
      await tester.enterText(key, 'my_new_offer');
      expect(
        tester.widget<TextFormField>(key).controller!.text,
        'my_new_offer',
      );
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(store.createdOffers, isEmpty);
      expect(find.text('Publish voucher?'), findsNothing);
      expect(find.textContaining('Enter a valid whole number.'), findsWidgets);
    },
  );

  testWidgets(
    'publish generates an internal key and confirms administrator input once',
    (tester) async {
      await open(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Create voucher'));
      await tester.pumpAndSettle();
      for (final entry in {
        'title': 'Custom RM2 voucher',
        'points_cost': '200',
        'discount_cents': '200',
        'minimum_spend_cents': '400',
        'validity_days': '14',
        'terms': 'One voucher per order.',
      }.entries) {
        final field = find.byKey(ValueKey('voucher-field-${entry.key}'));
        await tester.ensureVisible(field);
        await tester.enterText(field, entry.value);
      }
      await tester.tap(find.text('Publish'));
      await tester.pumpAndSettle();
      expect(find.text('Publish voucher?'), findsOneWidget);
      expect(store.createdOffers, isEmpty);
      await tester.tap(find.text('Confirm publishing'));
      await tester.pumpAndSettle();
      final generatedKey = store.createdOffers.single['offer_key'];
      expect(
        generatedKey,
        matches(
          RegExp(
            r'^voucher_[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          ),
        ),
      );
      expect(store.createdOffers.single, {
        'offer_key': generatedKey,
        'title': 'Custom RM2 voucher',
        'points_cost': 200,
        'discount_cents': 200,
        'minimum_spend_cents': 400,
        'validity_days': 14,
        'stock_limit': null,
        'terms': 'One voucher per order.',
      });
      expect(store.catalogue.last.isActive, true);
      expect(find.text('Voucher published successfully!'), findsOneWidget);
    },
  );

  testWidgets(
    'card uses top edit and menu actions with no bottom deactivate button',
    (tester) async {
      await open(tester);
      expect(find.byTooltip('Edit voucher'), findsOneWidget);
      expect(find.byTooltip('More voucher actions'), findsOneWidget);
      expect(find.text('Deactivate'), findsNothing);
      await edit(tester);
      expect(find.text('Edit voucher'), findsOneWidget);
      expect(find.text('Offer key'), findsNothing);
      expect(find.text('Deactivate voucher'), findsNothing);
      expect(find.text('Publish voucher'), findsNothing);
      expect(find.text('Activate voucher'), findsNothing);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Points cost'),
            )
            .controller!
            .text,
        '500',
      );
    },
  );
  testWidgets(
    'published edit confirms once then saves an expected snapshot and shows success',
    (tester) async {
      await open(tester);
      await edit(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Points cost'),
        '600',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.text('Save voucher changes?'), findsOneWidget);
      expect(store.editedOffers, isEmpty);
      await tester.tap(find.text('Confirm changes'));
      await tester.pumpAndSettle();
      expect(store.editedOffers.single.$1.pointsCost, 500);
      expect(store.editedOffers.single.$2['points_cost'], 600);
      expect(
        store.editedOffers.single.$2['offer_key'],
        store.editedOffers.single.$1.offerKey,
      );
      expect(find.text('Voucher updated successfully!'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('cancel edit confirmation makes no request', (tester) async {
    await open(tester);
    await edit(tester);
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.editedOffers, isEmpty);
  });
  testWidgets(
    'inactive edit stays inactive and does not publish automatically',
    (tester) async {
      await open(tester, active: false);
      await edit(tester);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Title'),
        'New title',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(store.editedOffers.single.$2['title'], 'New title');
      expect(store.publicationChanges, isEmpty);
      expect(store.catalogue.single.isActive, false);
    },
  );
  testWidgets('deactivation is in the menu and cancellation does not write', (
    tester,
  ) async {
    await open(tester);
    await state(tester);
    expect(
      find.textContaining('Existing customer vouchers stay valid.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.publicationChanges, isEmpty);
    await state(tester);
    await tester.tap(find.text('Confirm deactivation'));
    await tester.pumpAndSettle();
    expect(store.publicationChanges.single, ('offer-1', false));
    expect(find.text('Voucher deactivated successfully!'), findsOneWidget);
  });
  testWidgets(
    'menu activation confirms once and does not edit voucher details',
    (tester) async {
      await open(tester, active: false);
      await state(tester, active: false);
      expect(find.text('Activate voucher?'), findsOneWidget);
      expect(store.publicationChanges, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.publicationChanges, isEmpty);
      await state(tester, active: false);
      await tester.tap(find.text('Confirm activation'));
      await tester.pumpAndSettle();
      expect(store.publicationChanges.single, ('offer-1', true));
      expect(store.editedOffers, isEmpty);
      expect(store.catalogue.single.title, 'RM5 Marketplace voucher');
      expect(find.text('Voucher activated successfully!'), findsOneWidget);
    },
  );
  testWidgets(
    'delete uses one confirmation and preserves catalogue on cancel',
    (tester) async {
      await open(tester);
      await delete(tester);
      expect(
        find.textContaining('redemption history stay unchanged.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.deletedOffers, isEmpty);
      await delete(tester);
      await tester.tap(find.text('Confirm delete'));
      await tester.pumpAndSettle();
      expect(store.deletedOffers.single.offerId, 'offer-1');
      expect(find.text('Voucher deleted successfully!'), findsOneWidget);
      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('No vouchers configured yet.'), findsOneWidget);
    },
  );
  testWidgets('failed delete keeps offer and shows an unsuccessful notice', (
    tester,
  ) async {
    await open(tester);
    await delete(tester);
    store.failure = const PostgrestException(
      message: 'This voucher changed.',
      code: '40001',
    );
    await tester.tap(find.text('Confirm delete'));
    await tester.pumpAndSettle();
    expect(store.deletedOffers, isEmpty);
    expect(find.textContaining('unsuccessful'), findsOneWidget);
    expect(find.textContaining('This voucher changed.'), findsWidgets);
  });
  testWidgets('changing accounts closes editor and prevents stale saves', (
    tester,
  ) async {
    await open(tester);
    await edit(tester);
    rewards.switchAccount('customer-b');
    await tester.pumpAndSettle();
    expect(find.text('Save changes'), findsNothing);
    expect(store.editedOffers, isEmpty);
  });
  testWidgets(
    'stock cannot be lower than redeemed count and minimum leaves RM2',
    (tester) async {
      await open(tester);
      store.catalogue = [
        RewardOffer.fromMap({...offerRow(), 'redeemed_count': 3}),
      ];
      await tester.tap(find.byTooltip('Refresh offers'));
      await tester.pumpAndSettle();
      await edit(tester);
      await tester.enterText(
        find.byKey(const ValueKey('voucher-field-stock_limit')),
        '2',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Minimum order (cents)'),
        '600',
      );
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 redeemed vouchers'), findsOneWidget);
      expect(
        find.text('Minimum order must leave RM2 payable.'),
        findsOneWidget,
      );
      expect(store.editedOffers, isEmpty);
    },
  );
}
