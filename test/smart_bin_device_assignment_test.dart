import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/screens/admin/admin_bin_device_dialog.dart';
import 'package:ecocycle/src/screens/admin/admin_smart_bins_page.dart';
import 'package:ecocycle/src/services/smart_bin_admin_store.dart';
import 'package:ecocycle/src/services/smart_bin_device_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'collector_clearance_indicator_test.dart' show CollectorClearanceFixture;
import 'support/smart_bin_admin_fixtures.dart';

class _Store implements SmartBinDeviceStore {
  @override
  String? userId = 'admin';
  final auth = StreamController<String?>.broadcast(sync: true);
  @override
  Stream<String?> get accountChanges => auth.stream;
  final assignments = <(String, String, String)>[];
  final inspections = <(String, String)>[];
  String? recoveringSession;
  final searches = <(String, int)>[];
  Object? failure;
  Completer<void>? waiting;
  bool noDevice = false;
  @override
  Future<BinDeviceAssignment> load(
    String code, {
    String search = '',
    int offset = 0,
  }) async {
    searches.add((search, offset));
    return BinDeviceAssignment(
      binCode: code,
      deviceId: noDevice ? null : 'device',
      label: 'FYP USB station / COM7',
      intakeEnabled: true,
      intakeRecoverySessionId: recoveringSession,
      targets: const [BinDeviceTarget('NEW', 'Campus entrance', 'Campus road')],
    );
  }

  @override
  Future<void> confirmIntakeInspection(String code, String sessionId) async {
    inspections.add((code, sessionId));
    recoveringSession = null;
  }

  @override
  Future<void> assign({
    required String deviceId,
    required String from,
    required String to,
  }) async {
    assignments.add((deviceId, from, to));
    if (waiting != null) await waiting!.future;
    if (failure != null) throw failure!;
  }
}

