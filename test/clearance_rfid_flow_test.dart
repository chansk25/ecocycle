import 'dart:typed_data';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/home_collection_data.dart';
import 'package:ecocycle/src/screens/shared/bin_clearance_page.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

class _Clearances extends Fake implements ClearanceStore {
  bool offline = false, loseCloseReply = false;
  String status = 'arrived';
  String code = 'SB-002';
  bool? anytime;
  DateTime shiftDay = kualaLumpurToday();
  var state = const ClearanceDoorState(true, 'awaiting_card', null);
  final closeKeys = <String>[];
  final uploads = <String>[];
  final progress = <String>[];
  final bindingWrites = <String?>[];
  String? lastFour;

  @override
  Future<List<BinClearance>> list(String? bin) async => [
    BinClearance({
      'task_id': 'task',
      'bin_code': code,
      if (anytime != null) 'clearance_anytime': anytime,
      'location_name': 'Campus',
      'address': 'Main Road',
      'fill_level': 93,
      'status': status,
      'work_date': scheduleDate(shiftDay),
      'revision': 1,
      'collector_id': 'staff',
      if (status == 'completed') 'verified_fill': 12,
    }),
  ];
  @override
  Future<void> advance(
    BinClearance task,
    String action, {
    String? photo,
  }) async {
    progress.add(action);
    status = switch ((status, action)) {
      ('assigned', 'start') => 'en_route',
      ('en_route', 'arrive') => 'arrived',
      _ => throw StateError('Unexpected transition'),
    };
  }

  @override
  Future<ClearanceDoorState> doorState(String task) async {
    if (offline) throw StateError('Station status unavailable.');
    return state;
  }

  @override
  Future<String> upload(
    String id,
    Uint8List bytes,
    String extension, {
    String? photoId,
  }) async {
    expect(id, 'task');
    expect(extension, 'jpg');
    expect(photoId, isNotEmpty);
    expect(bytes.take(2), [255, 216]);
    final path = '$id/$photoId.jpg';
    uploads.add(path);
    return path;
  }

  @override
  Future<ClearanceDoorState> saveDoorPhoto(String task, String path) async {
    expect(uploads, contains(path));
    return state = ClearanceDoorState(true, 'door_open', path);
  }

  @override
  Future<ClearanceDoorState> closeDoor(
    String task,
    String requestId,
    String path,
  ) async {
    expect(path, state.proofPath);
    closeKeys.add(requestId);
    if (loseCloseReply) throw StateError('Response lost.');
    return state = ClearanceDoorState(true, 'close_requested', path);
  }

  @override
  Future<List<CollectorAccount>> collectors() async => [
    const CollectorAccount(
      collectorId: 'staff',
      userId: 'account',
      name: 'Eve',
      availabilityStatus: 'available',
    ),
  ];
  @override
  Future<String?> badge(String collectorId) async => lastFour;
  @override
  Future<String?> setBadge(String collectorId, String? uid) async {
    expect(collectorId, 'staff');
    bindingWrites.add(uid);
    return lastFour = uid?.substring(uid.length - 4);
  }
}

