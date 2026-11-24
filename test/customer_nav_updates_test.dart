import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/services/customer_nav_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'marketplace_page_test.dart' show products;

AppNotification alert(
  String id,
  String category, {
  String owner = 'a',
  String? relatedType,
  String subsystem = 'general',
}) => AppNotification(
  id: id,
  category: category,
  eventKey: id,
  title: 'Updated',
  body: '',
  createdAt: DateTime.utc(2026, 11, 24),
  recipientId: owner,
  relatedType: relatedType,
  subsystem: subsystem,
);

SmartBinRecord bin(String id, {int level = 20, String state = 'normal'}) =>
    SmartBinRecord(
      id: id,
      binCode: id,
      name: id,
      locationName: 'Segamat',
      latitude: 2.5,
      longitude: 102.8,
      fillLevel: level,
      status: state,
      sensorBattery: 92,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'visits acknowledge only that tab and persist per account and subsystem',
    () async {
      final feed = CustomerNavUpdates(Subsystem.homeCollection);
      await feed.bind('a');
      final rows = [
        alert('order', 'market'),
        alert('pickup', 'collection'),
        alert('points', 'reward'),
      ];
      feed.notifications(rows);
      expect(feed.value, {1, 3, 4});
      feed.visit(1);
      feed.visit(0);
      feed.notifications(rows);
      expect(feed.value, {3, 4});
      feed.dispose();
      final reopened = CustomerNavUpdates(Subsystem.homeCollection);
      await reopened.bind('a');
      reopened.notifications(rows);
      expect(reopened.value, {3, 4});
      reopened.notifications([...rows, alert('shipped', 'market')]);
      expect(reopened.value, {1, 3, 4});
      await reopened.bind('b');
      reopened.notifications(rows);
      expect(reopened.value, isEmpty);
      reopened.notifications([alert('order', 'market', owner: 'b')]);
      expect(reopened.value, {1});
      reopened.dispose();
      final smart = CustomerNavUpdates(Subsystem.smartBin);
      await smart.bind('a');
      smart.notifications(rows);
      expect(smart.value, {3, 4});
      smart.dispose();
    },
  );

  test(
    'directory starts quiet and flags new listings or bin changes, excludes heartbeat and center',
    () async {
      final market = CustomerNavUpdates(Subsystem.homeCollection);
      await market.bind('a');
      market.products([products.first]);
      expect(market.value, isEmpty);
      market.products(products);
      expect(market.value, {1});
      market.visit(1);
      market.visit(2);
      market.products(products);
      expect(market.value, isEmpty);
      market.dispose();
      final bins = CustomerNavUpdates(Subsystem.smartBin);
      await bins.bind('a');
      bins.bins([bin('1')]);
      bins.bins([bin('1', level: 25)]);
      expect(bins.value, isEmpty);
      bins.bins([bin('1'), bin('2')]);
      expect(bins.value, {1});
      bins.visit(1);
      bins.visit(2);
      bins.bins([bin('1', state: 'full'), bin('2')]);
      expect(bins.value, {1});
      bins.notifications([
        alert('qr', 'smart_bin', relatedType: 'qr_session'),
        alert('reward', 'reward'),
      ]);
      expect(bins.value, {0, 1, 3});
      bins.dispose();
    },
  );

  test(
    'a visit made during preference loading survives replay of the same notification',
    () async {
      final feed = CustomerNavUpdates(Subsystem.homeCollection);
      final loading = feed.bind('a');
      final rows = [alert('x', 'market')];
      feed.notifications(rows);
      feed.visit(1);
      feed.visit(3);
      await loading;
      feed.notifications(rows);
      expect(feed.value, isEmpty);
      feed.notifications([...rows, alert('y', 'market')]);
      expect(feed.value, {1});
      feed.dispose();
    },
  );
}
