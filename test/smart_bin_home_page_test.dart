import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'support/road_distance_fixtures.dart';
import 'dart:async';
import 'package:ecocycle/src/widgets/app_widgets.dart' show SurfaceCard;

import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/screens/customer/dispose_page.dart';
import 'package:ecocycle/src/screens/customer/redeem_rewards_page.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_home_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/realtime_sections.dart';
import 'package:ecocycle/src/screens/customer/smart_bin_details_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';

import 'profile_page_test.dart' show record;
import 'support/reward_fixtures.dart';
import 'support/smart_bin_fixtures.dart';
import 'support/voucher_fixtures.dart';

class _HomeDisposals extends MemoryDisposalStore {
  _HomeDisposals(super.time);
  List<DisposalBin>? items;
  @override
  Future<List<DisposalBin>> bins() async => items ?? await super.bins();
}

AccountDetails _profile(
  String name,
  LatLng? point, {
  String owner = 'auth-user',
}) {
  final base = record(owner, name);
  return AccountDetails(
    user: base.user,
    customer: CustomerAccountData(
      customerId: base.customer.customerId,
      userId: owner,
      defaultAddress: 'Saved home address',
      preferredContact: null,
      customerStatus: 'active',
      createdAt: base.customer.createdAt,
      pickupLat: point?.latitude,
      pickupLng: point?.longitude,
    ),
  );
}

