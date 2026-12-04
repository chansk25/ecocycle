import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'support/road_distance_fixtures.dart';
import 'package:ecocycle/src/app.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/widgets/disposal_presentation.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/widgets/smart_bin_explorer.dart';
import 'package:latlong2/latlong.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:ecocycle/src/screens/customer/profile_edit_screens.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/marketplace_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/theme/appearance.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart'
    show EcoPrimaryBottomNav, ScreenTitle;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'profile_page_test.dart'
    show MemoryAccountStore, EmptyMarketplaceStore, record;
import 'marketplace_page_test.dart' show FakeMarketplaceStore;
import 'support/fake_auth_service.dart';
import 'support/smart_bin_fixtures.dart' as disposal;
import 'support/reward_fixtures.dart' as reward;

class _TwoBinDisposalStore extends disposal.MemoryDisposalStore {
  _TwoBinDisposalStore(super.time);

  static const otherBinCode = 'SB-JHR-002';

  @override
  Future<List<DisposalBin>> bins() async => [
    ...await super.bins(),
    DisposalBin.fromMap({
      ...disposal.binRow(time),
      'bin_code': otherBinCode,
      'location_name': 'Library',
    }),
  ];
}

Future<void> _settle(WidgetTester tester) async {
  await tester.pumpAndSettle(
    const Duration(milliseconds: 100),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 5),
  );
}

Future<void> _systemBack(WidgetTester tester) async {
  // handlePopRoute/maybePop are asynchronous. Start dispatch, then let the
  // test binding flush microtasks and frames before awaiting it; awaiting first
  // can deadlock this fake-async test even though the app's route is poppable.
  var completed = false;
  bool? handled;
  final back = tester.binding.handlePopRoute().then((value) {
    handled = value;
    completed = true;
  });
  await tester.pump();
  await _settle(tester);
  expect(
    completed,
    isTrue,
    reason: 'System Back must finish without waiting indefinitely.',
  );
  expect(handled, isTrue, reason: 'The app must handle Back without exiting.');
  await back;
}

Future<FakeAuthService> _openService(
  WidgetTester tester, {
  MarketplaceStore? market,
  Subsystem subsystem = Subsystem.homeCollection,
  disposal.MemoryDisposalStore? disposalStore,
  reward.MemoryRewardStore? rewardStore,
  AccountDetails? account,
}) async {
  final roads = SmartBinRoadDistances(source: FixtureRoadDistances());
  final auth = FakeAuthService();
  auth.profile = auth.makeProfile();
  await tester.pumpWidget(
    AuthScope(
      service: auth,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => CustomerShell(
                      subsystem: subsystem,
                      roadDistances: roads,
                      disposalStore: disposalStore,
                      rewardStore: rewardStore,
                      accountStore: MemoryAccountStore(
                        account ?? record('user', 'Alice'),
                      ),
                      marketplaceStore: market ?? EmptyMarketplaceStore(),
                    ),
                  ),
                );
              },
              child: const Text('Service selector'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Service selector'));
  await _settle(tester);
  return auth;
}

