import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/report_chart_variants.dart';
import 'package:ecocycle/src/widgets/report_visuals.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'money columns use one zero baseline even when refunds exceed payments',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 420,
                child: ReportColumnChart(
                  money: true,
                  rows: const [
                    ReportBar('Payments', 10, Colors.blue, display: 'RM 10.00'),
                    ReportBar('Refunds', 30, Colors.red, display: 'RM 30.00'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final payments = find.byKey(const ValueKey('report-column-Payments'));
      final refunds = find.byKey(const ValueKey('report-column-Refunds'));
      expect(
        tester.getSize(payments).height / tester.getSize(refunds).height,
        closeTo(1 / 3, .001),
      );
      expect(
        tester.getBottomLeft(payments).dy,
        closeTo(tester.getBottomLeft(refunds).dy, .001),
      );
      expect(find.text('RM 10.00'), findsOneWidget);
      expect(find.text('RM 30.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'empty distributions and source comparisons do not invent percentages',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: const [
                  ReportDistribution(
                    rows: [ReportBar('Completed', 0, Colors.green)],
                    center: '—',
                    caption: 'completed bookings',
                  ),
                  ReportColumnChart(
                    rows: [ReportBar('Payments', 0, Colors.blue)],
                  ),
                  ReportSourceSplit(
                    rows: [
                      ReportBar('Real disposals', 0, Colors.green),
                      ReportBar('Demo disposals', 0, Colors.blue),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('No disposal records in this period.'), findsOneWidget);
      expect(find.text('No activity in this period.'), findsNWidgets(2));
      expect(find.text('0%'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('ratings distinguish no feedback from a zero rating', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(
          body: Column(
            children: [
              ReportRating(label: 'Collection process rating', value: 4.7),
              ReportRating(label: 'Collector rating', value: null),
            ],
          ),
        ),
      ),
    );
    expect(find.text('4.7 / 5'), findsOneWidget);
    expect(find.text('No feedback'), findsOneWidget);
    expect(find.text('0.0 / 5'), findsNothing);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'all chart variants fit narrow screens with enlarged text, dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(320, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(1.6)),
              child: child!,
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    children: const [
                      ReportDistribution(
                        rows: [
                          ReportBar('Completed', 7, Colors.green),
                          ReportBar('Cancelled', 5, Colors.red),
                        ],
                        center: '58%',
                        caption: 'completed bookings',
                      ),
                      ReportColumnChart(
                        money: true,
                        rows: [
                          ReportBar(
                            'Customer payments',
                            .01,
                            Colors.blue,
                            display: 'RM 0.01',
                          ),
                          ReportBar(
                            'Customer refunds',
                            .03,
                            Colors.red,
                            display: 'RM 0.03',
                          ),
                        ],
                      ),
                      ReportFactTiles(
                        facts: [
                          ReportFact(
                            'Payouts waiting · current',
                            'RM 12,345,678.90',
                            Icons.schedule,
                            Colors.amber,
                          ),
                        ],
                      ),
                      ReportRating(
                        label: 'Collection process rating',
                        value: 4.7,
                      ),
                      ReportSourceSplit(
                        rows: [
                          ReportBar('Real disposals', 1, Colors.green),
                          ReportBar('Demo disposals', 3, Colors.blue),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.textContaining('Real disposals: 25%'), findsOneWidget);
        final real = find.byKey(const ValueKey('report-split-Real disposals'));
        final demo = find.byKey(const ValueKey('report-split-Demo disposals'));
        expect(tester.getSize(real).height, 20);
        expect(
          tester.getSize(real).width / tester.getSize(demo).width,
          closeTo(1 / 3, .001),
        );
      },
    );
  }
}