void main() {
  late FixtureRoadDistances routeSource;
  late SmartBinRoadDistances roadDistances;
  late _HomeDisposals disposals;
  late MemoryRewardStore rewards;
  late MemoryVoucherStore vouchers;
  late List<int> destinations;
  String? openedBin;
  var nearbyViews = 0;
  final now = DateTime.now().toUtc();

  setUp(() {
    routeSource = FixtureRoadDistances();
    roadDistances = SmartBinRoadDistances(source: routeSource);
    disposals = _HomeDisposals(now);
    rewards = MemoryRewardStore()..userId = 'auth-user';
    rewards.account = RewardAccount.fromMap(walletRow(points: 137));
    vouchers = MemoryVoucherStore(rewards);
    destinations = [];
    openedBin = null;
    nearbyViews = 0;
  });
  tearDown(() async {
    await disposals.close();
    await rewards.close();
  });

  Future<void> open(
    WidgetTester tester, {
    bool dark = false,
    bool settle = true,
    double scale = 1,
    String name = 'Alice',
    ValueChanged<StateSetter>? captureUpdate,
    LatLng? pickupPoint = const LatLng(2.51, 102.81),
    Future<AccountDetails>? profile,
  }) async {
    var active = true;
    final account = profile ?? Future.value(_profile(name, pickupPoint));
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, update) {
              captureUpdate?.call(
                (fn) => update(() {
                  fn();
                  active = !active;
                }),
              );
              return SmartBinHomePage(
                roadDistances: roadDistances,
                account: account,
                active: active,
                disposalStore: disposals,
                rewardStore: rewards,
                voucherStore: vouchers,
                onNavigate: destinations.add,
                onOpenBin: (id) => openedBin = id,
                onViewNearbyBins: () => nearbyViews++,
              );
            },
          ),
        ),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
    }
  }

  Future<void> tap(
    WidgetTester tester,
    Finder finder, {
    double delta = 180,
  }) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(finder, delta);
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'Home shows the nearest road routes rather than geometric proximity',
    (tester) async {
      disposals.items = [
        for (var i = 1; i <= 4; i++)
          DisposalBin.fromMap({
            ...binRow(now),
            'bin_code': 'SB-$i',
            'location_name': 'Road Hall $i',
            'latitude': 2.5 + i * .01,
            'longitude': 102.8,
          }),
      ];
      for (var i = 1; i <= 4; i++) {
        routeSource.overrides[routeSource.key(LatLng(2.5 + i * .01, 102.8))] = [
          12.0,
          8.0,
          3.0,
          1.0,
        ][i - 1];
      }
      await open(tester, pickupPoint: const LatLng(2.5, 102.8));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-nearby-bin-SB-4')),
        180,
      );
      await tester.pumpAndSettle();
      expect(find.text('Road Hall 1'), findsNothing);
      expect(find.text('1.0 km away'), findsOneWidget);
      expect(find.text('3.0 km away'), findsOneWidget);
      expect(find.text('8.0 km away'), findsOneWidget);
      expect(routeSource.calls, 1);
      expect(find.textContaining('straight-line'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unavailable road routes never become guessed nearby bins', (
    tester,
  ) async {
    routeSource.error = StateError('unavailable');
    await open(tester);
    await tap(tester, find.text('Find bins'));
    expect(find.textContaining('Road routes are unavailable'), findsOneWidget);
    expect(find.textContaining('km away'), findsNothing);
    expect(find.byType(SmartBinLocationCard), findsNothing);
    expect(routeSource.calls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'View bins requests nearby browsing rather than selecting a bin',
    (tester) async {
      await open(tester);
      await tap(tester, find.text('View bins'));
      expect(nearbyViews, 1);
      expect(openedBin, isNull);
      expect(destinations, isEmpty);
      expect(disposals.createCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'home uses real profile, wallet and bin monitoring with working shortcuts',
    (tester) async {
      await open(tester);
      expect(find.text('Hi, Alice'), findsOneWidget);
      expect(find.text('137 points'), findsOneWidget);
      await tester.scrollUntilVisible(find.byType(SmartBinLocationCard), 160);
      await tester.pumpAndSettle();
      expect(find.text('Community Hall'), findsOneWidget);
      expect(find.text('Fill level'), findsOneWidget);
      expect(find.text('40%'), findsOneWidget);
      expect(find.byType(SmartBinLocationCard), findsOneWidget);
      expect(find.text('Nearby Smart Bins'), findsOneWidget);
      expect(find.text('Smart Bin spotlight'), findsNothing);
      expect(find.text('1.6 km away'), findsOneWidget);
      final card = tester.widget<SmartBinLocationCard>(
        find.byType(SmartBinLocationCard),
      );
      expect(card.bin.id, binCode);
      expect(card.bin.address, (await disposals.bins()).first.location.address);
      expect(card.showDistance, isTrue);
      for (final old in [
        '0.8 km',
        '56%',
        'AI Result',
        '6 categories',
        'Nearest Smart Bin',
      ]) {
        expect(find.text(old), findsNothing);
      }
      await tap(tester, find.text('Find bins'), delta: -180);
      await tap(tester, find.text('Start disposal'), delta: -180);
      await tap(tester, find.text('View wallet'));
      expect(destinations, [1, 2, 3]);
      await tap(tester, find.byType(SmartBinLocationCard));
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(openedBin, binCode);
      expect(disposals.createCount, 0);
      expect(disposals.cancelCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Redeem rewards is beside actual zero points, opens catalogue and refreshes Home on return',
    (tester) async {
      rewards.account = RewardAccount.fromMap(walletRow(points: 0));
      await open(tester);
      final points = find.byKey(const ValueKey('home-reward-points'));
      final redeem = find.byKey(const ValueKey('home-redeem-rewards'));
      expect(find.text('0 points'), findsOneWidget);
      expect(
        tester.getTopLeft(redeem).dx,
        greaterThan(tester.getTopRight(points).dx),
      );
      expect(
        tester.getCenter(redeem).dy,
        closeTo(tester.getCenter(points).dy, 1),
      );
      expect(tester.widget<FilledButton>(redeem).onPressed, isNotNull);
      await tap(tester, redeem);
      expect(find.byType(RedeemRewardsPage), findsOneWidget);
      expect(find.text('RM5 Marketplace voucher'), findsOneWidget);
      expect(vouchers.redemptions, 0);
      rewards.account = RewardAccount.fromMap(walletRow(points: 250));
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('250 points'), findsOneWidget);
      expect(vouchers.redemptions, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Home shows three nearest bins by real distance, including nearby unavailable bins',
    (tester) async {
      DisposalBin item(
        String id,
        String code,
        double latitude, {
        String status = 'normal',
      }) => DisposalBin.fromMap({
        ...binRow(now),
        'bin_code': code,
        'status': status,
        'location_name': 'Hall $id',
        'latitude': latitude,
        'longitude': 102.8,
      });
      disposals.items = [
        item('far', 'AA-001', 2.6),
        item('third', 'CC-003', 2.52),
        item('near', 'ZZ-004', 2.501, status: 'unavailable'),
        item('middle', 'MM-002', 2.51),
      ];
      await open(tester, pickupPoint: const LatLng(2.5, 102.8));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-nearby-bin-ZZ-004')),
        180,
      );
      await tester.pumpAndSettle();
      final ordered = tester
          .widgetList<Padding>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is Padding &&
                  widget.child?.key is ValueKey<String> &&
                  (widget.child!.key! as ValueKey<String>).value.startsWith(
                    'home-nearby-bin-',
                  ),
            ),
          )
          .map((widget) => (widget.child!.key! as ValueKey<String>).value)
          .toList();
      expect(ordered, [
        'home-nearby-bin-ZZ-004',
        'home-nearby-bin-MM-002',
        'home-nearby-bin-CC-003',
      ]);
      expect(find.text('Hall far'), findsNothing);
      expect(find.text('0.1 km away'), findsOneWidget);
      expect(find.text('1.1 km away'), findsOneWidget);
      expect(find.text('2.2 km away'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Unavailable'), 160);
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);
      await tap(
        tester,
        find.descendant(
          of: find.byKey(const ValueKey('home-nearby-bin-MM-002')),
          matching: find.byType(SmartBinLocationCard),
        ),
      );
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(openedBin, 'MM-002');
      expect(disposals.createCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'missing pickup point prompts profile without inventing a nearby bin',
    (tester) async {
      await open(tester, pickupPoint: null);
      await tap(tester, find.text('Set home address'));
      expect(destinations, [4]);
      expect(find.text('Community Hall'), findsNothing);
      expect(find.textContaining('km away'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('nearby bins never use another account profile point', (
    tester,
  ) async {
    await open(
      tester,
      profile: Future.value(
        _profile(
          'Someone else',
          const LatLng(2.51, 102.81),
          owner: 'another-user',
        ),
      ),
    );
    await tap(tester, find.text('Retry'));
    expect(destinations, [0]);
    expect(find.text('Community Hall'), findsNothing);
    expect(find.textContaining('km away'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('editing profile point recalculates Home proximity order', (
    tester,
  ) async {
    DisposalBin item(String id, double latitude) => DisposalBin.fromMap({
      ...binRow(now),
      'bin_code': 'SB-$id',
      'location_name': 'Hall $id',
      'latitude': latitude,
      'longitude': 102.8,
    });
    disposals.items = [item('north', 2.6), item('south', 2.5)];
    await open(tester, pickupPoint: const LatLng(2.5, 102.8));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('home-nearby-bin-SB-south')),
      180,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('home-nearby-bin-SB-south')))
          .dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('home-nearby-bin-SB-north')))
            .dy,
      ),
    );
    await open(tester, pickupPoint: const LatLng(2.6, 102.8));
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('home-nearby-bin-SB-north')),
      120,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .getTopLeft(find.byKey(const ValueKey('home-nearby-bin-SB-north')))
          .dy,
      lessThan(
        tester
            .getTopLeft(find.byKey(const ValueKey('home-nearby-bin-SB-south')))
            .dy,
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'recent activity shows only newest three and opens authenticated details',
    (tester) async {
      disposals.records = List.generate(
        4,
        (i) => SmartBinDisposal.fromMap({
          ...disposalRow(now.subtract(Duration(days: i))),
          'disposal_id': 'record-$i',
        }),
      ).reversed.toList();
      await open(tester);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('home-disposal-record-0')),
        180,
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('home-disposal-record-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home-disposal-record-2')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('home-disposal-record-3')),
        findsNothing,
      );
      await tap(tester, find.byKey(const ValueKey('home-disposal-record-0')));
      expect(find.byType(DisposalDetailPage), findsOneWidget);
      await tap(tester, find.text('Reference details'));
      expect(find.text('record-0'), findsOneWidget);
      expect(disposals.createCount, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed reads never become a fake zero balance or empty successful history',
    (tester) async {
      rewards.failure = StateError('unavailable');
      disposals.loadError = StateError('unavailable');
      await open(tester);
      expect(find.text('Points unavailable'), findsOneWidget);
      expect(find.text('0 points'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('home-redeem-rewards')),
            )
            .onPressed,
        isNull,
      );
      expect(find.text('No disposal records yet.'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Disposal history is unavailable.'),
        180,
      );
      await tester.pumpAndSettle();
      expect(find.text('Disposal history is unavailable.'), findsOneWidget);
      rewards.failure = null;
      disposals.loadError = null;
      await tap(tester, find.byTooltip('Refresh home'), delta: -180);
      expect(find.text('137 points'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('No disposal records yet.'),
        180,
      );
      await tester.pumpAndSettle();
      expect(find.text('No disposal records yet.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('First balance load has one compact indicator inside the card', (
    tester,
  ) async {
    rewards.pending = Completer<RewardAccount>();
    await open(tester, settle: false);
    final refresh = find.byTooltip('Refresh home');
    final card = find
        .ancestor(of: refresh, matching: find.byType(SurfaceCard))
        .first;
    final spinner = find.descendant(
      of: card,
      matching: find.byType(CircularProgressIndicator),
    );
    expect(tester.getSize(spinner), const Size(18, 18));
    expect(find.text('Loading points\u2026'), findsOneWidget);
    expect(find.text('0 points'), findsNothing);
    rewards.pending!.complete(RewardAccount.fromMap(walletRow(points: 137)));
    await tester.pumpAndSettle();
    expect(find.text('137 points'), findsOneWidget);
  });

  testWidgets(
    'manual refresh keeps loaded points and activity visible while waiting',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      disposals.records = [SmartBinDisposal.fromMap(disposalRow(now))];
      await open(tester);
      disposals.loading = Completer<DisposalSnapshot>();
      rewards.pending = Completer<RewardAccount>();
      await tester.tap(find.byTooltip('Refresh home'));
      await tester.pump();
      expect(find.text('137 points'), findsOneWidget);
      expect(find.byKey(ValueKey('home-disposal-$disposalId')), findsOneWidget);
      rewards.pending!.complete(RewardAccount.fromMap(walletRow(points: 250)));
      disposals.loading!.complete(
        DisposalSnapshot(
          customerId: customerId,
          session: null,
          records: disposals.records,
          hasMore: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('250 points'), findsOneWidget);
      expect(find.byType(AppLoadingIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('inactive home stops polling and refreshes again when reopened', (
    tester,
  ) async {
    late StateSetter toggle;
    await open(tester, captureUpdate: (update) => toggle = update);
    toggle(() {});
    await tester.pumpAndSettle();
    final reads = disposals.loads, wallets = rewards.loads;
    await tester.pump(const Duration(seconds: 60));
    await tester.pumpAndSettle();
    expect(disposals.loads, reads);
    expect(rewards.loads, wallets);
    toggle(() {});
    await tester.pumpAndSettle();
    expect(disposals.loads, greaterThan(reads));
    expect(rewards.loads, greaterThan(wallets));
    expect(tester.takeException(), isNull);
  });

  testWidgets('logout clears profile, points and disposal data', (
    tester,
  ) async {
    disposals.records = [SmartBinDisposal.fromMap(disposalRow(now))];
    await open(tester);
    disposals.signOut();
    rewards.switchAccount(null);
    await tester.pumpAndSettle();
    expect(find.text('Hi, Alice'), findsNothing);
    expect(find.text('137 points'), findsNothing);
    expect(find.byKey(ValueKey('home-disposal-$disposalId')), findsNothing);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'unavailable bins hide fill readings and real empty bin lists stay empty',
    (tester) async {
      disposals.items = [
        DisposalBin.fromMap({...binRow(now), 'status': 'unavailable'}),
      ];
      await open(tester);
      await tester.scrollUntilVisible(find.text('Unavailable'), 160);
      await tester.pumpAndSettle();
      expect(find.text('Unavailable'), findsOneWidget);
      expect(find.text('40%'), findsNothing);
      expect(find.text('Fill reading unavailable'), findsOneWidget);
      disposals.items = [];
      await tap(tester, find.byTooltip('Refresh home'), delta: -180);
      await tester.scrollUntilVisible(
        find.text('No Smart Bins registered yet.'),
        160,
      );
      expect(find.text('No Smart Bins registered yet.'), findsOneWidget);
      expect(find.text('Community Hall'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'narrow dark screen supports larger text and long customer names',
    (tester) async {
      tester.view.physicalSize = const Size(320, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      disposals.records = [SmartBinDisposal.fromMap(disposalRow(now))];
      await open(
        tester,
        dark: true,
        scale: 1.5,
        name: 'Alice Long Customer Name',
      );
      final sharedCard = find.byType(SmartBinLocationCard);
      await tap(tester, sharedCard);
      expect(find.byType(SmartBinDetailsPage), findsNothing);
      expect(openedBin, binCode);
      expect(tester.takeException(), isNull);
    },
  );
}
