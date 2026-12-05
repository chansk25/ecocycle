// Screenshots of every customer page with the refreshed surfaces. Production
// widgets with isolated fixtures; no network access. Output goes to the
// external artifact folder (see AGENTS.md).
//
//   flutter test tool/qa/ui_refresh_customer_pages_test.dart
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ecocycle/src/data/marketplace_demo_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/models/reward_data.dart';
import 'package:ecocycle/src/screens/customer/appraisal_page.dart';
import 'package:ecocycle/src/screens/customer/booking_page.dart';
import 'package:ecocycle/src/screens/customer/collection_review_page.dart';
import 'package:ecocycle/src/screens/customer/customer_shell.dart';
import 'package:ecocycle/src/screens/customer/marketplace_page.dart';
import 'package:ecocycle/src/screens/customer/my_orders_page.dart';
import 'package:ecocycle/src/screens/customer/order_detail_page.dart';
import 'package:ecocycle/src/screens/customer/profile_page.dart';
import 'package:ecocycle/src/screens/customer/redeem_rewards_page.dart';
import 'package:ecocycle/src/screens/shared/buyback_payment_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/auth_service.dart';
import 'package:ecocycle/src/services/smart_bin_road_distances.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/screens/customer/live_tracking_page.dart';
import 'package:ecocycle/src/services/pickup_tracking_store.dart';
import 'package:ecocycle/src/services/road_routing_service.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/account_avatar.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:ecocycle/src/theme/app_icons.dart';
import 'package:ecocycle/src/widgets/glass.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/appraisal_page_test.dart' as appraisal;
import '../../test/appraisal_photo_flow_test.dart' as photo;
import '../../test/buyback_accounts_test.dart' as pay;
import '../../test/collection_detail_layout_test.dart' as detail;
import '../../test/inspection_typography_test.dart' as inspection;
import '../../test/marketplace_page_test.dart' as market;
import '../../test/order_returns_test.dart' as returns;
import '../../test/support/fake_auth_service.dart';
import '../../test/support/notice_helpers.dart';
import '../../test/support/reward_fixtures.dart';
import '../../test/support/road_distance_fixtures.dart';
import '../../test/support/smart_bin_fixtures.dart';
import '../../test/support/voucher_fixtures.dart';
import 'preview_support.dart';
import 'screenshot_fixtures.dart' as fixtures;

/// A real road route and its map tiles, saved by `fetch_map_fixture.py` in the
/// external artifact folder. Without them the map keeps its grey placeholder.
class _MapFixture {
  _MapFixture._(this.route);

  static final instance = () {
    final file = File('${previewDirectory('map-fixture')}/route.json');
    if (!file.existsSync()) return _MapFixture._(null);
    final json = jsonDecode(file.readAsStringSync()) as Map;
    return _MapFixture._(
      RoadRoute(
        points: [
          for (final point in json['points'] as List)
            LatLng(
              ((point as List)[1] as num).toDouble(),
              (point[0] as num).toDouble(),
            ),
        ],
        distanceMeters: (json['distance'] as num).toDouble(),
        durationSeconds: (json['duration'] as num).toDouble(),
      ),
    );
  }();

  final RoadRoute? route;
  final tiles = _SavedTiles();

  LatLng get collector => route?.points.first ?? const LatLng(2.5149, 102.8158);
  LatLng get pickup => route?.points.last ?? const LatLng(2.5200, 102.8200);
}

class _SavedTiles extends TileProvider {
  static final _blank = MemoryImage(
    base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    ),
  );

  /// Every tile handed out, so a test can wait for them to decode.
  final used = <String, MemoryImage>{};

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    final path =
        '${previewDirectory('map-fixture')}/tiles/'
        '${coordinates.z}/${coordinates.x}/${coordinates.y}.png';
    return used.putIfAbsent(path, () {
      final file = File(path);
      return file.existsSync()
          ? MemoryImage(Uint8List.fromList(file.readAsBytesSync()))
          : _blank;
    });
  }
}

