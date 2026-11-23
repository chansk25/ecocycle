import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/admin/admin_notifications_page.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/widgets/notification_email_admin_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_service_test.dart' show session;

Map<String, dynamic> delivery(String id, String status, {String? error}) => {
  'delivery_id': id,
  'recipient_email': '$id@example.com',
  'delivery_status': status,
  'attempt_count': status == 'pending' ? 0 : 2,
  'last_error': error,
  'sent_at': status == 'sent' ? '2026-11-02T03:00:00Z' : null,
};

class _Fixture {
  final requests = <http.Request>[];
  List<Map<String, dynamic>> rows = [delivery('failed-1', 'failed')];
  bool owner = false;
  bool ownerFails = false;
  bool readFails = false;
  Completer<void>? readWait;
  Completer<void>? retryWait;
  int functionStatus = 200;
  Object functionBody = {'processed': 0, 'deliveries': []};
  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      Object? body;
      var status = 200;
      if (request.url.path.endsWith('/notification_email_delivery')) {
        await readWait?.future;
        if (readFails) {
          status = 404;
          body = {'code': 'PGRST205', 'message': 'Table missing'};
        } else {
          body = rows;
        }
      } else if (request.url.path.endsWith('/is_owner_admin')) {
        status = ownerFails ? 403 : 200;
        body = ownerFails ? {'message': 'Owner lookup unavailable'} : owner;
      } else if (request.url.path.endsWith('/admin_retry_notification_email')) {
        await retryWait?.future;
        final params = jsonDecode(request.body) as Map;
        rows = [
          for (final row in rows)
            if (row['delivery_id'] == params['p_delivery_id'])
              {
                ...row,
                'delivery_status': 'pending',
                'last_error': null,
                'attempt_count': 0,
              }
            else
              row,
        ];
      } else if (request.url.path.endsWith('/notification-email')) {
        body = functionBody;
        status = functionStatus;
      } else {
        throw StateError('Unexpected request ${request.url.path}');
      }
      return http.Response(
        jsonEncode(body),
        status,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );

  Future<void> signIn() async => client.auth.recoverSession(
    jsonEncode({
      ...session(),
      'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
    }),
  );

  Iterable<http.Request> get retries => requests.where(
    (r) => r.url.path.endsWith('/admin_retry_notification_email'),
  );
  Iterable<http.Request> get sends =>
      requests.where((r) => r.url.path.endsWith('/notification-email'));
}

