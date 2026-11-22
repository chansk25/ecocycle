import 'dart:io';
import 'dart:ui' as ui;
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/collector_schedule.dart';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/shared/bin_clearance_page.dart';
import 'package:ecocycle/src/screens/shared/notification_center.dart';
import 'package:ecocycle/src/services/bin_clearance_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import '../../test/support/notification_fixtures.dart';
import 'package:ecocycle/src/screens/shared/collector_timetable_page.dart';
import 'package:ecocycle/src/screens/admin/admin_smart_bins_page.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import '../../test/support/smart_bin_fixtures.dart' show binRow;
import '../../test/support/smart_bin_admin_fixtures.dart';
import '../../test/support/schedule_fixture.dart';
import 'preview_support.dart';

class _Store extends Fake implements ClearanceStore {
  final row = <String, dynamic>{
    'task_id': 'fixture',
    'revision': 0,
    'bin_code': 'BKT-SPT-002',
    'location_name': 'Bukit Siput',
    'address': 'Bukit Siput, Segamat, Johor',
    'latitude': 2.51,
    'longitude': 102.82,
    'fill_level': 95,
    'status': 'queued',
    'bin_status': 'full',
  };
  @override
  Future<List<BinClearance>> list(String? bin) async => [
    BinClearance(Map.of(row)),
  ];
  @override
  Future<List<ClearanceRow>> options(String id, DateTime day) async => [
    {
      'schedule_id': 'slot',
      'time_slot': '14:00-16:00',
      'collector_name': 'Aina',
      'area_name': 'Segamat',
      'vehicle_no': 'JQA 1024',
    },
  ];
  @override
  Future<List<ClearanceRow>> anytimeOptions(String id) =>
      options(id, kualaLumpurToday());
  @override
  Future<ClearanceDoorState> doorState(String task) async =>
      const ClearanceDoorState(false, 'not_required', null);
  @override
  Future<void> assign(BinClearance t, String? shift) async {
    row.addAll({
      'schedule_id': shift,
      'status': 'assigned',
      'work_date': scheduleDate(kualaLumpurToday()),
      'collector_name': 'Aina',
      'time_slot': '14:00-16:00',
      'revision': t.revision + 1,
    });
  }

  @override
  Future<void> advance(BinClearance t, String action, {String? photo}) async {
    row['status'] = {
      'start': 'en_route',
      'arrive': 'arrived',
      'report': 'awaiting_reading',
    }[action];
    row['revision'] = t.revision + 1;
    if (photo != null) row['proof_path'] = photo;
  }

  @override
  Future<String> upload(
    String id,
    Uint8List bytes,
    String extension, {
    String? photoId,
  }) async => '$id/qa.$extension';
  @override
  Future<String> proofUrl(String path) => throw UnimplementedError();
}

class _PreviewSchedule extends MemoryScheduleStore {
  @override
  Future<CollectorTimetable> load(
    DateTime from,
    DateTime to, {
    String? collectorId,
  }) async {
    final day = scheduleDate(kualaLumpurToday());
    return CollectorTimetable.fromMap({
      'today': day,
      'collectors': [people.first],
      'entries': rows
          .where((r) => r['collector_id'] == scheduleCollectorId)
          .toList(),
      'area_capacity': [
        for (final slot in scheduleSlots)
          {
            'work_date': day,
            'time_slot': slot,
            'area_name': 'Segamat',
            'capacity': slot == '14:00-16:00' ? 0 : 1,
            'booked': slot == scheduleSlots.first ? 1 : 0,
            'bin_jobs': slot == '14:00-16:00' ? 1 : 0,
          },
      ],
    });
  }
}

