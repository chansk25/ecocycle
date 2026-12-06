import 'support/notice_helpers.dart';
import 'dart:convert';

import 'package:ecocycle/src/models/admin_data.dart';
import 'package:ecocycle/src/models/smart_bin_report_data.dart';
import 'package:ecocycle/src/screens/admin/admin_pricing_page.dart';
import 'package:ecocycle/src/screens/admin/admin_reports_page.dart';
import 'package:ecocycle/src/screens/admin/admin_security_page.dart';
import 'package:ecocycle/src/screens/admin/admin_shell.dart';
import 'package:ecocycle/src/screens/admin/admin_users_page.dart';
import 'package:ecocycle/src/services/admin_store.dart';
import 'package:ecocycle/src/services/document_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'home_collection_test.dart' as hc;

AdminUser account(
  String id,
  String name,
  String role, {
  String status = 'active',
  DateTime? deletedAt,
}) => AdminUser(
  id: id,
  displayName: name,
  email: '$id@example.com',
  phone: null,
  role: role,
  status: status,
  createdAt: DateTime(2026, 9, 1),
  deletedAt: deletedAt,
);

class FakeAdminStore implements AdminStore {
  @override
  Future<SmartBinReportSummary> smartBinReportSummary(
    DateTime from,
    DateTime to,
  ) async => SmartBinReportSummary.fromMap({
    'bins': {
      for (final key in [
        'total',
        'normal',
        'almost_full',
        'full',
        'unavailable',
        'archived',
        'connected',
      ])
        key: 0,
    },
    'disposals': {
      for (final key in [
        'total',
        'accepted',
        'rejected',
        'pending',
        'reviewed',
        'real',
        'demo',
      ])
        key: 0,
    },
    'qr_activity': {
      for (final key in [
        'total',
        'used',
        'waiting',
        'expired',
        'failed',
        'real',
        'demo',
      ])
        key: 0,
    },
    'rewards': {
      for (final key in [
        'earned',
        'smart_bin_earned',
        'redeemed',
        'reversed',
        'refunded',
        'wallets',
        'wallet_balance',
        'vouchers_issued',
        'vouchers_used',
      ])
        key: 0,
    },
    'items': [],
  });
  bool owner = false;
  Object? ownerError;
  final calls = <String>[];
  Object? nextError;
  bool demo = false;
  final summaries = <(DateTime, DateTime)>[];
  List<AdminUser> users = [
    account('admin-1', 'Aina Admin', 'admin'),
    account('coll-1', 'Chong Collector', 'collector'),
    account('cust-1', 'Siti Customer', 'customer'),
    account('cust-2', 'Lee Former', 'customer', status: 'inactive'),
    account(
      'cust-3',
      'Deleted user',
      'customer',
      status: 'inactive',
      deletedAt: DateTime(2026, 10, 1),
    ),
  ];
  List<PricingRule> rules = const [
    PricingRule(conditionKey: 'battery', answerKey: 'healthy', factor: 1),
    PricingRule(conditionKey: 'battery', answerKey: 'weak', factor: 0.75),
    PricingRule(
      conditionKey: 'screen_condition',
      answerKey: 'cracked',
      factor: 0.62,
    ),
  ];
  String? lastSearch;

  void _maybeFail() {
    final error = nextError;
    nextError = null;
    if (error != null) throw error;
  }

  @override
  String? get currentUserId => 'admin-1';

  @override
  Future<bool> isOwnerAdmin() async {
    if (ownerError case final error?) throw error;
    return owner;
  }

  @override
  Future<List<AdminUser>> loadUsers() async => users;

  @override
  Future<void> setUserRole(String userId, String role) async {
    calls.add('role:$userId:$role');
    _maybeFail();
  }

  @override
  Future<void> setUserStatus(String userId, bool active) async {
    calls.add('status:$userId:$active');
    _maybeFail();
  }