class _InjectedNotifications implements NotificationStore {
  @override
  Future<int> audienceCount(String audience) async => 0;
  @override
  Future<List<Announcement>> loadAnnouncements() async => [];
  @override
  Future<List<NotificationSetting>> loadSettings() async => [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  _Fixture fixture, {
  double width = 760,
}) async {
  tester.view.physicalSize = Size(width, 1800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(() => tester.runAsync(fixture.client.dispose));
  await tester.runAsync(fixture.signIn);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: NotificationEmailAdminPanel(client: fixture.client),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

// FunctionsClient encodes/decodes JSON on a real isolate. Let that work
// finish on the real event loop instead of advancing the widget fake clock.
Future<void> _requestTestEmail(WidgetTester tester) async {
  await tester.runAsync(() async {
    await tester.tap(find.byKey(const Key('send-test-email')));
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    do {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump();
    } while (find.byKey(const Key('email-test-result')).evaluate().isEmpty &&
        DateTime.now().isBefore(deadline));
  });
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('reads newest 20 metadata rows and only failed/unknown can retry', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..rows = [
        delivery(
          'failed-1',
          'failed',
          error: 'SMTP rejected the message or connection.',
        ),
        delivery('unknown-1', 'delivery_unknown'),
        delivery('pending-1', 'pending'),
        delivery('sending-1', 'sending'),
        delivery('sent-1', 'sent'),
        delivery('skipped-1', 'skipped'),
      ];
    await _pump(tester, fixture);
    final read = fixture.requests.firstWhere(
      (r) => r.url.path.endsWith('/notification_email_delivery'),
    );
    expect(read.method, 'GET');
    expect(read.url.queryParameters['limit'], '20');
    expect(read.url.queryParameters['order'], 'created_at.desc.nullslast');
    expect(
      read.url.queryParameters['select'],
      'delivery_id,recipient_email,delivery_status,attempt_count,last_error,sent_at',
    );
    expect(
      find.text('Retry email'),
      findsNWidgets(2),
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((widget) => widget.data)
          .join('\n'),
    );
    expect(find.text('Delivery unknown'), findsOneWidget);
    expect(find.text('Sent'), findsNothing);
    await tester.ensureVisible(find.text('View all'));
    await tester.tap(find.text('View all'));
    await tester.pumpAndSettle();
    expect(find.text('Sent'), findsOneWidget);
    expect(find.textContaining('Attempts: 2'), findsNWidgets(5));
    expect(find.textContaining('Sent 2 Nov 2026'), findsOneWidget);
    expect(find.byKey(const Key('send-test-email')), findsNothing);
    expect(
      find.textContaining('automatically about every minute'),
      findsOneWidget,
    );
  });

  testWidgets(
    'failed retry sends false confirmation and blocks repeated clicks',
    (tester) async {
      final fixture = _Fixture()..retryWait = Completer();
      await _pump(tester, fixture);
      final retry = find.byKey(const ValueKey('retry-email-failed-1'));
      await tester.tap(retry);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(retry).onPressed, isNull);
      expect(find.text('Retrying…'), findsOneWidget);
      expect(fixture.retries, hasLength(1));
      expect(jsonDecode(fixture.retries.single.body), {
        'p_delivery_id': 'failed-1',
        'p_confirm_unknown': false,
      });
      fixture.retryWait!.complete();
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      expect(find.textContaining('Retry queued.'), findsOneWidget);
      expect(find.text('Retry email'), findsNothing);
      expect(fixture.sends, isEmpty);
    },
  );

  testWidgets(
    'unknown retry requires checking Gmail Sent and accepting duplicate risk',
    (tester) async {
      final fixture = _Fixture()
        ..rows = [delivery('unknown-1', 'delivery_unknown')];
      await _pump(tester, fixture);
      await tester.tap(find.byKey(const ValueKey('retry-email-unknown-1')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final confirm = find.byKey(const Key('confirm-email-retry'));
      expect(find.text('Check Gmail Sent before retrying'), findsOneWidget);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.byKey(const Key('email-checked-gmail-sent')));
      await tester.pump();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      expect(fixture.retries, isEmpty);
      await tester.tap(find.byKey(const Key('email-accept-duplicate')));
      await tester.pump();
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(jsonDecode(fixture.retries.single.body), {
        'p_delivery_id': 'unknown-1',
        'p_confirm_unknown': true,
      });
    },
  );

  testWidgets('cancelling unknown delivery retry sends no request', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..rows = [delivery('unknown-1', 'delivery_unknown')];
    await _pump(tester, fixture);
    await tester.tap(find.byKey(const ValueKey('retry-email-unknown-1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(fixture.retries, isEmpty);
    expect(find.text('Retry email'), findsOneWidget);
  });

  testWidgets(
    'only RPC owner can invoke test email and does not claim it was sent',
    (tester) async {
      final fixture = _Fixture()..owner = true;
      await _pump(tester, fixture);
      await _requestTestEmail(tester);
      expect(
        fixture.requests.where((r) => r.url.path.endsWith('/is_owner_admin')),
        isNotEmpty,
      );
      expect(jsonDecode(fixture.sends.single.body), {'mode': 'test'});
      expect(
        fixture.sends.single.headers['authorization'],
        startsWith('Bearer '),
      );
      expect(
        fixture.sends.single.headers.containsKey('x-notification-worker-key'),
        isFalse,
      );
      expect(
        find.textContaining('Test email requested for your account.'),
        findsOneWidget,
      );
      expect(find.text('Test email sent'), findsNothing);
    },
  );

  testWidgets(
    'configuration failures are plain and never expose credential text',
    (tester) async {
      final fixture = _Fixture()
        ..owner = true
        ..rows = [
          delivery(
            'failed-1',
            'failed',
            error: 'SMTP authentication failed password=PRIVATE-SMTP-VALUE',
          ),
        ]
        ..functionStatus = 503
        ..functionBody = {
          'error':
              'Add NOTIFICATION_SMTP_PASSWORD=PRIVATE-SMTP-VALUE in Edge Function Secrets.',
        };
      await _pump(tester, fixture, width: 390);
      expect(find.textContaining('PRIVATE-SMTP-VALUE'), findsNothing);
      expect(find.textContaining('Gmail rejected'), findsOneWidget);
      await _requestTestEmail(tester);
      expect(
        find.textContaining('Email configuration is incomplete.'),
        findsOneWidget,
      );
      expect(find.textContaining('PRIVATE-SMTP-VALUE'), findsNothing);
      expect(find.textContaining('Test email requested'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('batch failed or unknown delivery is never reported as sent', (
    tester,
  ) async {
    final fixture = _Fixture()
      ..owner = true
      ..functionBody = {
        'processed': 1,
        'deliveries': [
          {'delivery_id': 'failed-1', 'status': 'delivery_unknown'},
        ],
      };
    await _pump(tester, fixture);
    await _requestTestEmail(tester);
    expect(
      find.textContaining('failed or unconfirmed delivery'),
      findsOneWidget,
    );
    expect(find.textContaining('Test email requested'), findsNothing);
  });

  testWidgets(
    'failed owner lookup hides test action without hiding delivery rows',
    (tester) async {
      final fixture = _Fixture()..ownerFails = true;
      await _pump(tester, fixture);
      expect(find.byKey(const Key('send-test-email')), findsNothing);
      expect(find.text('failed-1@example.com'), findsOneWidget);
      expect(
        find.textContaining('Owner access could not be checked.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'refresh retains rows and shows migration failure without double requests',
    (tester) async {
      final fixture = _Fixture();
      await _pump(tester, fixture);
      fixture.readWait = Completer();
      fixture.readFails = true;
      final refresh = find.byKey(const Key('refresh-email-deliveries'));
      await tester.tap(refresh);
      await tester.pump();
      expect(find.text('failed-1@example.com'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(tester.widget<IconButton>(refresh).onPressed, isNull);
      expect(
        fixture.requests.where(
          (r) => r.url.path.endsWith('/notification_email_delivery'),
        ),
        hasLength(2),
      );
      fixture.readWait!.complete();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Email delivery setup is missing.'),
        findsOneWidget,
      );
      expect(find.text('failed-1@example.com'), findsOneWidget);
    },
  );

  testWidgets(
    'notification page with injected store never mounts live email panel',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AdminNotificationsPage(store: _InjectedNotifications()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NotificationEmailAdminPanel), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