void main() {
  testWidgets('Staff clearance flow and screenshots', (t) async {
    await t.runAsync(loadPreviewFonts);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final dir = Directory(
      previewDirectory('bin-dispatch-2026-11-18/screenshots'),
    );
    final boundary = GlobalKey();
    final store = _Store();
    final sample = img.Image(width: 480, height: 200);
    img.fill(sample, color: img.ColorRgb8(225, 237, 233));
    img.drawString(
      sample,
      'QA PHOTO FIXTURE',
      font: img.arial24,
      x: 106,
      y: 76,
      color: img.ColorRgb8(34, 63, 54),
    );
    final bytes = img.encodePng(sample);
    Future<void> screen(Widget page, bool admin) async {
      await t.pumpWidget(const SizedBox());
      t.view.physicalSize = admin
          ? const Size(1040, 650)
          : const Size(390, 770);
      await t.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: admin ? AppTheme.dark : AppTheme.light,
            home: page,
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> shot(String name) async {
      await t.pumpAndSettle();
      expect(t.takeException(), isNull, reason: name);
      final r =
          boundary.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await t.runAsync(() async {
        final im = await r.toImage(pixelRatio: 1.4);
        try {
          final data = await im.toByteData(format: ui.ImageByteFormat.png);
          await dir.create(recursive: true);
          await File(
            '${dir.path}/$name.png',
          ).writeAsBytes(data!.buffer.asUint8List());
        } finally {
          im.dispose();
        }
      });
    }

    Future<void> tap(String label) async {
      final f = find.text(label).last;
      await t.ensureVisible(f);
      await t.pumpAndSettle();
      await t.tap(f);
      await t.pumpAndSettle();
    }

    final notices = NotificationFixture()
      ..rows = [
        AppNotification(
          id: 'example',
          category: 'smart_bin',
          eventKey: 'sb_bin_full',
          title: 'Smart Bin full',
          body: 'Bukit Siput (BKT-SPT-002) has a fill level of 95%.',
          createdAt: DateTime.now(),
          relatedType: 'smart_bin',
          relatedCode: 'BKT-SPT-002',
          subsystem: 'smart_bin',
        ),
      ];
    await screen(
      NotificationCenterPage(store: notices, role: LoginRole.admin),
      true,
    );
    expect(find.text('Smart Bin full'), findsOneWidget);
    await shot('01-admin-full-alert');
    final bins = MemorySmartBinAdminStore()
      ..rowsOverride = [
        DisposalBin.fromMap({
          ...binRow(DateTime.now()),
          'location_name': 'Bukit Siput',
          'bin_code': 'BKT-SPT-002',
          'address': 'Bukit Siput, Segamat, Johor',
          'status': 'full',
          'fill_level': 95,
        }),
      ];
    await screen(
      Scaffold(
        body: AdminSmartBinsPage(store: bins, initialSearch: 'BKT-SPT-002'),
      ),
      true,
    );
    expect(find.text('Smart Bin clearances'), findsOneWidget);
    await shot('01b-admin-bin-directory');
    await screen(BinClearancePage(admin: true, store: store), true);
    await shot('02-admin-dispatch');
    await tap('Assign collector');
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Confirm assignment'),
          )
          .onPressed,
      isNull,
    );
    await tap('14:00-16:00  ·  Aina');
    await shot('03-admin-choose-shift');
    await tap('Confirm assignment');
    expect(find.text('Assigned'), findsOneWidget);
    await shot('04-admin-assigned');
    final schedules = _PreviewSchedule();
    schedules.people.first.addAll({
      'name': 'Aina',
      'full_name': 'Aina',
      'assigned_area': 'Segamat',
      'vehicle_no': 'JQA 1024',
    });
    final day = scheduleDate(kualaLumpurToday());
    schedules.rows.removeWhere(
      (row) => row['work_date'] != scheduleDate(scheduleDay),
    );
    for (final row in schedules.rows) {
      row['work_date'] = day;
      row['area_name'] = 'Segamat';
      if (row['collector_id'] == scheduleCollectorId &&
          row['time_slot'] == '14:00-16:00') {
        row.addAll({
          'bin_code': 'BKT-SPT-002',
          'bin_task_id': 'fixture',
          'schedule_status': 'working',
        });
      }
    }
    await screen(
      Scaffold(
        body: CollectorTimetablePage(
          admin: true,
          store: schedules,
          initialCollectorId: scheduleCollectorId,
          initialDate: kualaLumpurToday(),
        ),
      ),
      true,
    );
    final binSlot = find.textContaining('Bin clearance · BKT-SPT-002');
    await t.ensureVisible(binSlot.first);
    await shot('04b-shared-timetable');
    await screen(
      BinClearancePage(
        admin: false,
        store: store,
        pickPhoto: (_) async => XFile.fromData(
          bytes,
          name: 'qa.png',
          mimeType: 'image/png',
          length: bytes.length,
        ),
      ),
      false,
    );
    await shot('05-collector-shift');
    await tap('Start clearance');
    await shot('06-collector-on-the-way');
    await tap('Mark arrival');
    expect(
      t
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Submit emptying report'),
          )
          .onPressed,
      isNull,
    );
    await shot('07-collector-arrived');
    await tap('Add empty bin photo');
    await shot('08-collector-photo-source');
    await tap('Choose a photo');
    await t.runAsync(
      () => precacheImage(
        MemoryImage(bytes),
        t.element(find.byType(BinClearancePage)),
      ),
    );
    await t.pump();
    await shot('09-collector-proof');
    await tap('Submit emptying report');
    expect(find.text('Awaiting sensor'), findsOneWidget);
    await shot('10-collector-reported');
    await screen(BinClearancePage(admin: true, store: store), true);
    await shot('11-admin-awaiting-sensor');
    store.row.addAll({
      'status': 'completed',
      'verified_fill': 12,
      'fill_level': 12,
    });
    await t.tap(find.byTooltip('Refresh clearances'));
    await t.pumpAndSettle();
    await tap('History');
    expect(find.text('Verified emptying'), findsOneWidget);
    await shot('12-admin-verified');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(notices.close);
  });
  test('customer dates follow Malaysia calendar bounds', () {
    final window = CustomerPickupWindow(DateTime(2026, 12, 31));
    expect(window.contains(DateTime(2026, 12, 31)), isFalse);
    expect(window.first, DateTime(2027, 1));
    expect(window.last, DateTime(2027, 1, 30));
    expect(window.clamp(DateTime(2026, 12, 1)), window.first);
    expect(window.clamp(DateTime(2027, 2)), window.last);
  });
}