  @override
  Future<List<PricingRule>> loadPricingRules() async => rules;

  @override
  Future<void> setConditionFactor(PricingRule rule, double factor) async {
    calls.add('factor:${rule.key}:$factor');
  }

  @override
  Future<List<PriceReference>> searchCatalog(String query) async {
    lastSearch = query;
    return const [
      PriceReference(
        id: 7,
        category: 'Smartphone',
        brand: 'Apple',
        model: 'iPhone 13',
        capacity: '128GB',
        tradeInReference: 1000,
        active: true,
      ),
    ];
  }

  @override
  Future<void> updatePriceReference(
    int referenceId,
    double price,
    bool active,
  ) async {
    calls.add('reference:$referenceId:$price:$active');
  }

  @override
  Future<ReportSummary> reportSummary(DateTime from, DateTime to, {bool includeDemo = false}) async {
    summaries.add((from, to));
    return ReportSummary.fromMap({
      'bookings': 12,
      'bookings_by_status': {'completed': 9, 'cancelled': 3},
      'collections_completed': 9,
      'buyback_value': 5400,
      'payouts_paid_count': 8,
      'payouts_paid_amount': 4800,
      'payouts_pending_count': 1,
      'payouts_pending_amount': 600,
      'visit_exceptions': 2,
      'orders': 4,
      'revenue': 5196,
      'refunds_count': 1,
      'refunds_amount': 1299,
      'new_customers': 6,
      'avg_process_rating': 4.5,
      'avg_collector_rating': null,
      'resale': {
        'devices': 3,
        'sales': 3897,
        'buyback_cost': 2100,
        'refurbishment_cost': 240,
        'gross_margin': 1557,
        'without_buyback': 0,
      },
    });
  }

  @override
  Future<List<Map<String, dynamic>>> reportRows(
    String kind,
    DateTime from,
    DateTime to, {bool includeDemo = false}
  ) async {
    calls.add('rows:$kind');
    return [
      {
        'status': 'paid',
        'reference': 'BK-AAAA1111',
        'amount': 600,
        'customer': 'Siti, "Customer"',
        'method': 'duitnow',
        'created_at': '2026-10-02T03:00:00Z',
      },
    ];
  }

  @override
  Future<List<AuditEntry>> loadAudit() async => [
    AuditEntry.fromMap({
      'audit_id': 2,
      'action': 'pricing.factor_changed',
      'target_type': 'pricing_rule',
      'summary': 'battery / weak: 0.700 to 0.750',
      'created_at': '2026-10-21T02:00:00Z',
      'actor_role': 'admin',
      'actor': {'display_name': 'Aina Admin'},
    }),
    AuditEntry.fromMap({
      'audit_id': 1,
      'action': 'user.role_changed',
      'target_type': 'user',
      'summary': 'Chong Collector: customer to collector',
      'created_at': '2026-10-20T02:00:00Z',
      'actor_role': 'admin',
      'actor': {'display_name': 'Aina Admin'},
    }),
  ];

  @override
  Future<SecurityOverview> securityOverview() async =>
      SecurityOverview.fromMap({
        'demo_mode': demo,
        'active_users': {'admin': 1, 'collector': 1, 'customer': 1},
        'inactive_accounts': 1,
        'deleted_accounts': 1,
        'without_privacy_consent': 2,
        'recent_activity': [
          {
            'name': 'Siti Customer',
            'email': 'cust-1@example.com',
            'role': 'customer',
            'event': 'login',
            'created_at': '2026-10-21T01:00:00Z',
          },
        ],
      });

  @override
  Future<void> setDemoMode(bool enabled) async {
    calls.add('demo:$enabled');
    demo = enabled;
  }
}

class FakeDocuments implements DocumentStore {
  String? fileName;
  Uint8List? bytes;
  String? mimeType;

  @override
  Future<void> saveAndOpen(
    String fileName,
    Uint8List bytes,
    String mimeType,
  ) async {
    this.fileName = fileName;
    this.bytes = bytes;
    this.mimeType = mimeType;
  }
}