class _LiveTracking implements PickupTrackingStore {
  @override
  Stream<PickupTrackingDetails?> watchDetails(String bookingId) => Stream.value(
    PickupTrackingDetails(
      bookingId: bookingId,
      bookingStatus: 'en_route',
      pickupAddress: '18 Jalan Maju, Segamat, Johor',
      pickupDate: DateTime(2026, 11, 7),
      pickupTime: '09:00-11:00',
      pickupTaskId: 'task-1',
      collectorName: 'Collector B',
      vehicleNo: 'EC-22',
      pickupPoint: _MapFixture.instance.pickup,
    ),
  );
  @override
  Stream<PickupTrackingLocation?> watchLocation(String bookingId) =>
      Stream.value(
        PickupTrackingLocation(
          bookingId: bookingId,
          pickupTaskId: 'task-1',
          sharingActive: true,
          updatedAt: DateTime.now(),
          point: _MapFixture.instance.collector,
          accuracyMeters: 20,
        ),
      );
  @override
  Future<void> record(
    String pickupTaskId,
    List<PositionSample> samples,
  ) async {}
  @override
  Future<void> pause(String pickupTaskId) async {}
}

class _Routes implements RoadRoutingService {
  @override
  Future<RoadRoute?> route(LatLng origin, LatLng destination) async =>
      _MapFixture.instance.route ??
      RoadRoute(
        points: [
          origin,
          LatLng(origin.latitude + .001, destination.longitude - .001),
          destination,
        ],
        distanceMeters: 1200,
        durationSeconds: 240,
      );
  @override
  Future<RoadRoute?> directions(LatLng origin, LatLng destination) =>
      route(origin, destination);
}

final _boundary = GlobalKey();

/// Reproduce a particular phone: logical width and the system font scale.
final _phoneWidth =
    double.tryParse(Platform.environment['ECOCYCLE_UI_WIDTH'] ?? '') ?? 390;
final _textScale =
    double.tryParse(Platform.environment['ECOCYCLE_UI_SCALE'] ?? '') ?? 1;
final _out = Directory(
  previewDirectory(
    'ui-refresh-2026-11-30/'
    '${Platform.environment['ECOCYCLE_UI_REFRESH_SET'] ?? 'pages'}',
  ),
);

Future<void> _mount(
  WidgetTester t,
  Widget page,
  ThemeMode mode, {
  Size? size,
  bool scaffold = true,
  bool smartBin = false,
}) async {
  await t.pumpWidget(const SizedBox.shrink());
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = previewSize(size ?? Size(_phoneWidth, 1500));
  final appearance = AppearanceController(initialMode: mode);
  addTearDown(appearance.dispose);
  final auth = FakeAuthService();
  auth.profile = auth.makeProfile();
  final dark = mode == ThemeMode.dark;
  final pushed = scaffold && previewViewportHeight != null;
  await t.pumpWidget(
    RepaintBoundary(
      key: _boundary,
      child: AuthScope(
        service: auth,
        child: AppearanceScope(
          controller: appearance,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(_textScale)),
              child: child!,
            ),
            theme: smartBin
                ? (dark ? AppTheme.smartBinDark : AppTheme.smartBinLight)
                : (dark ? AppTheme.dark : AppTheme.light),
            home: scaffold
                ? (pushed ? const SizedBox.shrink() : Scaffold(body: page))
                : page,
          ),
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  if (pushed) await pushForReport(t, Scaffold(body: page));
  await t.runAsync(() async {
    final context = t.element(find.byType(MaterialApp));
    for (final asset in const [
      'assets/marketplace/phone_graphite.png',
      'assets/marketplace/phone_blue.png',
      'assets/marketplace/tablet_silver.png',
      'assets/marketplace/tablet_graphite.png',
    ]) {
      await precacheImage(AssetImage(asset), context);
    }
    for (final width in const [42, 44, 52]) {
      await precacheImage(
        ResizeImage(
          const AssetImage('assets/brand/ecocycle-mint.jpg'),
          width: width,
        ),
        context,
      );
    }
  });
  await t.pumpAndSettle();
}

Future<void> _snap(WidgetTester t, String name) =>
    captureScreenfuls(t, name, (name) => _shoot(t, name));

Future<void> _shoot(WidgetTester t, String name) async {
  await t.pumpAndSettle();
  final error = t.takeException();
  if (error != null) {
    // Keep capturing: a layout note on one page should not hide the rest.
    // ignore: avoid_print
    print('[$name] $error');
  }
  final boundary =
      _boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
  noteCrampedSpots(boundary, _out.path, name);
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: previewPixelRatio(1.5));
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await _out.create(recursive: true);
    await File(
      '${_out.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

/// The customer shell's frame around one tab, for tabs whose stores the shell
/// does not let a test replace (Book and Activity read Supabase by default).
Widget _underNav(Widget page, int selected) => Builder(
  builder: (context) => Theme(
    data: AppTheme.customer(Theme.of(context)),
    child: EcoBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBody: true,
        body: Builder(
          builder: (context) {
            final media = MediaQuery.of(context);
            final bottom = (media.padding.bottom - EcoPrimaryBottomNav.rise)
                .clamp(0.0, double.infinity);
            return MediaQuery(
              data: media.copyWith(
                padding: media.padding.copyWith(bottom: bottom),
              ),
              child: SafeArea(
                left: false,
                right: false,
                bottom: false,
                child: page,
              ),
            );
          },
        ),
        bottomNavigationBar: EcoPrimaryBottomNav(
          selectedIndex: selected,
          onSelected: (_) {},
          items: const [
            EcoNavItem(
              icon: AppIcons.home,
              activeIcon: AppIcons.homeSolid,
              label: 'Home',
            ),
            EcoNavItem(
              icon: AppIcons.store,
              activeIcon: AppIcons.storeSolid,
              label: 'Market',
            ),
            EcoNavItem(
              icon: AppIcons.calendar,
              activeIcon: AppIcons.calendarSolid,
              label: 'Book',
            ),
            EcoNavItem(
              icon: AppIcons.history,
              activeIcon: AppIcons.history,
              label: 'Activity',
            ),
            EcoNavItem(
              icon: AppIcons.user,
              activeIcon: AppIcons.userSolid,
              label: 'Me',
            ),
          ],
        ),
      ),
    ),
  ),
);