void main() {
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets(
      'Smart Bin theme follows tabs and detail routes in ${mode.name}',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(360, 800);
        addTearDown(t.view.reset);
        final auth = FakeAuthService()
          ..profile = FakeAuthService().makeProfile();
        final appearance = AppearanceController(initialMode: mode);
        addTearDown(appearance.dispose);
        await t.pumpWidget(
          EcoCycleApp(authService: auth, appearance: appearance),
        );
        await _settle(t);
        final disposals = disposal.MemoryDisposalStore(DateTime.now());
        final wallet = reward.MemoryRewardStore();
        addTearDown(disposals.close);
        addTearDown(wallet.close);
        final selectorContext = t.element(find.text('Choose your service'));
        Navigator.of(selectorContext).push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(arguments: Subsystem.smartBin),
            builder: (_) => CustomerShell(
              subsystem: Subsystem.smartBin,
              accountStore: MemoryAccountStore(record('user', 'Alice')),
              disposalStore: disposals,
              rewardStore: wallet,
              roadDistances: SmartBinRoadDistances(
                source: FixtureRoadDistances(),
              ),
            ),
          ),
        );
        await _settle(t);
        final palette = mode == ThemeMode.dark
            ? AppPalette.dark
            : AppPalette.light;
        void expectGreen(Finder target) {
          final c = t.element(target.first);
          expect(c.accent, palette.green);
          expect(c.headingColor, palette.ink);
          expect(c.colors.red, palette.red);
          expect(c.colors.green, palette.green);
        }

        expectGreen(find.text('Start disposal'));
        await t.tap(find.text('Bins').last);
        await _settle(t);
        final binsTitle = find.text('Find a Smart Bin');
        expectGreen(binsTitle);
        expect(
          find.ancestor(of: binsTitle, matching: find.byType(ScreenTitle)),
          findsOneWidget,
        );
        await t.tap(find.byKey(const Key('primary-dispose-nav')));
        await _settle(t);
        expectGreen(find.text('Smart Bin disposal'));
        await t.tap(find.text('Me').last);
        await _settle(t);
        final me = t.element(find.text('My account'));
        expect(me.accent, palette.green);
        expect(me.headingColor, palette.ink);
        expect(
          t.element(find.byType(EcoPrimaryBottomNav)).accent,
          palette.green,
        );
        final edit = find.text('Edit').first;
        await Scrollable.ensureVisible(t.element(edit), alignment: .4);
        await _settle(t);
        await t.tap(edit);
        await _settle(t);
        expect(
          t.element(find.text('Edit personal details')).accent,
          palette.green,
        );
        await _systemBack(t);
        final rewardsLink = find.byKey(const Key('profile-rewards'));
        await Scrollable.ensureVisible(t.element(rewardsLink), alignment: .45);
        await _settle(t);
        await t.tap(rewardsLink);
        await _settle(t);
        expectGreen(find.text('Reward Wallet'));
        await t.tap(find.text('Home').last);
        await _settle(t);
        await t.tap(find.byTooltip('Switch service'));
        await _settle(t);
        final selector = t.element(find.text('Choose your service'));
        expect(selector.accent, palette.green);
        expect(selector.headingColor, palette.ink);
        await t.tap(find.text('Valuable E-Waste'));
        await _settle(t);
        final collection = t.element(find.text('Estimate & book pickup'));
        expect(collection.accent, palette.green);
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('Raised labels use the service colour only on the active tab', (
    t,
  ) async {
    for (final theme in [AppTheme.light, AppTheme.dark]) {
      for (final (label, accent) in [
        ('Book', AppColors.green),
        ('Dispose', AppColors.blue),
      ]) {
        var selected = 0;
        final hint = label == 'Book' ? 'Book home pickup' : 'Open disposal QR';
        await t.pumpWidget(
          MaterialApp(
            theme: theme,
            home: StatefulBuilder(
              builder: (context, update) => Scaffold(
                bottomNavigationBar: EcoPrimaryBottomNav(
                  items: [
                    for (final name in [
                      'Home',
                      'Browse',
                      label,
                      'Activity',
                      'Me',
                    ])
                      EcoNavItem(
                        label: name,
                        icon: Icons.circle_outlined,
                        activeIcon: Icons.circle,
                      ),
                  ],
                  selectedIndex: selected,
                  activeColor: accent,
                  centerHint: hint,
                  onSelected: (index) => update(() => selected = index),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final text = find.text(label);
        final palette = t.element(text).colors;
        final idle = theme.brightness == Brightness.dark
            ? Colors.white
            : palette.ink;
        Color? labelColor() => t.widget<Text>(text).style?.color;
        expect(labelColor(), idle);
        final press = await t.startGesture(t.getCenter(text));
        await t.pump(const Duration(seconds: 1));
        expect(find.text(hint), findsNothing);
        expect(t.getSemantics(find.bySemanticsLabel(hint)).label, hint);
        await press.up();
        await t.pumpAndSettle();
        expect(labelColor(), palette.tone(accent));
        await t.tap(find.text('Home'));
        await t.pumpAndSettle();
        expect(labelColor(), idle);
      }
    }
  });

  testWidgets(
    'Scrolls beside the raised tab and clears the system gesture inset',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 690);
      t.view.padding = const FakeViewPadding(bottom: 24);
      t.view.viewPadding = const FakeViewPadding(bottom: 24);
      addTearDown(t.view.reset);
      await _openService(t, market: FakeMarketplaceStore());
      final list = find
          .descendant(
            of: find.byType(CollectionHomePage),
            matching: find.byType(Scrollable),
          )
          .first;
      final viewport = t.getRect(list);
      final center = find.byKey(const Key('primary-book-nav'));
      final home = find
          .ancestor(of: find.text('Home'), matching: find.byType(InkWell))
          .first;
      final panelTop = t.getTopLeft(home).dy;
      // The bar floats: Home runs beneath it to the bottom of the screen.
      expect(viewport.bottom, closeTo(690, 1));
      expect(t.getTopLeft(center).dy, lessThan(panelTop - 15));
      expect(
        t.getBottomLeft(home).dy,
        closeTo(690 - 24 - EcoPrimaryBottomNav.gap, 1),
      );
      final position = t.state<ScrollableState>(list).position;
      for (final x in [40.0, 310.0]) {
        position.jumpTo(0);
        await t.pump();
        await t.dragFrom(Offset(x, panelTop - 8), const Offset(0, -75));
        await _settle(t);
        expect(position.pixels, greaterThan(0));
      }
      // A visible keyboard already insets the body. Avoid reserving the bar twice.
      t.view.viewInsets = const FakeViewPadding(bottom: 260);
      t.view.padding = FakeViewPadding.zero;
      await t.pumpAndSettle();
      expect(t.getBottomLeft(list).dy, closeTo(690 - 260, 1));
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'raised Dispose label opens the existing tab and preserves its state',
    (t) async {
      final store = disposal.MemoryDisposalStore(DateTime.now().toUtc())
        ..userId = 'user';
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(store.close);
      addTearDown(rewards.close);
      await _openService(
        t,
        subsystem: Subsystem.smartBin,
        disposalStore: store,
        rewardStore: rewards,
      );
      final center = find.byKey(const Key('primary-dispose-nav'));
      final label = find.descendant(of: center, matching: find.text('Dispose'));
      expect(
        t.getTopLeft(center).dy,
        lessThan(t.getTopLeft(find.text('Bins').hitTestable()).dy),
      );
      await t.tap(label);
      await _settle(t);
      final state = t.state(find.byType(DisposePage));
      await t.tap(find.text('Me').hitTestable());
      await _settle(t);
      await t.tap(center);
      await _settle(t);
      expect(t.state(find.byType(DisposePage)), same(state));
      expect(store.createCount, 0);
      expect(store.cancelCount, 0);
      await t.pumpWidget(const SizedBox());
      await t.pump();
    },
  );
  testWidgets(
    'returning from Rewards starts a fresh Dispose visit after earning points',
    (tester) async {
      final now = DateTime.now().toUtc();
      final store = disposal.MemoryDisposalStore(now)
        ..userId = 'user'
        ..session = DisposalQrSession.fromMap(
          disposal.sessionRow(now, status: 'used'),
        );
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(store.close);
      addTearDown(rewards.close);
      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: store,
        rewardStore: rewards,
      );
      final disposeTab = find.byKey(const Key('primary-dispose-nav'));
      await tester.tap(disposeTab);
      await _settle(tester);
      expect(
        tester.widget<DisposalProgress>(find.byType(DisposalProgress)).current,
        2,
      );

      store.session = DisposalQrSession.fromMap({
        ...disposal.sessionRow(now, status: 'used'),
        'closed_at': now.toIso8601String(),
      });
      store.records = [
        SmartBinDisposal.fromMap({
          ...disposal.disposalRow(now),
          'item_type': 'computer_mouse',
          'disposal_status': 'accepted',
        }),
      ];
      store.station = const DisposalStationState(
        StationStage.mouseRewarded,
        disposalId: disposal.disposalId,
        points: 100,
        creditedBasis: 'demo_cycle',
      );
      store.events.add(null);
      await _settle(tester);
      final result = find.byType(AlertDialog);
      expect(
        find.descendant(of: result, matching: find.text('Disposal successful')),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: result, matching: find.text('View rewards')),
      );
      await _settle(tester);
      expect(find.byType(RewardsPage), findsOneWidget);

      await tester.tap(disposeTab);
      await _settle(tester);
      expect(
        tester.widget<DisposalProgress>(find.byType(DisposalProgress)).current,
        0,
      );
      expect(find.text('Choose bin').hitTestable(), findsOneWidget);
      expect(find.text('+100 points'), findsNothing);
      expect(store.records.single.disposalId, disposal.disposalId);
      expect(store.createCount, 0);
      expect(store.cancelCount, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets('Home View more opens and expands history in the Dispose tab', (
    tester,
  ) async {
    final now = DateTime.now().toUtc();
    final store = disposal.MemoryDisposalStore(now)
      ..userId = 'user'
      ..records = List.generate(
        4,
        (i) => SmartBinDisposal.fromMap({
          ...disposal.disposalRow(now.subtract(Duration(days: i))),
          'disposal_id': 'history-$i',
        }),
      );
    final rewards = reward.MemoryRewardStore()..userId = 'user';
    addTearDown(store.close);
    addTearDown(rewards.close);
    await _openService(
      tester,
      subsystem: Subsystem.smartBin,
      disposalStore: store,
      rewardStore: rewards,
    );
    final more = find.text('View more');
    final heading = find.text('Disposal history');
    for (var visit = 0; visit < 2; visit++) {
      await tester.scrollUntilVisible(more, 180);
      await _settle(tester);
      await tester.tap(more);
      await _settle(tester);
      expect(find.byType(DisposePage).hitTestable(), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(DisposePage))).colorScheme.primary,
        AppColors.green,
      );
      expect(heading.hitTestable(), findsOneWidget);
      final older = find.byKey(const ValueKey('history-3'));
      await tester.scrollUntilVisible(older.hitTestable(), 180);
      await _settle(tester);
      expect(older.hitTestable(), findsOneWidget);
      await _systemBack(tester);
    }
    expect(store.createCount, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Home View all bins opens the Bins tab with a fresh Nearby request',
    (tester) async {
      final disposals = disposal.MemoryDisposalStore(DateTime.now().toUtc())
        ..userId = 'user';
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(disposals.close);
      addTearDown(rewards.close);
      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: disposals,
        rewardStore: rewards,
      );
      for (var version = 1; version <= 2; version++) {
        await tester.scrollUntilVisible(find.text('View all bins'), 180);
        await _settle(tester);
        await tester.tap(find.text('View all bins'));
        await _settle(tester);
        expect(find.byType(SmartBinsPage).hitTestable(), findsOneWidget);
        expect(
          Theme.of(
            tester.element(find.byType(SmartBinExplorer)),
          ).colorScheme.primary,
          AppColors.green,
        );
        final explorer = tester.widget<SmartBinExplorer>(
          find.byType(SmartBinExplorer),
        );
        expect(explorer.nearbyRequested, isTrue);
        expect(explorer.requestedBinId, isNull);
        expect(explorer.requestVersion, version);
        expect(find.byType(AlertDialog), findsNothing);
        await _systemBack(tester);
      }
      expect(disposals.createCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home nearby cards request the Bins map without replacing disposal state',
    (tester) async {
      final disposals = disposal.MemoryDisposalStore(DateTime.now().toUtc())
        ..userId = 'user';
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(disposals.close);
      addTearDown(rewards.close);
      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: disposals,
        rewardStore: rewards,
      );
      final home = tester.widget<SmartBinHomePage>(
        find.byType(SmartBinHomePage),
      );
      final disposalState = tester.state(
        find.byType(DisposePage, skipOffstage: false),
      );
      final explorerState = tester.state(
        find.byType(SmartBinExplorer, skipOffstage: false),
      );
      for (var version = 1; version <= 2; version++) {
        home.onOpenBin!(disposal.binCode);
        await _settle(tester);
        expect(find.byType(SmartBinsPage).hitTestable(), findsOneWidget);
        final explorer = tester.widget<SmartBinExplorer>(
          find.byType(SmartBinExplorer),
        );
        expect(explorer.requestedBinId, disposal.binCode);
        expect(explorer.requestVersion, version);
        expect(
          tester.state(find.byType(SmartBinExplorer)),
          same(explorerState),
        );
        expect(
          tester.state(find.byType(DisposePage, skipOffstage: false)),
          same(disposalState),
        );
        expect(find.byType(AlertDialog), findsNothing);
        await _systemBack(tester);
        expect(find.byType(SmartBinHomePage).hitTestable(), findsOneWidget);
      }
      expect(disposals.createCount, 0);
      expect(disposals.cancelCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Smart Bin profile shortcut opens the existing shared reward wallet',
    (tester) async {
      final disposals = disposal.MemoryDisposalStore(DateTime.now().toUtc())
        ..userId = 'user';
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(disposals.close);
      addTearDown(rewards.close);
      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: disposals,
        rewardStore: rewards,
      );
      await tester.tap(find.text('Me'));
      await _settle(tester);
      expect(find.text('View wallet').hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('profile-rewards')));
      await _settle(tester);
      expect(find.byType(RewardsPage).hitTestable(), findsOneWidget);
      expect(find.text('Reward Wallet').hitTestable(), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(RewardsPage))).colorScheme.primary,
        AppColors.green,
      );
      expect(
        find.textContaining('Reward earning and redemption are coming soon'),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'bin distances use own profile point, update on edits and clear on account changes',
    (tester) async {
      final store = disposal.MemoryDisposalStore(DateTime.now().toUtc())
        ..userId = 'user';
      final rewards = reward.MemoryRewardStore()..userId = 'user';
      addTearDown(store.close);
      addTearDown(rewards.close);
      AccountDetails account(double? lat, double? lng) {
        final base = record('user', 'Alice');
        return AccountDetails(
          user: base.user,
          customer: CustomerAccountData(
            customerId: base.customer.customerId,
            userId: 'user',
            defaultAddress: 'Saved home address',
            preferredContact: null,
            customerStatus: 'active',
            createdAt: base.customer.createdAt,
            pickupLat: lat,
            pickupLng: lng,
          ),
        );
      }

      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: store,
        rewardStore: rewards,
        account: account(2.5, 102.8),
      );
      SmartBinExplorer explorer() => tester.widget<SmartBinExplorer>(
        find.byType(SmartBinExplorer, skipOffstage: false),
      );
      expect(explorer().pickupPoint, const LatLng(2.5, 102.8));
      expect(
        find.descendant(
          of: find.byType(SmartBinsPage, skipOffstage: false),
          matching: find.text('Accepted items', skipOffstage: false),
        ),
        findsNothing,
      );
      final profile = tester.widget<ProfilePage>(
        find.byType(ProfilePage, skipOffstage: false),
      );
      profile.onAccountUpdated!(account(2.6, 102.9));
      await _settle(tester);
      expect(explorer().pickupPoint, const LatLng(2.6, 102.9));
      profile.onAccountUpdated!(account(91, double.nan));
      await _settle(tester);
      expect(explorer().pickupPoint, isNull);
      profile.onAccountUpdated!(account(2.5, 102.8));
      await _settle(tester);
      store.userId = 'another-user';
      store.auth.add('another-user');
      await _settle(tester);
      expect(explorer().pickupPoint, isNull);
      store.signOut();
      await _settle(tester);
      expect(explorer().pickupPoint, isNull);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
  testWidgets(
    'bin Dispose shortcut selects that bin in the existing tab',
    (tester) async {
      final disposalStore = _TwoBinDisposalStore(
        DateTime.now().toUtc(),
      );
      final rewardStore = reward.MemoryRewardStore();
      addTearDown(disposalStore.close);
      addTearDown(rewardStore.close);
      await _openService(
        tester,
        subsystem: Subsystem.smartBin,
        disposalStore: disposalStore,
        rewardStore: rewardStore,
      );
      final disposeTab = find.text('Dispose');
      await tester.tap(disposeTab);
      await _settle(tester);
      String? selectedBin() => tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>),
          )
          .initialValue;
      expect(selectedBin(), isNull);
      final state = tester.state(find.byType(DisposePage));
      await _systemBack(tester);

      final bins = tester.widget<SmartBinsPage>(
        find.byType(SmartBinsPage, skipOffstage: false),
      );
      bins.onDispose!(disposal.binCode);
      await _settle(tester);
      final page = tester.widget<DisposePage>(find.byType(DisposePage));
      expect(page.active, isTrue);
      expect(selectedBin(), disposal.binCode);
      bins.onDispose!(_TwoBinDisposalStore.otherBinCode);
      await _settle(tester);
      expect(tester.state(find.byType(DisposePage)), same(state));
      expect(selectedBin(), _TwoBinDisposalStore.otherBinCode);
      bins.onDispose!(disposal.binCode);
      await _settle(tester);
      expect(selectedBin(), disposal.binCode);

      disposalStore.session = DisposalQrSession.fromMap(
        disposal.sessionRow(disposalStore.time),
      );
      disposalStore.events.add(null);
      await _settle(tester);
      bins.onDispose!(_TwoBinDisposalStore.otherBinCode);
      await _settle(tester);
      expect(selectedBin(), disposal.binCode);
      expect(tester.takeException(), isNull);
      expect(disposalStore.createCount, 0);
      expect(disposalStore.cancelCount, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
  testWidgets(
    'Selector remains below service home and Back keeps the session',
    (tester) async {
      final auth = FakeAuthService();
      auth.profile = auth.makeProfile();
      await tester.pumpWidget(EcoCycleApp(authService: auth));
      await _settle(tester);
      await tester.tap(find.text('Valuable E-Waste'));
      await _settle(tester);
      expect(find.byType(CustomerShell), findsOneWidget);
      await tester.tap(find.byTooltip('Switch service'));
      await _settle(tester);
      expect(find.text('Choose your service'), findsOneWidget);
      expect(auth.profile, isNotNull);
      expect(auth.signOutCount, 0);
      expect(find.text('Welcome back'), findsNothing);
      await tester.tap(find.text('Valuable E-Waste'));
      await _settle(tester);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.text('Choose your service'), findsOneWidget);
      expect(auth.signOutCount, 0);
    },
  );

  testWidgets(
    'Profile detail and profile tab go back internally before service selector',
    (tester) async {
      final auth = await _openService(tester, market: FakeMarketplaceStore());
      await tester.tap(find.text('Me'));
      await _settle(tester);
      expect(
        Theme.of(tester.element(find.byType(ProfilePage))).colorScheme.primary,
        AppColors.green,
      );
      await tester.tap(find.byKey(const Key('profile-orders')));
      await _settle(tester);
      expect(find.byType(MyOrdersPage), findsOneWidget);
      await _systemBack(tester);
      expect(find.byType(MyOrdersPage), findsNothing);
      expect(find.text('My account'), findsOneWidget);
      // The new shortcuts push personal details down; scroll the edit action
      // away from the bottom navigation before tapping it.
      await Scrollable.ensureVisible(
        tester.element(find.text('Edit').first),
        alignment: 0.4,
      );
      await _settle(tester);
      await tester.tap(find.text('Edit').first);
      await _settle(tester);
      expect(find.byType(EditPersonalDetailsScreen), findsOneWidget);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.byType(EditPersonalDetailsScreen), findsNothing);
      expect(find.text('Personal details'), findsOneWidget);
      expect(find.byTooltip('Switch service'), findsNothing);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.byTooltip('Switch service'), findsOneWidget);
      await _systemBack(tester);
      await _settle(tester);
      expect(find.text('Service selector'), findsOneWidget);
      expect(auth.profile, isNotNull);
      expect(auth.signOutCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Market detail, cart, orders and nested route consume Back before home and selector',
    (tester) async {
      final auth = await _openService(tester, market: FakeMarketplaceStore());
      final session = auth.profile;
      await tester.tap(find.text('Market'));
      await _settle(tester);
      for (final (key, title) in [
        ('market-product-p1', 'Product detail'),
        ('market-open-cart', 'Cart'),
        ('market-orders', 'My orders'),
      ]) {
        await tester.scrollUntilVisible(
          find.byKey(Key(key)),
          160,
          scrollable: find.byType(Scrollable).first,
        );
        await _settle(tester);
        await tester.tap(find.byKey(Key(key)));
        await _settle(tester);
        expect(find.text(title), findsOneWidget);
        await _systemBack(tester);
        expect(find.byKey(const ValueKey('market-catalog')), findsOneWidget);
        expect(find.byTooltip('Switch service'), findsNothing);
        expect(auth.profile, same(session));
      }

      // Pushed routes inside the market navigator also return to the catalog,
      // without popping the service shell or exposing the selector/login.
      Navigator.of(tester.element(find.text('Refurbished Market'))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nested market route')),
        ),
      );
      await _settle(tester);
      expect(find.text('Nested market route'), findsOneWidget);
      await _systemBack(tester);
      expect(find.text('Nested market route'), findsNothing);
      expect(find.byKey(const ValueKey('market-catalog')), findsOneWidget);
      expect(find.byTooltip('Switch service'), findsNothing);
      await _systemBack(tester);
      expect(find.byTooltip('Switch service'), findsOneWidget);
      await _systemBack(tester);
      expect(find.text('Service selector'), findsOneWidget);
      expect(find.byType(CustomerShell), findsNothing);
      expect(auth.profile, same(session));
      expect(auth.signOutCount, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