Future<void> pumpPage(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(1280, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(body: page),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> selectReportView(WidgetTester tester, String view) async {
  final target = find.byKey(ValueKey('report-view-$view'));
  await tester.scrollUntilVisible(
    target,
    -500,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  group('Users & Roles', () {
    testWidgets('lists accounts and filters by role, status and search', (
      tester,
    ) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminUsersPage(store: store));
      expect(find.text('Aina Admin (you)'), findsOneWidget);
      expect(find.text('Siti Customer'), findsOneWidget);
      await tapAfterNotice(tester, find.text('Collectors'));
      await tester.pumpAndSettle();
      expect(find.text('Chong Collector'), findsOneWidget);
      expect(find.text('Siti Customer'), findsNothing);
      await tapAfterNotice(tester, find.text('Inactive'));
      await tester.pumpAndSettle();
      expect(find.text('Lee Former'), findsOneWidget);
      expect(find.text('Deleted'), findsOneWidget);
      await tapAfterNotice(tester, find.text('All'));
      await enterAfterNotice(
        tester,
        find.byKey(const Key('user-search')),
        'siti',
      );
      await tester.pumpAndSettle();
      expect(find.text('Siti Customer'), findsOneWidget);
      expect(find.text('Chong Collector'), findsNothing);
    });

    testWidgets('own and deleted accounts cannot be changed', (tester) async {
      await pumpPage(tester, AdminUsersPage(store: FakeAdminStore()));
      final own = tester.widget<PopupMenuButton<String>>(
        find.byKey(const ValueKey('user-menu-admin-1')),
      );
      final deleted = tester.widget<PopupMenuButton<String>>(
        find.byKey(const ValueKey('user-menu-cust-3')),
      );
      expect(own.enabled, isFalse);
      expect(deleted.enabled, isFalse);
    });

    testWidgets('changing a role goes through the server and shows refusals', (
      tester,
    ) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminUsersPage(store: store));
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('user-menu-coll-1')),
      );
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('Change role'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('save-role')))
            .onPressed,
        isNull,
      );
      await tapAfterNotice(tester, find.byKey(const ValueKey('role-customer')));
      await tester.pumpAndSettle();
      store.nextError = const PostgrestException(
        message:
            'This collector still has active pickups. Reassign them first.',
        code: 'P0001',
      );
      await tapAfterNotice(tester, find.byKey(const Key('save-role')));
      await tester.pumpAndSettle();
      expect(store.calls, ['role:coll-1:customer']);
      expect(
        find.text(
          'This collector still has active pickups. Reassign them first.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('deactivating asks for confirmation first', (tester) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminUsersPage(store: store));
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('user-menu-cust-1')),
      );
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('Deactivate account'));
      await tester.pumpAndSettle();
      expect(find.text('Deactivate account?'), findsOneWidget);
      await tapAfterNotice(
        tester,
        find.widgetWithText(FilledButton, 'Deactivate'),
      );
      await tester.pumpAndSettle();
      expect(store.calls, ['status:cust-1:false']);
      expect(find.text('Siti Customer was deactivated.'), findsOneWidget);
    });
  });

  group('AI Pricing', () {
    testWidgets('factors are validated before saving', (tester) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminPricingPage(store: store));
      expect(find.text('BATTERY'), findsOneWidget);
      expect(find.text('−25%'), findsOneWidget);
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('rule-battery=weak')),
      );
      await tester.pumpAndSettle();
      await enterAfterNotice(
        tester,
        find.byKey(const Key('factor-field')),
        '1.5',
      );
      await tapAfterNotice(tester, find.byKey(const Key('save-factor')));
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a factor between 0.01 and 1.00.'),
        findsOneWidget,
      );
      expect(store.calls, isEmpty);
      await enterAfterNotice(
        tester,
        find.byKey(const Key('factor-field')),
        '0.8',
      );
      await tapAfterNotice(tester, find.byKey(const Key('save-factor')));
      await tester.pumpAndSettle();
      expect(store.calls, ['factor:battery=weak:0.8']);
      // A second snack bar would only appear after the first one closes.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(find.textContaining('Something went wrong'), findsNothing);
    });

    testWidgets('catalog search and model edits use the store', (tester) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminPricingPage(store: store));
      await enterAfterNotice(
        tester,
        find.byKey(const Key('catalog-search')),
        'iphone 13',
      );
      await tapAfterNotice(
        tester,
        find.byKey(const Key('catalog-search-button')),
      );
      await tester.pumpAndSettle();
      expect(store.lastSearch, 'iphone 13');
      expect(find.text('Apple iPhone 13 128GB'), findsOneWidget);
      await tapAfterNotice(tester, find.byKey(const ValueKey('reference-7')));
      await tester.pumpAndSettle();
      await enterAfterNotice(
        tester,
        find.byKey(const Key('reference-price-field')),
        '1,050.50',
      );
      await tapAfterNotice(tester, find.byKey(const Key('reference-active')));
      await tapAfterNotice(tester, find.byKey(const Key('save-reference')));
      await tester.pumpAndSettle();
      expect(store.calls, ['reference:7:1050.5:false']);
    });
  });

  group('Reports & Audit', () {
    testWidgets('period presets ask the server for Malaysia calendar days', (
      tester,
    ) async {
      final store = FakeAdminStore();
      await pumpPage(
        tester,
        AdminReportsPage(
          store: store,
          documents: FakeDocuments(),
          today: DateTime(2026, 10, 22),
        ),
      );
      expect(store.summaries.last, (
        DateTime(2026, 9, 23),
        DateTime(2026, 10, 22),
      ));
      expect(find.text('RM 5,196.00'), findsWidgets);
      expect(find.text('Status of bookings created in period'), findsOneWidget);
      await tapAfterNotice(tester, find.text('This month'));
      await tester.pumpAndSettle();
      expect(store.summaries.last, (
        DateTime(2026, 10),
        DateTime(2026, 10, 22),
      ));
    });

    testWidgets('CSV download keeps column order and escapes cells', (
      tester,
    ) async {
      final documents = FakeDocuments();
      await pumpPage(
        tester,
        AdminReportsPage(
          store: FakeAdminStore(),
          documents: documents,
          today: DateTime(2026, 10, 22),
        ),
      );
      await selectReportView(tester, 'exports');
      await tapAfterNotice(
        tester,
        find.byKey(const ValueKey('download-payouts')),
      );
      await tester.pumpAndSettle();
      expect(
        documents.fileName,
        'reports/ecocycle_payouts_20260923-20261022.csv',
      );
      expect(documents.mimeType, 'text/csv');
      final text = utf8.decode(documents.bytes!.sublist(3));
      expect(
        text.split('\r\n').first,
        'reference,created_at,customer,method,amount,status,paid_at,'
        'payout_ref,paid_by',
      );
      expect(
        text,
        contains(
          'BK-AAAA1111,2026-10-02T03:00:00Z,'
          '"Siti, ""Customer""",duitnow,600,paid,,,',
        ),
      );
    });

    testWidgets('CSV copy puts the same rows on the clipboard', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpPage(
        tester,
        AdminReportsPage(
          store: FakeAdminStore(),
          documents: FakeDocuments(),
          today: DateTime(2026, 10, 22),
        ),
      );
      await selectReportView(tester, 'exports');
      await tapAfterNotice(tester, find.byKey(const ValueKey('copy-bookings')));
      await tester.pumpAndSettle();
      expect(copied, startsWith('reference,created_at,customer,device,'));
    });

    testWidgets('audit trail can be filtered', (tester) async {
      await pumpPage(
        tester,
        AdminReportsPage(
          store: FakeAdminStore(),
          documents: FakeDocuments(),
          today: DateTime(2026, 10, 22),
        ),
      );
      await selectReportView(tester, 'audit');
      expect(find.text('battery / weak: 0.700 to 0.750'), findsOneWidget);
      expect(
        find.text('Chong Collector: customer to collector'),
        findsOneWidget,
      );
      await tapAfterNotice(tester, find.byKey(const Key('audit-filter')));
      await tester.pumpAndSettle();
      await tapAfterNotice(tester, find.text('Accounts').last);
      await tester.pumpAndSettle();
      expect(find.text('battery / weak: 0.700 to 0.750'), findsNothing);
      expect(
        find.text('Chong Collector: customer to collector'),
        findsOneWidget,
      );
    });
  });

  group('Security', () {
    testWidgets('demo shortcuts need confirmation to turn on', (tester) async {
      final store = FakeAdminStore();
      await pumpPage(tester, AdminSecurityPage(store: store));
      expect(find.text('Siti Customer · Signed in'), findsOneWidget);
      expect(find.textContaining('2 active accounts have'), findsOneWidget);
      await tapAfterNotice(tester, find.byKey(const Key('demo-switch')));
      await tester.pumpAndSettle();
      expect(find.text('Turn on demo shortcuts?'), findsOneWidget);
      await tapAfterNotice(
        tester,
        find.widgetWithText(FilledButton, 'Turn on'),
      );
      await tester.pumpAndSettle();
      expect(store.calls, ['demo:true']);
      expect(find.textContaining('ON — collectors'), findsOneWidget);
      await tapAfterNotice(tester, find.byKey(const Key('demo-switch')));
      await tester.pumpAndSettle();
      expect(store.calls, ['demo:true', 'demo:false']);
    });
  });

  testWidgets('Admin console opens the four new workspaces', (tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = FakeAdminStore();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AdminShell(
          collectionStore: hc.FakeCollectionStore(hc.jobWithStatus('pending')),
          adminStore: store,
          documentStore: FakeDocuments(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final (nav, title) in const [
      ('AI Pricing', 'Condition factors'),
      ('Users & Roles', 'Accounts'),
      ('Reports & Audit', 'Export CSV'),
      ('Security', 'Demo shortcuts'),
    ]) {
      await tapAfterNotice(tester, find.text(nav).first);
      await tester.pumpAndSettle();
      if (nav == 'Reports & Audit') {
        await selectReportView(tester, 'exports');
        await tester.scrollUntilVisible(
          find.text(title),
          500,
          scrollable: find
              .descendant(
                of: find.byType(AdminReportsPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
      }
      expect(find.text(title), findsOneWidget, reason: nav);
      expect(find.text('Coming soon'), findsNothing, reason: nav);
    }
  });

  group('Admin data', () {
    test('CSV guards against spreadsheet formulas', () {
      final csv = toCsv(
        ['a', 'b'],
        [
          {'a': '=HYPERLINK("x")', 'b': 'line\nbreak'},
        ],
      );
      expect(csv, 'a,b\r\n"\'=HYPERLINK(""x"")","line\nbreak"');
    });

    test('audit filters group related actions', () {
      final pricing = AuditEntry.fromMap({
        'audit_id': 1,
        'action': 'pricing.reference_changed',
        'target_type': 'price_reference',
        'summary': 'x',
        'created_at': '2026-10-21T00:00:00Z',
      });
      final notice = AuditEntry.fromMap({
        'audit_id': 2,
        'action': 'notice.sent',
        'target_type': 'announcement',
        'summary': 'y',
        'created_at': '2026-10-21T00:00:00Z',
        'actor_role': 'system',
      });
      expect(auditMatches('pricing', pricing), isTrue);
      expect(auditMatches('setting', notice), isTrue);
      expect(auditMatches('user', notice), isFalse);
      expect(notice.actorLabel, 'System');
    });
  });
}
