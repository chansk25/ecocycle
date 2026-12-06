import 'package:ecocycle/src/models/admin_data.dart';
import 'package:ecocycle/src/models/smart_bin_report_data.dart';
import 'package:ecocycle/src/screens/admin/admin_reports_page.dart';
import 'package:ecocycle/src/services/operational_report_pdf.dart';
import 'package:ecocycle/src/services/operational_report_section.dart';
import 'package:ecocycle/src/services/report_insights.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'admin_operations_test.dart' as core;
import 'admin_smart_bin_reports_test.dart' as bins;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<ReportSummary> summary() => core.FakeAdminStore().reportSummary(
    DateTime(2026, 11, 1),
    DateTime(2026, 11, 22),
  );
  test('acceptance insight uses accepted plus rejected, not all attempts', () {
    final s = SmartBinReportSummary.fromMap(bins.reportData());
    expect(disposalInsight(s), contains('1 of 2'));
    expect(disposalInsight(s), contains('50%'));
    expect(disposalInsight(s), contains('Pending and reviewed'));
  });
  test('no decided outcomes do not invent an acceptance percentage', () {
    final data = bins.reportData();
    data['disposals'] = {
      'total': 3,
      'accepted': 0,
      'rejected': 0,
      'pending': 3,
      'reviewed': 0,
    };
    expect(
      disposalInsight(SmartBinReportSummary.fromMap(data)),
      contains('No accepted or rejected'),
    );
    expect(
      disposalInsight(SmartBinReportSummary.fromMap(data)),
      isNot(contains('0%')),
    );
  });
  test(
    'booking percentage uses the dated booking cohort and empty reports have no rate',
    () async {
      expect(bookingInsight(await summary()), contains('9 of 12'));
      expect(bookingInsight(await summary()), contains('75%'));
      expect(
        bookingInsight(ReportSummary.fromMap({})),
        contains('No pickup bookings'),
      );
    },
  );
  test('refunds from older purchases can make period cash flow negative', () {
    final s = ReportSummary.fromMap({'revenue': 10, 'refunds_amount': 30});
    expect(paymentInsight(s), contains('RM 20.00'));
    expect(paymentInsight(s), contains('earlier period'));
  });
  test('resale margin states what is left and what it leaves out', () async {
    final text = resaleInsight(await summary());
    expect(text, contains('3 devices sold'));
    expect(text, contains('RM 1,557.00 remained'));
    expect(text, contains('40% of sales'));
    expect(text, contains('Delivery and payment fees are not included'));

    ReportSummary withResale(Map<String, Object> resale) =>
        ReportSummary.fromMap({'resale': resale});
    expect(
      resaleInsight(withResale({'devices': 0})),
      'No device was sold in this period.',
    );
    final loss = resaleInsight(
      withResale({
        'devices': 1,
        'sales': 300,
        'buyback_cost': 0,
        'refurbishment_cost': 420,
        'gross_margin': -120,
        'without_buyback': 1,
      }),
    );
    expect(loss, contains('1 device sold'));
    expect(loss, contains('-RM 120.00'));
    expect(loss, contains('1 had no buyback record'));
    // An older database does not send the figures.
    expect(ReportSummary.fromMap({}).resale, isNull);
    expect(resaleInsight(ReportSummary.fromMap({})), contains('Not available'));
  });
  test('resale margin section prints with and without figures', () async {
    for (final collection in [await summary(), ReportSummary.fromMap({})]) {
      final bytes = await buildOperationalReportPdf(
        section: OperationalReportSection.resale,
        collection: collection,
        smartBins: null,
        from: DateTime(2026, 11, 1),
        to: DateTime(2026, 11, 22),
        generatedAt: DateTime(2026, 11, 22),
      );
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      expect(bytes.length, greaterThan(3000));
    }
  });
  test('every export has its column order', () {
    for (final kind in reportKinds.keys) {
      expect(reportColumns[kind], isNotEmpty, reason: kind);
    }
    expect(
      reportColumns['resale'],
      containsAll(['refurbishment_cost', 'gross_margin']),
    );
  });
  test(
    'printable report builds with normal, empty and long item labels',
    () async {
      final cases = [
        bins.reportData(),
        {
          ...bins.reportData(),
          'items': [
            for (var i = 0; i < 12; i++)
              {
                'item_type': 'long descriptive electronic accessory model $i',
                'total': i + 1,
              },
          ],
        },
        {
          'bins': <String, int>{},
          'disposals': <String, int>{},
          'qr_activity': <String, int>{},
          'rewards': <String, int>{},
          'items': <Object>[],
        },
      ];
      for (final data in cases) {
        final bytes = await buildOperationalReportPdf(
          collection: await summary(),
          smartBins: SmartBinReportSummary.fromMap(data),
          from: DateTime(2026, 11, 1),
          to: DateTime(2026, 11, 22),
          generatedAt: DateTime(2026, 11, 22),
        );
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
        expect(bytes.length, greaterThan(5000));
      }
    },
  );
  testWidgets(
    'PDF download uses captured dates and an aggregate report filename',
    (t) async {
      final docs = core.FakeDocuments();
      await core.pumpPage(
        t,
        AdminReportsPage(
          store: bins.ReportAdminStore(),
          documents: docs,
          today: DateTime(2026, 11, 22),
        ),
      );
      await t.tap(find.byKey(const Key('download-visual-report')));
      await t.pumpAndSettle();
      expect(docs.mimeType, 'application/pdf');
      expect(docs.fileName, 'reports/ecocycle_overview_20261024-20261122.pdf');
      expect(String.fromCharCodes(docs.bytes!.take(4)), '%PDF');
    },
  );
  testWidgets(
    'a collection PDF uses the active period even if the Smart Bin report fails',
    (t) async {
      final docs = core.FakeDocuments();
      await core.pumpPage(
        t,
        AdminReportsPage(
          store: bins.ReportAdminStore()..reportError = true,
          documents: docs,
          today: DateTime(2026, 11, 22),
        ),
      );
      await t.tap(find.text('Last 7 days'));
      await t.pumpAndSettle();
      final action = find.byKey(const ValueKey('report-pdf-payments_refunds'));
      await t.ensureVisible(action);
      await t.tap(action);
      await t.pumpAndSettle();
      expect(
        docs.fileName,
        'reports/ecocycle_payments_refunds_20261116-20261122.pdf',
      );
      expect(docs.mimeType, 'application/pdf');
    },
  );

  testWidgets('audit search and details are separate from the report charts', (
    t,
  ) async {
    await core.pumpPage(
      t,
      AdminReportsPage(
        store: bins.ReportAdminStore(),
        documents: core.FakeDocuments(),
      ),
    );
    expect(find.byKey(const Key('audit-search')), findsNothing);
    await core.selectReportView(t, 'audit');
    await t.enterText(find.byKey(const Key('audit-search')), 'battery');
    await t.pumpAndSettle();
    expect(find.text('Chong Collector: customer to collector'), findsNothing);
    await t.tap(find.text('battery / weak: 0.700 to 0.750'));
    await t.pumpAndSettle();
    expect(find.text('Audit details'), findsOneWidget);
    expect(find.text('pricing.factor_changed'), findsOneWidget);
  });
  testWidgets('empty reports explain missing activity without a false rate', (
    t,
  ) async {
    await core.pumpPage(
      t,
      AdminReportsPage(
        store: EmptyReportStore(),
        documents: core.FakeDocuments(),
      ),
    );
    expect(
      find.text('No pickup bookings were created in this period.'),
      findsOneWidget,
    );
    await t.scrollUntilVisible(
      find.text('Disposal outcomes'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    expect(
      find.textContaining('No accepted or rejected outcomes'),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('visual report stays readable in dark mode with enlarged text', (
    t,
  ) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: AdminReportsPage(
            store: bins.ReportAdminStore(),
            documents: core.FakeDocuments(),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.scrollUntilVisible(
      find.text('Disposal outcomes'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}

class EmptyReportStore extends bins.ReportAdminStore {
  @override
  Future<ReportSummary> reportSummary(
    DateTime from,
    DateTime to, {
    bool includeDemo = false,
  }) async => ReportSummary.fromMap({});

  @override
  Future<SmartBinReportSummary> smartBinReportSummary(
    DateTime from,
    DateTime to,
  ) async => SmartBinReportSummary.fromMap({
    'bins': <String, int>{},
    'disposals': <String, int>{},
    'qr_activity': <String, int>{},
    'rewards': <String, int>{},
    'items': <Object>[],
  });
}
