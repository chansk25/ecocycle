import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/models/app_models.dart';

import 'package:ecocycle/src/services/notification_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// The Supabase transport accepts this transitive SDK type; no real socket is opened.
// ignore: depend_on_referenced_packages
import 'package:web_socket_channel/web_socket_channel.dart';

import 'auth_service_test.dart' show session, accountId;

class _Socket implements WebSocketChannel {
  final incoming = StreamController<dynamic>();
  @override
  Stream<dynamic> get stream => incoming.stream;
  @override
  Future<void> get ready async {}
  @override
  late final WebSocketSink sink = _Sink(incoming);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Sink implements WebSocketSink {
  _Sink(this.incoming);
  final StreamController<dynamic> incoming;
  @override
  void add(dynamic data) {}
  @override
  Future<void> close([int? closeCode, String? closeReason]) => incoming.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  test(
    'collector syncs general reminders only; customers and admins sync both',
    () async {
      final calls = <String>[];
      final client = SupabaseClient(
        'https://notifications.invalid',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        httpClient: MockClient((request) async {
          final token = request.url.path.endsWith('/token');
          if (!token) calls.add(request.url.pathSegments.last);
          return http.Response(
            jsonEncode(token ? session() : null),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'staff@example.com',
        password: 'TestPass9',
      );
      for (final role in LoginRole.values) {
        calls.clear();
        await SupabaseNotificationStore(client, role: role).syncReminders();
        expect(calls, [
          'sync_my_notifications',
          if (role != LoginRole.collector) 'sync_smart_bin_notifications',
        ]);
      }
    },
  );

  test(
    'Notification stream selects the newest 100 for the signed-in user',
    () async {
      final requests = <http.Request>[];
      final client = SupabaseClient(
        'https://notifications.invalid',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
        realtimeClientOptions: RealtimeClientOptions(
          transport: (_, _) => _Socket(),
          disconnectOnEmptyChannelsAfter: Duration.zero,
        ),
        httpClient: MockClient((request) async {
          requests.add(request);
          Object body;
          if (request.url.path.endsWith('/token')) {
            body = session();
          } else {
            final query = request.url.queryParameters;
            final rows = List.generate(
              105,
              (i) => {
                'notification_id': 'notice-$i',
                'category': 'collection',
                'event_key': 'booking_received',
                'title': 'Pickup $i',
                'body': 'Update',
                'created_at': DateTime.utc(
                  2026,
                  1,
                  1,
                ).add(Duration(minutes: i)).toIso8601String(),
              },
            );
            final ordered = query['order']!.contains('desc')
                ? rows.reversed
                : rows;
            body = ordered.take(int.parse(query['limit']!)).toList();
          }
          return http.Response(
            jsonEncode(body),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(client.dispose);
      await client.auth.signInWithPassword(
        email: 'customer@example.com',
        password: 'TestPass9',
      );
      final rows = await SupabaseNotificationStore(client).watch().first;
      final query = requests.last.url.queryParameters;
      expect(query['recipient_id'], 'eq.$accountId');
      expect(query['order'], startsWith('created_at.desc'));
      expect(query['limit'], '100');
      expect(rows, hasLength(100));
      expect(rows.first.id, 'notice-104');
      expect(rows.last.id, 'notice-5');
    },
  );
}
