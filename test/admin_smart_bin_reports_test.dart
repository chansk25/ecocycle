import 'dart:convert';
import 'dart:async';

import 'package:ecocycle/src/models/admin_data.dart';
import 'package:ecocycle/src/models/smart_bin_report_data.dart';
import 'package:ecocycle/src/screens/admin/admin_reports_page.dart';
import 'package:ecocycle/src/services/admin_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_operations_test.dart' as fixtures;

Map<String, dynamic> reportData() => {
  'bins': {
    'total': 5,
    'normal': 1,
    'almost_full': 1,
    'full': 1,
    'unavailable': 1,
    'archived': 1,
    'connected': 1,
  },
  'disposals': {
    'total': 4,
    'accepted': 1,
    'rejected': 1,
    'pending': 1,
    'reviewed': 1,
    'real': 1,
    'demo': 3,
  },
  'qr_activity': {
    'total': 4,
    'used': 2,
    'waiting': 0,
    'expired': 1,
    'failed': 1,
    'real': 1,
    'demo': 3,
  },
  'rewards': {
    'earned': 20,
    'smart_bin_earned': 20,
    'redeemed': 10,
    'reversed': 5,
    'refunded': 0,
    'wallets': 2,
    'wallet_balance': 55,
    'vouchers_issued': 1,
    'vouchers_used': 0,
  },
  'items': [
    {
      'item_type': 'phone_charger',
      'total': 4,
      'accepted': 1,
      'rejected': 1,
      'pending': 1,
      'reviewed': 1,
      'real': 1,
      'demo': 3,
    },
  ],
};

class ReportAdminStore extends fixtures.FakeAdminStore {
  final reportPeriods = <(DateTime, DateTime)>[];
  bool reportError = false;
  @override
  Future<SmartBinReportSummary> smartBinReportSummary(
    DateTime from,
    DateTime to,
  ) async {
    reportPeriods.add((from, to));
    if (reportError) {
      throw const AdminException('Reporting update is not installed.');
    }
    return SmartBinReportSummary.fromMap(reportData());
  }

  @override
  Future<List<Map<String, dynamic>>> reportRows(
    String kind,
    DateTime from,
    DateTime to, {bool includeDemo = false}
  ) async => [
    {
      'disposal_id': 'disposal-1',
      'disposed_at': '2026-11-18T02:00:00Z',
      'customer': 'Siti',
      'bin_code': 'SB-01',
      'item_type': 'phone_charger',
      'status': 'accepted',
      'source': 'Demo',
      'awarded_points': 20,
      'net_points': 20,
    },
  ];
}

class ReportClient {
  ReportClient(this.handler);
  final Future<http.Response> Function(http.Request) handler;
  final requests = <Map<String, dynamic>>[];
  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(
      autoRefreshToken: false,
      authFlowType: AuthFlowType.implicit,
    ),
    httpClient: MockClient((request) async {
      if (request.url.path.endsWith('/token')) {
        String part(Object value) => base64Url
            .encode(utf8.encode(jsonEncode(value)))
            .replaceAll('=', '');
        final token =
            '${part({'alg': 'HS256'})}.${part({'sub': 'admin-1', 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
        return jsonResponse({
          'access_token': token,
          'token_type': 'bearer',
          'expires_in': 3600,
          'refresh_token': 'refresh',
          'user': {
            'id': 'admin-1',
            'email': 'admin@example.invalid',
            'aud': 'authenticated',
            'role': 'authenticated',
            'created_at': '2026-01-01T00:00:00Z',
          },
        });
      }
      if (request.url.path.endsWith('/logout')) {
        return http.Response('', 204, request: request);
      }
      requests.add(jsonDecode(request.body) as Map<String, dynamic>);
      final response = await handler(request);
      return http.Response(
        response.body,
        response.statusCode,
        headers: response.headers,
        request: request,
      );
    }),
  );
  Future<void> signIn() => client.auth
      .signInWithPassword(email: 'admin@example.invalid', password: 'TestPass9')
      .then((_) {});
}