void main() {
  late _Clearances store;
  late List<ImageSource> picks;
  setUp(() {
    store = _Clearances();
    picks = [];
  });
  Future<void> open(
    WidgetTester t, {
    bool admin = false,
    String? taskId,
    Size viewport = const Size(480, 1200),
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = viewport;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: BinClearancePage(
          admin: admin,
          store: store,
          taskId: taskId,
          pickPhoto: (source) async {
            picks.add(source);
            return XFile.fromData(
              img.encodeJpg(img.Image(width: 16, height: 16)),
              name: 'camera.jpg',
              mimeType: 'image/jpeg',
            );
          },
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets(
    'collector must start the assigned clearance before marking arrival and tapping the card',
    (t) async {
      store.status = 'assigned';
      await open(t);
      expect(find.text('Open map'), findsOneWidget);
      expect(find.text('Mark arrival'), findsNothing);
      expect(find.textContaining('Tap your linked RFID card'), findsNothing);
      await t.tap(find.text('Start clearance'));
      await t.pumpAndSettle();
      expect(find.text('Start clearance'), findsNothing);
      expect(find.text('Mark arrival'), findsOneWidget);
      expect(find.textContaining('Tap your linked RFID card'), findsNothing);
      await t.tap(find.text('Mark arrival'));
      await t.pumpAndSettle();
      expect(find.text('Mark arrival'), findsNothing);
      expect(find.textContaining('Tap your linked RFID card'), findsOneWidget);
      expect(store.progress, ['start', 'arrive']);
    },
  );

  for (final offset in [-2, 2]) {
    testWidgets(
      'demo can start ${offset.abs()} days ${offset < 0 ? "after" : "before"} its shift',
      (t) async {
        store
          ..status = 'assigned'
          ..code = 'SB-ABC-003'
          ..anytime = true
          ..shiftDay = kualaLumpurToday().add(Duration(days: offset));
        await open(t);
        expect(find.textContaining('at any time'), findsOneWidget);
        expect(find.text('Start on your scheduled day.'), findsNothing);
        await t.tap(find.text('Start clearance'));
        await t.pumpAndSettle();
        expect(store.progress, ['start']);
        expect(find.text('Mark arrival'), findsOneWidget);
      },
    );
  }

  for (final flag in [false, null]) {
    testWidgets(
      'future shift stays disabled for a normal or legacy task ($flag)',
      (t) async {
        store
          ..status = 'assigned'
          ..anytime = flag
          ..shiftDay = kualaLumpurToday().add(const Duration(days: 2));
        await open(t);
        final start = t.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Start clearance'),
        );
        expect(start.onPressed, isNull);
        expect(find.text('Start on your scheduled day.'), findsOneWidget);
        expect(store.progress, isEmpty);
      },
    );
  }

  testWidgets(
    'arrival needs an RFID open receipt, a saved phone-camera photo, and an explicit close',
    (t) async {
      const phone = Size(390, 844);
      Finder button(String label) => find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
          (widget) => widget is ButtonStyleButton,
        ),
      );
      double gap(Finder top, Finder bottom) =>
          t.getRect(bottom).top - t.getRect(top).bottom;
      await open(t, taskId: 'task', viewport: phone);
      expect(
        find.textContaining('Tap your linked RFID card on SB-002'),
        findsOneWidget,
      );
      expect(find.text('Add empty bin photo'), findsNothing);
      expect(find.text('Take collection photo'), findsNothing);
      expect(find.text('Close door'), findsNothing);
      store.state = const ClearanceDoorState(true, 'opening', null);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(find.text('Take collection photo'), findsNothing);
      store.state = const ClearanceDoorState(true, 'door_open', null);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      final instructions = find.textContaining(
        'The bin acknowledged the open command.',
      );
      expect(
        gap(instructions, button('Take collection photo')),
        greaterThanOrEqualTo(12),
      );
      await t.ensureVisible(button('Take collection photo'));
      await t.tap(find.text('Take collection photo'));
      await t.pumpAndSettle();
      expect(picks, [ImageSource.camera]);
      expect(find.text('Choose a photo'), findsNothing);
      expect(find.text('Close door'), findsNothing);
      final preview = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.semanticLabel == 'Collection photo preview',
      );
      expect(gap(instructions, preview), greaterThanOrEqualTo(16));
      expect(gap(preview, button('Retake photo')), greaterThanOrEqualTo(16));
      expect(
        gap(button('Retake photo'), button('Save collection photo')),
        greaterThanOrEqualTo(12),
      );
      await t.ensureVisible(button('Save collection photo'));
      await t.tap(find.text('Save collection photo'));
      await t.pumpAndSettle();
      expect(
        gap(
          find.textContaining('Collection photo saved.'),
          button('Close door'),
        ),
        greaterThanOrEqualTo(12),
      );
      expect(store.uploads, hasLength(1));
      expect(store.closeKeys, isEmpty);
      await t.pumpWidget(const SizedBox());
      await open(t, taskId: 'task', viewport: phone);
      expect(find.text('Close door'), findsOneWidget);
      await t.ensureVisible(button('Close door'));
      store.loseCloseReply = true;
      await t.tap(find.text('Close door'));
      await t.pumpAndSettle();
      store.loseCloseReply = false;
      await t.tap(find.text('Close door'));
      await t.pumpAndSettle();
      expect(store.closeKeys, hasLength(2));
      expect(store.closeKeys.toSet(), hasLength(1));
      expect(find.text('Close door'), findsNothing);
      store.state = ClearanceDoorState(
        true,
        'door_closed',
        store.state.proofPath,
      );
      store.status = 'awaiting_reading';
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      expect(
        find.textContaining('Waiting for a device reading'),
        findsOneWidget,
      );
      store.status = 'completed';
      await t.pump(const Duration(seconds: 8));
      await t.pumpAndSettle();
      expect(find.textContaining('Sensor confirmed 12%'), findsOneWidget);
    },
  );

  testWidgets(
    'a lost open receipt requires a check at the bin; a failed close can be retried',
    (t) async {
      store.state = const ClearanceDoorState(true, 'open_unconfirmed', null);
      await open(t);
      expect(find.text('Take collection photo'), findsNothing);
      await t.tap(find.text('I checked the door is open'));
      await t.pumpAndSettle();
      expect(find.text('Take collection photo'), findsOneWidget);
      store.state = const ClearanceDoorState(
        true,
        'door_open',
        'task/proof.jpg',
      );
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      await t.tap(find.text('Close door'));
      await t.pumpAndSettle();
      store.state = const ClearanceDoorState(
        true,
        'close_failed',
        'task/proof.jpg',
      );
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
      await t.tap(find.text('Retry close door'));
      await t.pumpAndSettle();
      expect(store.closeKeys.toSet(), hasLength(2));
    },
  );

  testWidgets(
    'door errors never unlock legacy reporting; explicit unmanaged tasks retain it',
    (t) async {
      store.offline = true;
      await open(t);
      expect(find.text('Refresh door status'), findsOneWidget);
      expect(find.text('Add empty bin photo'), findsNothing);
      expect(find.text('Close door'), findsNothing);
      store.offline = false;
      store.state = const ClearanceDoorState(false, 'awaiting_card', null);
      await t.tap(find.text('Refresh door status'));
      await t.pumpAndSettle();
      expect(find.text('Add empty bin photo'), findsOneWidget);
      expect(find.text('Submit emptying report'), findsOneWidget);
      expect(find.text('Collector RFID cards'), findsNothing);
    },
  );

  testWidgets(
    'admin can bind a valid UID, see the masked suffix and revoke it',
    (t) async {
      await open(t, admin: true);
      await t.tap(find.text('Collector RFID cards'));
      await t.pumpAndSettle();
      await t.tap(find.byType(DropdownButtonFormField<CollectorAccount>));
      await t.pumpAndSettle();
      await t.tap(find.text('Eve').last);
      await t.pumpAndSettle();
      expect(find.text('No card linked'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'not-a-card');
      await t.tap(find.text('Link card'));
      await t.pumpAndSettle();
      expect(store.bindingWrites, isEmpty);
      await t.enterText(find.byType(TextField), 'ab cd:80-45');
      await t.tap(find.text('Link card'));
      await t.pumpAndSettle();
      expect(store.bindingWrites, ['ABCD8045']);
      expect(find.text('Linked card ending in 8045'), findsOneWidget);
      expect(find.text('ABCD8045'), findsNothing);
      await t.tap(find.text('Remove linked card'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(store.bindingWrites, hasLength(1));
      await t.tap(find.text('Remove linked card'));
      await t.pumpAndSettle();
      await t.tap(find.text('Remove card'));
      await t.pumpAndSettle();
      expect(store.bindingWrites, ['ABCD8045', null]);
      expect(find.text('No card linked'), findsOneWidget);
    },
  );
}