/// Scroll the visible tab so its content passes beneath the floating bar.
/// Holds a press on [target] and captures it, to check the shape of the press
/// highlight. The press is cancelled, not released, so nothing is activated.
Future<void> _snapPressed(WidgetTester t, Finder target, String name) async {
  final gesture = await t.startGesture(t.getCenter(target));
  await t.pump(const Duration(milliseconds: 400));
  await _shoot(t, name);
  await gesture.cancel();
  await t.pumpAndSettle();
}

/// Decodes the images now on the page, so a picked photo is in the capture.
Future<void> _decodeImages(WidgetTester t) async {
  final images = t.widgetList<Image>(find.byType(Image)).toList();
  final context = t.element(find.byType(MaterialApp));
  await t.runAsync(() async {
    for (final widget in images) {
      await precacheImage(widget.image, context);
    }
  });
  await t.pumpAndSettle();
}

Future<void> _snapScrolled(WidgetTester t, String name) async {
  await _snap(t, name);
  await t.dragFrom(Offset(_phoneWidth / 2, 420), const Offset(0, -330));
  await _snap(t, '$name-scrolled');
}

/// Tests draw shadows as flat blocks by default; screenshots need the real
/// blurred ones. The flag must be restored before the test body returns.
void _case(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      addTearDown(t.view.reset);
      debugDisableShadows = false;
      try {
        await body(t);
        // Map tiles reach for platform plugins that widget tests do not have.
        while (t.takeException() != null) {}
      } finally {
        debugDisableShadows = true;
      }
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadPreviewFonts();
    // The map's tile cache asks the platform for a folder; give it one.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final order = returns.order(
    status: 'shipped',
    courier: 'J&T Express',
    // The report set uses a tracking number that fits on one line.
    tracking: previewViewportHeight == null
        ? 'MY2026112600001234567'
        : '630012345678',
  );
  final demo = market.FakeMarketplaceStore(
    listings: MarketplaceDemoData.products,
  );
  final pages = <String, Widget Function()>{
    'confirmation': () => detail.detailPage('confirmation'),
    'activity': () => detail.detailPage('activity'),
    'tracking': () => detail.detailPage('tracking'),
    'appraisal': () => AppraisalPage(store: appraisal.FakeAppraisalStore()),
    'tracking-live': () => LiveTrackingPage(
      bookingId: 'booking-1',
      store: _LiveTracking(),
      routingService: _Routes(),
      tileProvider: _MapFixture.instance.tiles,
    ),
    'booking': () => BookingPage(
      active: true,
      onBooked: (_) {},
      onOpenProfile: () {},
      requestedQuote: fixtures.quote,
      requestVersion: 1,
      accountStore: fixtures.ShotAccountStore(),
      appraisalStore: fixtures.ShotAppraisalStore(),
      bookingStore: fixtures.ShotBookingStore(),
    ),
    'market': () => MarketplacePage(store: demo),
    'product': () => MarketplacePage(
      store: demo,
      requestedProductId: MarketplaceDemoData.products.first.productId,
      requestVersion: 1,
    ),
    'orders': () =>
        MyOrdersPage(store: market.FakeMarketplaceStore(orders: [order])),
    'order-detail': () =>
        OrderDetailPage(order: order, store: returns.ReturnStore(order)),
    'profile': () => ProfilePage(
      subsystem: Subsystem.homeCollection,
      store: fixtures.ShotAccountStore(),
    ),
    'notifications': () =>
        NotificationCenterPage(store: fixtures.ShotNotificationStore([])),
    'payout': () => BuybackPaymentPage(
      bookingId: pay.qaBooking,
      store: pay.MemoryPayoutStore()..paid(),
    ),
    'review': () => CollectionReviewPage(
      bookingId: 'typography-review',
      store: inspection.TypographyReviewStore(),
    ),
  };

  // Pages for the report set: light only, each a state the list above lacks.
  _case('notification centre with messages', (t) async {
    AppNotification notice(
      String id,
      String event,
      String title,
      String body,
      int minutesAgo, {
      String category = 'collection',
      bool read = false,
    }) => AppNotification(
      id: id,
      category: category,
      eventKey: event,
      title: title,
      body: body,
      createdAt: DateTime.now().subtract(Duration(minutes: minutesAgo)),
      readAt: read ? DateTime.now() : null,
    );
    await _mount(
      t,
      NotificationCenterPage(
        store: fixtures.ShotNotificationStore([
          notice(
            'n1',
            'collector_en_route',
            'Your collector is on the way',
            'Collector B is heading to 18 Jalan Maju. Open live tracking to follow the route.',
            4,
          ),
          notice(
            'n2',
            'booking_confirmed',
            'Your pickup is confirmed',
            'Your home collection is booked for 7 Nov, 09:00-11:00.',
            95,
          ),
          notice(
            'n3',
            'order_shipped',
            'Your order has been shipped',
            'J&T Express is delivering your Apple iPhone 13 128GB.',
            60 * 26,
            category: 'marketplace',
            read: true,
          ),
          notice(
            'n4',
            'payout_paid',
            'Buyback payment sent',
            'RM 1,317.00 was paid to your bank account for your collected device.',
            60 * 50,
            read: true,
          ),
        ]),
      ),
      ThemeMode.light,
    );
    await _snap(t, 'light-notifications-filled');
  });

  for (final prediction in ['cracked', 'scratches']) {
    _case('photo check $prediction', (t) async {
      final jpeg = photo.testPhoneJpeg(cracked: prediction == 'cracked');
      await _mount(
        t,
        AppraisalPage(
          store: photo.PhotoFlowStore(),
          photoAnalyzer: photo.TestOnlyPhotoAnalyzer(prediction: prediction),
          choosePhoto: () async => jpeg,
          onContinue: (_) {},
        ),
        ThemeMode.light,
      );
      await appraisal.selectDevice(t);
      await appraisal.answerAll(t);
      await appraisal.tapAfterScroll(t, find.text('Add photo'));
      await photo.checkPhoto(t);
      await photo.rewindQuestionnaire(t);
      await appraisal.tapAfterScroll(t, photo.screenChip('Cracked'));
      await t.scrollUntilVisible(
        find.text('Your answer: Cracked'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await _decodeImages(t);
      await _shoot(t, 'light-photo-$prediction-result');
      if (prediction != 'scratches') return;
      await appraisal.tapSubmit(t);
      await _shoot(t, 'light-photo-grade-choice');
    });
  }

  _case('cart and order review', (t) async {
    await _mount(t, MarketplacePage(store: demo), ThemeMode.light);
    final id = MarketplaceDemoData.products.first.productId;
    await market.tapVisible(t, find.byKey(Key('market-product-$id')));
    await market.tapVisible(t, find.byKey(const Key('market-add-cart')));
    await _shoot(t, 'light-cart-added');
    await dismissNotice(t);
    await t.scrollUntilVisible(
      find.byTooltip('Open cart').hitTestable(),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tapAfterNotice(t, find.byTooltip('Open cart'));
    await _snap(t, 'light-cart');
    await market.tapVisible(t, find.byKey(const Key('market-checkout')));
    await t.drag(find.byType(Scrollable).first, const Offset(0, 3000));
    await _snap(t, 'light-order-review');
  });

  for (final mode in [ThemeMode.light, ThemeMode.dark]) {
    for (final entry in pages.entries) {
      _case('${entry.key} ${mode.name}', (t) async {
        await _mount(t, entry.value(), mode);
        if (entry.key == 'tracking-live') {
          // Saved map tiles decode on the engine's own clock.
          await t.runAsync(() async {
            final context = t.element(find.byType(MaterialApp));
            for (final tile in _MapFixture.instance.tiles.used.values) {
              await precacheImage(tile, context);
            }
          });
        }
        await _snap(t, '${mode.name}-${entry.key}');
      });
    }

    _case('smart bin shell ${mode.name}', (t) async {
      final account = fixtures.ShotAccountStore(points: 137);
      final rewards = MemoryRewardStore()
        ..userId = 'user-1'
        ..account = RewardAccount.fromMap({
          ...walletRow(points: account.points),
          'display_name': 'Alice',
          'lifetime_earned_points': 436,
          // One purchase still inside its return window and one on hold.
          'pending_purchases': [
            {
              'order_id': '7c1d2a44-1b0e-4c1f-9a51-2f6f0b7f8e21',
              'points': 120,
              'eligible_at': '2026-12-09T10:00:00+08:00',
              'held': false,
            },
            {
              'order_id': 'a90b0c8b-0c9a-474a-8f3e-5d2c1b7a6e10',
              'points': 79,
              'held': true,
            },
          ],
        });
      if (previewViewportHeight != null) {
        // The report set shows a wallet with some history.
        rewards.transactions = [
          for (final (i, day) in const ['04', '02', '01'].indexed)
            RewardTransaction.fromMap({
              ...transactionRow(3 - i),
              'points': const [15, 10, 12][i],
              'balance_after': const [137, 122, 112][i],
              'created_at': '2026-12-${day}T03:20:00Z',
            }),
        ];
      }
      final disposals = MemoryDisposalStore(DateTime.now())..userId = 'user-1';
      addTearDown(rewards.close);
      addTearDown(disposals.close);
      await _mount(
        t,
        CustomerShell(
          subsystem: Subsystem.smartBin,
          accountStore: account,
          disposalStore: disposals,
          rewardStore: rewards,
          marketplaceStore: market.FakeMarketplaceStore(),
          notificationStore: fixtures.ShotNotificationStore([]),
          roadDistances: SmartBinRoadDistances(source: FixtureRoadDistances()),
        ),
        mode,
        size: Size(_phoneWidth, 844),
        scaffold: false,
        smartBin: true,
      );
      await _snap(t, '${mode.name}-bin-home');
      await t.drag(find.byType(Scrollable).first, const Offset(0, -520));
      await _snap(t, '${mode.name}-bin-home-scrolled');
      await t.tap(find.text('Bins').last);
      await _snapScrolled(t, '${mode.name}-bin-map');
      await t.tap(find.byKey(const Key('primary-dispose-nav')));
      await _snapScrolled(t, '${mode.name}-bin-dispose');
      await t.tap(find.text('Rewards').last);
      await _snapScrolled(t, '${mode.name}-bin-rewards');
      await t.drag(find.byType(Scrollable).first, const Offset(0, 330));
      await t.pumpAndSettle();
      await t.tap(find.textContaining('pending points'));
      await _snap(t, '${mode.name}-bin-rewards-pending');
      await _snapPressed(
        t,
        find.textContaining('pending points'),
        '${mode.name}-press-pending-header',
      );
      await _snapPressed(
        t,
        find.textContaining('79 points'),
        '${mode.name}-press-pending-row',
      );
      await t.tap(find.text('Me').last);
      await _snapScrolled(t, '${mode.name}-bin-profile');

      await _mount(
        t,
        RedeemRewardsPage(
          rewards: rewards,
          vouchers: MemoryVoucherStore(rewards),
        ),
        mode,
        size: Size(_phoneWidth, 1100),
        smartBin: true,
      );
      await _snap(t, '${mode.name}-bin-redeem');
      await t.pumpWidget(const SizedBox());
      await t.pump();
    });

    _case('questionnaire ${mode.name}', (t) async {
      await _mount(
        t,
        AppraisalPage(store: appraisal.FakeAppraisalStore()),
        mode,
        size: Size(_phoneWidth, 2600),
      );
      await appraisal.selectDevice(t);
      await _snap(t, '${mode.name}-questionnaire');
      await appraisal.answerAll(t);
      await _snap(t, '${mode.name}-questionnaire-answered');
    });

    _case('estimate ${mode.name}', (t) async {
      await _mount(
        t,
        AppraisalPage(store: appraisal.FakeAppraisalStore()),
        mode,
        size: Size(_phoneWidth, 1500),
      );
      await appraisal.selectDevice(t);
      await appraisal.answerAll(t);
      await appraisal.tapSubmit(t);
      await _snap(t, '${mode.name}-estimate');
    });

    _case('dialogs ${mode.name}', (t) async {
      await _mount(
        t,
        ProfilePage(
          subsystem: Subsystem.homeCollection,
          store: fixtures.ShotAccountStore(),
        ),
        mode,
        size: Size(_phoneWidth, 844),
      );
      await t.tap(find.byType(AccountAvatar).first);
      await _snap(t, '${mode.name}-sheet-photo');
      await t.tapAt(const Offset(195, 80));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(
        find.text('Log out'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.text('Log out'));
      await t.pumpAndSettle();
      await _snapPressed(
        t,
        find.text('Log out'),
        '${mode.name}-press-logout-row',
      );
      await t.tap(find.text('Log out'));
      await _snap(t, '${mode.name}-dialog-confirm');
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      AppNotice.show(
        t.element(find.byType(ProfilePage)),
        'Your pickup is booked for 7 Nov, 09:00 - 11:00.',
        kind: NoticeKind.success,
      );
      await _snap(t, '${mode.name}-dialog-notice');
      await t.tap(find.text('Got it'));
      await t.pumpAndSettle();
    });

    _case('collection shell tabs ${mode.name}', (t) async {
      await _mount(
        t,
        CustomerShell(
          subsystem: Subsystem.homeCollection,
          accountStore: fixtures.ShotAccountStore(),
          marketplaceStore: demo,
          notificationStore: fixtures.ShotNotificationStore([]),
        ),
        mode,
        size: Size(_phoneWidth, 844),
        scaffold: false,
      );
      await t.tap(find.text('Market'));
      await _snapScrolled(t, '${mode.name}-shell-market');
      await t.tap(find.text('Me').last);
      await _snapScrolled(t, '${mode.name}-shell-profile');

      // Book and Activity, each inside the same frame the shell gives a tab.
      await _mount(
        t,
        _underNav(pages['booking']!(), 2),
        mode,
        size: Size(_phoneWidth, 844),
        scaffold: false,
      );
      await _snapScrolled(t, '${mode.name}-shell-book');
      await _mount(
        t,
        _underNav(pages['activity']!(), 3),
        mode,
        size: Size(_phoneWidth, 844),
        scaffold: false,
      );
      await _snapScrolled(t, '${mode.name}-shell-activity');
      await t.dragFrom(Offset(_phoneWidth / 2, 420), const Offset(0, -3000));
      await _snap(t, '${mode.name}-shell-activity-end');
    });
  }
}
