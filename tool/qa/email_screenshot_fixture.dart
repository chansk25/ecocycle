// ignore_for_file: unused_import
// Mock HTTP responses for rendered screenshots; no email is sent.
import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/screens/admin/admin_notifications_page.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/widgets/notification_email_admin_panel.dart';
import 'package:flutter/material.dart';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../test/auth_service_test.dart' show session;

Map<String, dynamic> delivery(String id, String status, {String? error}) => {
  'delivery_id': id,
  'recipient_email': '$id@example.com',
  'delivery_status': status,
  'attempt_count': status == 'pending' ? 0 : 2,
  'last_error': error,
  'sent_at': status == 'sent' ? '2026-11-02T03:00:00Z' : null,
};

class ShotEmailFixture {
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
