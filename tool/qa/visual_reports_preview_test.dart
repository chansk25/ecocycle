import 'dart:convert';
import 'package:ecocycle/src/models/admin_data.dart';
// Production widgets with explicitly fictional fixtures. Output stays outside Git.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ecocycle/src/screens/admin/admin_reports_page.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import '../../test/admin_operations_test.dart' as core;
import '../../test/admin_smart_bin_reports_test.dart' as bins;
import 'preview_support.dart';
import 'package:ecocycle/src/services/operational_report_section.dart';

class _SnapshotReportStore extends bins.ReportAdminStore {
  _SnapshotReportStore(this.snapshot);
  final Map<String, dynamic> snapshot;
  @override
  Future<ReportSummary> reportSummary(
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  }) async => ReportSummary.fromMap(
    snapshot[includeDemo ? 'combined' : 'live'] as Map<String, dynamic>,
  );
}

void main() {
  testWidgets(
    'render visual report and export printable sample outside the repository',
    (t) async {
      final root = previewDirectory('reports-pdf-2026-11-23');
      await t.runAsync(loadPreviewFonts);
      await t.runAsync(() => Directory(root).create(recursive: true));
      final docs = core.FakeDocuments();
      final snapshotFile =
          Platform.environment['ECOCYCLE_QA_MARKET_REPORT_SNAPSHOT'];
      final snapshot = snapshotFile == null
          ? null
          : jsonDecode(File(snapshotFile).readAsStringSync())
                as Map<String, dynamic>;
      final day = snapshot == null
          ? DateTime(2026, 11, 22)
          : DateTime.parse(snapshot['as_of'] as String);
      String stamp(DateTime value) =>
          value.toIso8601String().substring(0, 10).replaceAll('-', '');
      final expectedPeriod =
          '${stamp(day.subtract(const Duration(days: 29)))}-${stamp(day)}';
      final store = snapshot == null
          ? bins.ReportAdminStore()
          : _SnapshotReportStore(snapshot);
      for (final entry in [
        ('desktop', AppTheme.light, 1280.0, 1100.0),
        ('mobile-dark', AppTheme.dark, 390.0, 1000.0),
      ]) {
        t.view.physicalSize = Size(entry.$3, entry.$4);
        t.view.devicePixelRatio = 1;
        final key = GlobalKey();
        await t.pumpWidget(
          RepaintBoundary(
            key: key,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: entry.$2,
              home: Scaffold(
                body: AdminReportsPage(
                  store: store,
                  documents: docs,
                  today: day,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        Future<void> capture(String name) => t.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final shot = await boundary.toImage(pixelRatio: 1.2),
              png = await shot.toByteData(format: ui.ImageByteFormat.png);
          await File(
            '$root/${entry.$1}-$name.png',
          ).writeAsBytes(png!.buffer.asUint8List());
          shot.dispose();
        });
        await capture('overview');
        final toggle = find.text('Include Sandbox payments');
        await Scrollable.ensureVisible(t.element(toggle));
        await t.tap(toggle);
        await t.pumpAndSettle();
        await capture('with-sandbox');
        await t.tap(toggle);
        await t.pumpAndSettle();
        if (entry.$1 == 'desktop') {
          await t.tap(find.byKey(const Key('download-visual-report')));
          await t.pumpAndSettle();
          expect(docs.mimeType, 'application/pdf');
          await t.runAsync(
            () => File(
              '$root/ecocycle-sample-report.pdf',
            ).writeAsBytes(docs.bytes!),
          );
        }
        for (final section in {
          'Status of bookings created in period': 'bookings',
          'Payments and refunds': 'payments',
          'Collection payments': 'service',
          'Disposal outcomes': 'disposals',
          'Bin inventory · current': 'inventory',
          'Rewards & vouchers': 'rewards',
        }.entries) {
          final title = section.key;
          await t.scrollUntilVisible(
            find.text(title),
            400,
            scrollable: find.byType(Scrollable).first,
          );
          await t.pumpAndSettle();
          await Scrollable.ensureVisible(
            t.element(find.text(title)),
            alignment: 0,
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          await capture(section.value);
        }
        if (entry.$1 == 'desktop') {
          await core.selectReportView(t, 'reports');
          for (final part in OperationalReportSection.values) {
            final button = find.byKey(ValueKey('report-pdf-${part.slug}'));
            await t.scrollUntilVisible(
              button,
              350,
              scrollable: find.byType(Scrollable).first,
            );
            await Scrollable.ensureVisible(t.element(button), alignment: .45);
            await t.pumpAndSettle();
            await t.tap(button);
            await t.pumpAndSettle();
            expect(
              docs.fileName,
              'reports/ecocycle_${part.slug}_$expectedPeriod.pdf',
            );
            expect(docs.mimeType, 'application/pdf');
            await t.runAsync(
              () => File('$root/${part.slug}.pdf').writeAsBytes(docs.bytes!),
            );
          }
        }
        await core.selectReportView(t, 'audit');
        await capture('audit');
        expect(t.takeException(), isNull);
      }
      t.view.reset();
    },
  );
}