http.Response jsonResponse(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

Future<void> scrollTo(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(
    finder,
    500,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  test(
    'report reads require a session and late export pages are discarded after logout',
    () async {
      final started = Completer<void>(), response = Completer<http.Response>();
      final fixture = ReportClient((_) {
        started.complete();
        return response.future;
      });
      addTearDown(fixture.client.dispose);
      final store = SupabaseAdminStore(fixture.client);
      await expectLater(
        store.smartBinReportSummary(
          DateTime(2026, 11, 1),
          DateTime(2026, 11, 18),
        ),
        throwsA(isA<AdminException>()),
      );
      expect(fixture.requests, isEmpty);
      await fixture.signIn();
      final export = store.reportRows(
        'qr_activity',
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 18),
      );
      final check = expectLater(export, throwsA(isA<AdminException>()));
      await started.future;
      await fixture.client.auth.signOut(scope: SignOutScope.local);
      response.complete(
        jsonResponse([
          {'_cursor': 'qr-1', 'qr_session_id': 'qr-1'},
        ]),
      );
      await check;
    },
  );
  test(
    'report RPC receives calendar dates and parses separate snapshots and period metrics',
    () async {
      final fixture = ReportClient((request) async {
        expect(request.url.path, endsWith('/admin_smart_bin_report_summary'));
        return jsonResponse(reportData());
      });
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final data = await SupabaseAdminStore(
        fixture.client,
      ).smartBinReportSummary(DateTime(2026, 11, 1), DateTime(2026, 11, 18));
      expect(fixture.requests.single, {
        'p_from': '2026-11-01',
        'p_to': '2026-11-18',
      });
      expect(data.disposals['demo'], 3);
      expect(data.bins['archived'], 1);
      expect(data.rewards['wallet_balance'], 55);
    },
  );
  test(
    'report CSV loader follows every cursor page, including a third page',
    () async {
      var call = 0;
      final fixture = ReportClient((request) async {
        expect(request.url.path, endsWith('/admin_smart_bin_report_rows'));
        final params = jsonDecode(request.body) as Map;
        final start = call * 500;
        expect(params['p_after'], call == 0 ? null : 'id-${start - 1}');
        call++;
        return jsonResponse([
          for (var i = start; i < (start + 501).clamp(0, 1003); i++)
            {'_cursor': 'id-$i', 'qr_session_id': 'id-$i'},
        ]);
      });
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final rows = await SupabaseAdminStore(fixture.client).reportRows(
        'qr_activity',
        DateTime(2026, 11, 1),
        DateTime(2026, 11, 18),
      );
      expect(rows.length, 1003);
      expect(rows.map((r) => r['qr_session_id']).toSet().length, 1003);
      expect(call, 3);
    },
  );
  test(
    'missing report migration gives a clear error instead of zero activity',
    () async {
      final fixture = ReportClient(
        (_) async => http.Response(
          jsonEncode({
            'code': 'PGRST202',
            'message':
                'Could not find the function public.admin_smart_bin_report_summary',
          }),
          404,
          headers: {'content-type': 'application/json'},
        ),
      );
      addTearDown(fixture.client.dispose);
      await fixture.signIn();
      final store = SupabaseAdminStore(fixture.client);
      await expectLater(
        store.smartBinReportSummary(
          DateTime(2026, 11, 1),
          DateTime(2026, 11, 18),
        ),
        throwsA(isA<AdminException>()),
      );
      await expectLater(
        store.reportRows(
          'disposals',
          DateTime(2026, 11, 1),
          DateTime(2026, 11, 18),
        ),
        throwsA(isA<AdminException>()),
      );
    },
  );
  test('audit filters cover bin lifecycle, rule and voucher actions', () {
    AuditEntry entry(String action, String target) => AuditEntry(
      id: 1,
      action: action,
      targetType: target,
      summary: 'test',
      createdAt: DateTime(2026),
    );
    expect(
      auditMatches('smart_bin', entry('smart_bin.restored', 'smart_bin')),
      true,
    );
    expect(
      auditMatches('rewards', entry('reward.offer_edited', 'reward_offer')),
      true,
    );
    expect(
      auditMatches('rewards', entry('reward.rule_edited', 'reward_rule')),
      true,
    );
    expect(
      auditMatches('smart_bin', entry('reward.rule_edited', 'reward_rule')),
      false,
    );
    for (final kind in smartBinReportKinds.keys) {
      expect(reportColumns[kind], isNotEmpty);
    }
  });
  testWidgets(
    'period changes refresh both reports and disposal CSV uses its own columns',
    (tester) async {
      final store = ReportAdminStore(), documents = fixtures.FakeDocuments();
      await fixtures.pumpPage(
        tester,
        AdminReportsPage(
          store: store,
          documents: documents,
          today: DateTime(2026, 11, 19),
        ),
      );
      expect(store.reportPeriods.last, store.summaries.last);
      await tester.tap(find.text('Last 7 days'));
      await tester.pumpAndSettle();
      expect(store.reportPeriods.last, (
        DateTime(2026, 11, 13),
        DateTime(2026, 11, 19),
      ));
      await scrollTo(tester, find.text('Disposals by item type'));
      expect(find.text('Phone charger'), findsOneWidget);
      await fixtures.selectReportView(tester, 'exports');
      await scrollTo(tester, find.byKey(const ValueKey('download-disposals')));
      await tester.tap(find.byKey(const ValueKey('download-disposals')));
      await tester.pumpAndSettle();
      expect(
        documents.fileName,
        'reports/ecocycle_disposals_20261113-20261119.csv',
      );
      final csv = utf8.decode(documents.bytes!.sublist(3));
      expect(csv, startsWith(reportColumns['disposals']!.join(',')));
      expect(csv, contains('Demo'));
      expect(csv, contains('20'));
    },
  );
  testWidgets(
    'new reporting error leaves teammate summary and exports available',
    (tester) async {
      await fixtures.pumpPage(
        tester,
        AdminReportsPage(
          store: ReportAdminStore()..reportError = true,
          documents: fixtures.FakeDocuments(),
        ),
      );
      expect(find.text('RM 5,196.00'), findsWidgets);
      expect(find.text('Reporting update is not installed.'), findsOneWidget);
      await fixtures.selectReportView(tester, 'exports');
      await scrollTo(tester, find.byKey(const ValueKey('download-bookings')));
      expect(find.byKey(const ValueKey('download-bookings')), findsOneWidget);
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'report sections remain usable on narrow ${dark ? 'dark' : 'light'} screens',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            theme: dark ? AppTheme.dark : AppTheme.light,
            home: Scaffold(
              body: AdminReportsPage(
                store: ReportAdminStore(),
                documents: fixtures.FakeDocuments(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await scrollTo(tester, find.text('Disposals by item type'));
        expect(tester.takeException(), isNull);
        await scrollTo(tester, find.text('Rewards & vouchers').first);
        expect(tester.takeException(), isNull);
        await fixtures.selectReportView(tester, 'exports');
        await scrollTo(tester, find.byKey(const ValueKey('download-vouchers')));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
