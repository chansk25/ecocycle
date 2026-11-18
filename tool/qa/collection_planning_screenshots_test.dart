// Production widgets with isolated demonstration data; no cloud writes.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/admin/collection_planning_page.dart';
import 'package:ecocycle/src/screens/admin/home_collection_admin_page.dart';
import 'package:ecocycle/src/screens/shared/collector_timetable_page.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import '../../test/support/planning_fixture.dart';
import '../../test/support/schedule_fixture.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/profile_page_test.dart' show MemoryAccountStore;
import '../../test/order_photos_profile_test.dart' show pointsAccount;
import '../../test/marketplace_page_test.dart' show FakeMarketplaceStore;
import '../../test/home_collection_test.dart'
    show FakeCollectionStore, jobWithStatus;
import '../../test/collection_planning_test.dart' show tapText, showText;
import 'typography_screenshots_test.dart' as harness;
import 'design_screenshots_test.dart' as fonts;

final output = Directory(
  Platform.environment['ECOCYCLE_QA_SCREENSHOT_DIR'] ??
  '${Directory.current.parent.path}/EcoCycle_Local_Artifacts/collector-planning-2026-11-10/screenshots',
);
Future<void> snap(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  expect(t.takeException(), isNull, reason: name);
  final boundary =
      harness.boundaryKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
  await t.runAsync(() async {
    await output.create(recursive: true);
    final image = await boundary.toImage(pixelRatio: 1.4);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(data!.buffer.asUint8List());
    image.dispose();
  });
}

class RecommendationFixture extends FakeCollectionStore {
  RecommendationFixture() : super(jobWithStatus('confirmed', withPoint: true));
  @override
  Future<List<CollectorAssignmentOption>> loadAssignmentOptions(
    String bookingId,
  ) async => [
    CollectorAssignmentOption(
      collector: collector,
      eligible: true,
      recommended: true,
      dayTasks: 1,
      areaName: 'Segamat',
      previousStopKm: 2.4,
    ),
    const CollectorAssignmentOption(
      collector: CollectorAccount(
        collectorId: 'collector-other',
        userId: 'staff-other',
        name: 'Mei Collector',
        vehicleNo: 'JST 2248',
        assignedArea: 'Segamat',
        availabilityStatus: 'available',
      ),
      eligible: true,
      dayTasks: 3,
      areaName: 'Segamat',
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(fonts.loadFonts);
  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    testWidgets('Collection planning screenshots ${mode.name}', (t) async {
      final people = MemoryScheduleStore().people
          .map(CollectorAccount.fromMap)
          .toList();
      Widget planner({String type = 'template', bool single = false}) =>
          CollectionPlanningPage(
            collectors: people,
            store: MemoryPlanningStore(),
            initialCollectorId: scheduleCollectorId,
            initialMode: type,
            initialDate: single
                ? kualaLumpurToday().add(const Duration(days: 1))
                : null,
          );
      await harness.mount(
        t,
        planner(),
        mode,
        width: 1200,
        height: 1050,
        scaffold: false,
      );
      await tapText(t, 'Service areas');
      await snap(t, '${mode.name}-01-service-areas');
      await harness.mount(
        t,
        planner(),
        mode,
        width: 1200,
        height: 1780,
        scaffold: false,
      );
      await snap(t, '${mode.name}-02-weekly-template');
      await harness.mount(
        t,
        planner(type: 'batch', single: true),
        mode,
        width: 1200,
        height: 1350,
        scaffold: false,
      );
      await tapText(t, 'Preview changes');
      t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await snap(t, '${mode.name}-03-reviewed-publication');
      await harness.mount(
        t,
        HomeCollectionAdminPage(store: RecommendationFixture()),
        mode,
        width: 1200,
        height: 1000,
      );
      await tapText(t, 'Assign collector');
      await snap(t, '${mode.name}-04-recommended-dispatch');
      final schedule = MemoryScheduleStore()..onlySelf = true;
      for (final row in schedule.rows) {
        row['area_name'] = 'Segamat';
        row['service_area_id'] = 'area-segamat';
        row['schedule_source'] = 'template';
        row['note'] = 'Weekly template';
      }
      await harness.mount(
        t,
        Scaffold(
          appBar: AppBar(title: const Text('My schedule')),
          body: CollectorTimetablePage(
            admin: false,
            store: schedule,
            initialDate: scheduleDay,
          ),
        ),
        mode,
        width: 390,
        height: 940,
        scaffold: false,
      );
      await tapText(t, 'Day');
      t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .jumpTo(0);
      await snap(t, '${mode.name}-05-collector-day');
      final rewards = MemoryRewardStore()
        ..account = RewardAccount.fromMap({
          ...walletRow(points: 1200, earned: 1500),
          'tier_level': 'silver',
          'display_name': 'EcoCycle customer',
        });
      rewards.transactions = [
        RewardTransaction.fromMap({
          ...transactionRow(3),
          'points': -300,
          'transaction_type': 'redeem',
          'source_type': 'voucher_redemption',
          'balance_after': 1200,
        }),
        RewardTransaction.fromMap({
          ...transactionRow(2),
          'points': 1000,
          'balance_after': 1500,
        }),
        RewardTransaction.fromMap({
          ...transactionRow(1),
          'points': 500,
          'balance_after': 500,
        }),
      ];
      addTearDown(rewards.close);
      await harness.mount(
        t,
        ProfilePage(
          subsystem: Subsystem.homeCollection,
          store: MemoryAccountStore(pointsAccount()),
          marketplaceStore: FakeMarketplaceStore(),
          rewardStore: rewards,
        ),
        mode,
        width: 390,
        height: 920,
      );
      await snap(t, '${mode.name}-06-profile-rewards');
      await t.tap(find.byKey(const Key('profile-rewards')));
      await snap(t, '${mode.name}-07-shared-reward-wallet');
      await harness.mount(
        t,
        planner(type: 'batch', single: true),
        mode,
        width: 360,
        height: 900,
        scale: 1.3,
        scaffold: false,
      );
      await tapText(t, 'Preview changes');
      await showText(t, 'Publish reviewed schedule');
      await snap(t, '${mode.name}-08-phone-large-text');
    });
  }
}