void main() {
  Future<_Store> open(
    WidgetTester tester, {
    bool narrow = false,
    bool noDevice = false,
    String? recoveringSession,
  }) async {
    final store = _Store()
      ..noDevice = noDevice
      ..recoveringSession = recoveringSession;
    await tester.binding.setSurfaceSize(
      narrow ? const Size(390, 844) : const Size(1280, 900),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await store.auth.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAdminBinDeviceDialog(
                context,
                store,
                code: 'ABC',
                name: 'Taman ABC - DEMO',
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets(
    'an admin can release a paused bin only after confirming the physical door check',
    (tester) async {
      final store = await open(tester, recoveringSession: 'timed-out-session');
      expect(find.text('Continue'), findsNothing);
      await tester.tap(find.text('Record door inspection'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Check the bin in person.'), findsOneWidget);
      expect(store.inspections, isEmpty);
      await tester.tap(find.text('Cancel').hitTestable());
      await tester.pumpAndSettle();
      expect(store.inspections, isEmpty);
      await tester.tap(find.text('Record door inspection'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm inspection'));
      await tester.pumpAndSettle();
      expect(store.inspections, [('ABC', 'timed-out-session')]);
      expect(find.text('Record door inspection'), findsNothing);
    },
  );

  testWidgets(
    'admin selects and reviews destination before assigning, with narrow layout',
    (tester) async {
      final store = await open(tester, narrow: true);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Campus entrance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('From: Taman ABC - DEMO (ABC)'), findsOneWidget);
      expect(find.text('To: Campus entrance (NEW)'), findsOneWidget);
      expect(store.assignments, isEmpty);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Confirm assignment'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm assignment'));
      await tester.pumpAndSettle();
      expect(store.assignments, [('device', 'ABC', 'NEW')]);
      expect(find.text('Manage device'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'an unconfirmed or rejected result requires reload before another assignment',
    (tester) async {
      final store = await open(tester);
      store.failure = const SmartBinAdminException(
        'Finish or cancel outstanding collections for both bins first.',
      );
      await tester.tap(find.text('Campus entrance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm assignment'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Finish or cancel outstanding collections for both bins first.',
        ),
        findsOneWidget,
      );
      expect(find.text('Confirm assignment'), findsNothing);
      expect(store.assignments, hasLength(1));
      await tester.tap(find.text('Reload device details'));
      await tester.pumpAndSettle();
      expect(find.text('Campus entrance'), findsOneWidget);
      expect(store.searches, hasLength(2));
    },
  );
  testWidgets(
    'account changes hide device details during an in-flight assignment',
    (tester) async {
      final store = await open(tester);
      store.waiting = Completer<void>();
      await tester.tap(find.text('Campus entrance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm assignment'));
      await tester.pump();
      store.userId = null;
      store.auth.add(null);
      await tester.pumpAndSettle();
      expect(find.text('FYP USB station / COM7'), findsNothing);
      expect(
        find.textContaining('Administrator access changed'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('dialog-cancel')))
            .onPressed,
        isNotNull,
      );
      store.waiting!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Manage device'), findsOneWidget);
    },
  );
  testWidgets('bins without devices explain where reassignment starts', (
    tester,
  ) async {
    await open(tester, noDevice: true);
    expect(find.text('No device is assigned to this bin.'), findsOneWidget);
    expect(find.text('Continue'), findsNothing);
  });
  testWidgets('destination search reaches the device store', (tester) async {
    final store = await open(tester);
    await tester.enterText(find.byType(TextField), 'Campus');
    await tester.tap(find.byTooltip('Search bins'));
    await tester.pumpAndSettle();
    expect(store.searches.last, ('Campus', 0));
  });
  testWidgets('bin actions open the connected device-management flow', (
    tester,
  ) async {
    final bins = MemorySmartBinAdminStore(), devices = _Store();
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      await bins.close();
      await devices.auth.close();
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: AdminSmartBinsPage(
            store: bins,
            deviceStore: devices,
            clearanceStore: CollectorClearanceFixture(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Bin actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage device'));
    await tester.pumpAndSettle();
    expect(find.text('FYP USB station / COM7'), findsOneWidget);
  });

  group('device API', () {
    late SupabaseClient client;
    late SupabaseSmartBinDeviceStore store;
    late List<http.Request> requests;
    Object? response;
    String? failCode;
    Completer<void>? wait;
    setUp(() async {
      requests = [];
      response = null;
      failCode = null;
      wait = null;
      String part(Object v) =>
          base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
      const id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
      final token =
          '${part({'alg': 'HS256'})}.${part({'sub': id, 'role': 'authenticated', 'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
      client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((r) async {
          requests.add(r);
          final path = r.url.pathSegments.last;
          if (path == 'token') {
            return http.Response(
              jsonEncode({
                'access_token': token,
                'refresh_token': 'test-refresh',
                'token_type': 'bearer',
                'expires_in': 3600,
                'user': {
                  'id': id,
                  'email': 'admin@example.com',
                  'app_metadata': {},
                  'user_metadata': {},
                  'created_at': '2026-01-01T00:00:00Z',
                },
              }),
              200,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path == 'logout') {
            return http.Response(
              '{}',
              200,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }
          if (wait != null) await wait!.future;
          if (failCode != null) {
            return http.Response(
              jsonEncode({'code': failCode, 'message': 'Fixture error'}),
              400,
              request: r,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode(response),
            200,
            request: r,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      store = SupabaseSmartBinDeviceStore(client);
      await client.auth.signInWithPassword(
        email: 'admin@example.com',
        password: 'test-only',
      );
    });
    tearDown(() async {
      await client.dispose();
    });
    test(
      'assignment uses only identifiers and confirms the exact destination',
      () async {
        response = {'device_id': 'device', 'from_bin': 'ABC', 'to_bin': 'NEW'};
        await store.assign(deviceId: 'device', from: 'ABC', to: 'NEW');
        expect(jsonDecode(requests.last.body), {
          'p_device_id': 'device',
          'p_from_bin': 'ABC',
          'p_to_bin': 'NEW',
          'p_station_stopped': true,
          'p_hardware_checked': true,
        });
        response = {
          'device_id': 'device',
          'from_bin': 'ABC',
          'to_bin': 'WRONG',
        };
        await expectLater(
          store.assign(deviceId: 'device', from: 'ABC', to: 'NEW'),
          throwsA(isA<SmartBinAdminException>()),
        );
      },
    );
    test('missing backend and locking failures give useful errors', () async {
      failCode = 'PGRST202';
      await expectLater(
        store.load('ABC'),
        throwsA(
          isA<SmartBinAdminException>().having(
            (e) => e.message,
            'message',
            contains('database update'),
          ),
        ),
      );
      failCode = '55P03';
      await expectLater(
        store.assign(deviceId: 'd', from: 'ABC', to: 'NEW'),
        throwsA(
          isA<SmartBinAdminException>().having(
            (e) => e.message,
            'message',
            contains('busy'),
          ),
        ),
      );
    });
    test(
      'incomplete device metadata never appears as an unassigned device',
      () async {
        response = {
          'bin_code': 'ABC',
          'device': {'label': 'Incomplete'},
          'targets': [],
        };
        await expectLater(
          store.load('ABC'),
          throwsA(isA<SmartBinAdminException>()),
        );
        response = {
          'bin_code': 'ABC',
          'device': null,
          'targets': [
            {
              'bin_code': 'ABC',
              'location_name': 'Source',
              'address': 'Source address',
            },
          ],
        };
        await expectLater(
          store.load('ABC'),
          throwsA(isA<SmartBinAdminException>()),
        );
      },
    );
    test('signed-out and changed-account responses are rejected', () async {
      response = {'device_id': 'device', 'from_bin': 'ABC', 'to_bin': 'NEW'};
      wait = Completer<void>();
      final task = store.assign(deviceId: 'device', from: 'ABC', to: 'NEW');
      final expected = expectLater(
        task,
        throwsA(
          isA<SmartBinAdminException>().having(
            (e) => e.accessDenied,
            'accessDenied',
            true,
          ),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      await client.auth.signOut();
      wait!.complete();
      await expected;
      final count = requests.length;
      await expectLater(
        store.load('ABC'),
        throwsA(isA<SmartBinAdminException>()),
      );
      expect(requests, hasLength(count));
    });
  });
}
