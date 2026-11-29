import 'dart:async';
import 'dart:convert';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/services/smart_bin_disposal_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/smart_bin_fixtures.dart';

class Fixture {
  static const userId = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  final now = DateTime.now().toUtc();
  final requests = <http.Request>[];
  String? missing;
  String? issuedCategory;
  Map<String, dynamic>? record;
  List<Map<String, dynamic>> rewardRows = [];
  Map<String, dynamic> stationResponse = {
    'ok': true,
    'stage': 'ready',
    'photo_base64': null,
  };
  String missingCode = 'PGRST202';
  Completer<void>? pendingHistory;
  Object? acceptedItemsResponse = ['phone_charger', 'computer_mouse'];
  String get token {
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': userId, 'role': 'authenticated', 'exp': now.millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path.split('/').last;
      if (path == missing) {
        return http.Response(
          jsonEncode({'code': missingCode, 'message': 'Backend absent'}),
          404,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      Object? body;
      switch (path) {
        case 'token':
          body = {
            'access_token': token,
            'refresh_token': 'refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': userId,
              'email': 'alice@example.com',
              'aud': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-10-01T00:00:00Z',
            },
          };
        case 'customer':
          body = [
            {'customer_id': customerId},
          ];
        case 'smart_bin':
          body = [binRow(now)];
        case 'get_smart_bin_accepted_items':
          body = acceptedItemsResponse;
        case 'qr_code_session':
          body = [sessionRow(now)];
        case 'my_smart_bin_tray_recoveries':
          body = [];
        case 'my_smart_bin_disposal_points':
          body = rewardRows;
          break;
        case 'disposal_record':
          if (pendingHistory != null) await pendingHistory!.future;
          body = [record ?? disposalRow(now)];
        case 'create_smart_bin_qr_session':
          body = {
            ...sessionRow(now, category: issuedCategory)..remove('customer_id'),
            'auto_detect_item': issuedCategory == null,
            'server_time': now.toIso8601String(),
            'qr_payload': qrPayload,
          };
        case 'cancel_smart_bin_qr_session':
        case 'logout':
          body = null;
        case 'smart_bin_station_state':
        case 'smart_bin_station_request':
        case 'end_unreceived_tray_attempt':
        case 'submit_tray_result_review':
          body = stationResponse;
        default:
          throw StateError('Unexpected $path');
      }
      return http.Response(
        jsonEncode(body),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  Future<void> signIn() async {
    await client.auth.signInWithPassword(
      email: 'alice@example.com',
      password: 'test-only',
    );
  }
}

void main() {
  late Fixture fixture;
  late SupabaseSmartBinDisposalStore store;
  setUp(() {
    fixture = Fixture();
    store = SupabaseSmartBinDisposalStore(fixture.client);
  });
  tearDown(() async {
    await fixture.client.dispose();
  });

  test(
    'history distinguishes zero ledger points, reversals and missing data',
    () async {
      await fixture.signIn();
      final id = disposalRow(fixture.now)['disposal_id'];
      fixture.rewardRows = [
        {'disposal_id': id, 'awarded_points': 20, 'reversed_points': 5},
      ];
      final awarded = (await store.load()).records.single;
      expect(
        (awarded.rewardPointsAwarded, awarded.rewardPointsReversed),
        (20, 5),
      );
      fixture.rewardRows = [
        {'disposal_id': id, 'awarded_points': 0, 'reversed_points': 0},
      ];
      final zero = (await store.load()).records.single;
      expect(zero.rewardPointsAwarded, 0);
      fixture.missing = 'my_smart_bin_disposal_points';
      final unavailable = (await store.load()).records.single;
      expect(unavailable.rewardPointsAwarded, isNull);
    },
  );

  test(
    'all reads and RPCs require authentication before network access',
    () async {
      for (final call in <Future<Object?> Function()>[
        store.bins,
        store.acceptedItems,
        store.load,
        () => store.create(binCode),
        () => store.cancel(sessionId),
        () => store.detail(disposalId),
        () => store.stationState(sessionId, includePhoto: true),
        () => store.endTrayAttempt(sessionId),
        () => store.submitTrayReview(sessionId),
        () => store.requestStationAction(sessionId, 'capture', 'request-id'),
      ]) {
        await expectLater(call(), throwsA(isA<DisposalException>()));
      }
      expect(fixture.requests, isEmpty);
    },
  );

  test(
    'accepted items use the protected read RPC without customer or bin parameters',
    () async {
      await fixture.signIn();
      expect(await store.acceptedItems(), ['phone_charger', 'computer_mouse']);
      final request = fixture.requests.last;
      expect(request.url.path, '/rest/v1/rpc/get_smart_bin_accepted_items');
      expect(jsonDecode(request.body), isEmpty);
    },
  );
  test(
    'malformed accepted-item responses are rejected rather than using a fixed list',
    () async {
      await fixture.signIn();
      fixture.acceptedItemsResponse = {
        'items': ['usb_cable'],
      };
      await expectLater(
        store.acceptedItems(),
        throwsA(isA<DisposalException>()),
      );
    },
  );
  test(
    'user session reads private photo state and sends idempotent actions via RPCs',
    () async {
      await fixture.signIn();
      fixture.stationResponse = {
        'ok': true,
        'stage': 'photo_ready',
        'photo_base64': base64Encode([255, 216, 255, 217]),
      };
      final state = await store.stationState(sessionId, includePhoto: true);
      expect(state.stage, StationStage.itemUncertain);
      expect(state.photo, orderedEquals([255, 216, 255, 217]));
      expect(jsonDecode(fixture.requests.last.body), {
        'p_qr_session_id': sessionId,
        'p_include_photo': true,
        'p_include_timeout': true,
      });
      fixture.stationResponse = {
        'ok': true,
        'stage': 'tray_requested',
        'photo_base64': null,
      };
      await store.requestStationAction(
        sessionId,
        'open_tray',
        'persistent-request',
      );
      final command = fixture.requests.last;
      expect(command.url.path, endsWith('/rpc/smart_bin_station_request'));
      expect(command.headers['authorization'], 'Bearer ${fixture.token}');
      expect(jsonDecode(command.body), {
        'p_qr_session_id': sessionId,
        'p_kind': 'open_tray',
        'p_request_id': 'persistent-request',
      });
      fixture.stationResponse = {'ok': false, 'code': 'session_closed'};
      await expectLater(
        store.stationState(sessionId, includePhoto: false),
        throwsA(isA<DisposalException>()),
      );
    },
  );

  test('station receipt requires recorded points and a disposal reference', () {
    final row = {
      'stage': 'mouse_rewarded',
      'points': 100,
      'disposal_id': disposalId,
    };
    expect(DisposalStationState.fromMap(row).points, 100);
    final pending = DisposalStationState.fromMap({
      ...row,
      'stage': 'mouse_pending',
      'points': 0,
      'pending_reason': 'tray_uncertain',
    });
    expect(pending.pendingReason, 'tray_uncertain');
    for (final change in [
      {'points': null},
      {'points': -1},
      {'disposal_id': ''},
      {'stage': 'mouse_pending'},
    ]) {
      expect(
        () => DisposalStationState.fromMap({...row, ...change}),
        throwsFormatException,
      );
    }
  });

  test(
    'intake RPC uses the reviewed capture for a tray command and reads retrieval flags',
    () async {
      await fixture.signIn();
      fixture.stationResponse = {
        'ok': true,
        'stage': 'intake_open',
        'intake_enabled': true,
        'retrieval_only': true,
      };
      final result = await store.requestStationAction(
        sessionId,
        'open_intake',
        'open-key',
      );
      expect(result.stage, StationStage.intakeOpen);
      expect(result.intakeEnabled, isTrue);
      expect(result.retrievalOnly, isTrue);
      expect(result.canRetrieve, isFalse);
      expect(jsonDecode(fixture.requests.last.body), {
        'p_qr_session_id': sessionId,
        'p_kind': 'open_intake',
        'p_request_id': 'open-key',
      });
      fixture.stationResponse = {
        'ok': true,
        'stage': 'tray_requested',
        'intake_enabled': true,
      };
      await store.requestStationAction(
        sessionId,
        'open_tray',
        'tray-key',
        captureId: 'matched-photo',
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_qr_session_id': sessionId,
        'p_kind': 'open_tray',
        'p_request_id': 'tray-key',
        'p_capture_id': 'matched-photo',
      });
    },
  );

  test(
    'recovery RPCs target only the QR and parse the server outcome',
    () async {
      await fixture.signIn();
      fixture.stationResponse = {'ok': true, 'stage': 'tray_attempt_ended'};
      expect(
        (await store.endTrayAttempt(sessionId)).stage,
        StationStage.trayAttemptEnded,
      );
      expect(
        fixture.requests.last.url.path,
        endsWith('/rpc/end_unreceived_tray_attempt'),
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_qr_session_id': sessionId,
      });
      fixture.stationResponse = {
        'ok': true,
        'stage': 'review_pending',
        'disposal_id': disposalId,
        'points': 0,
        'pending_reason': 'tray_result_missing',
      };
      final state = await store.submitTrayReview(sessionId);
      expect(state.stage, StationStage.reviewPending);
      expect(state.points, 0);
      expect(
        fixture.requests.last.url.path,
        endsWith('/rpc/submit_tray_result_review'),
      );
      expect(jsonDecode(fixture.requests.last.body), {
        'p_qr_session_id': sessionId,
      });
    },
  );

  test(
    'history and detail resolve customer through Auth user, never supplied identity',
    () async {
      await fixture.signIn();
      final snapshot = await store.load();
      final detail = await store.detail(disposalId);
      expect(snapshot.customerId, customerId);
      expect(detail!.customerId, customerId);
      expect(detail.qrSessionId, sessionId);
      expect(detail.itemType, 'unclassified');
      expect(detail.recordedByDeviceId, 'device');
      expect(detail.deviceEventId, 'event');
      final customerReads = fixture.requests.where(
        (r) => r.url.path.endsWith('/customer'),
      );
      for (final request in customerReads) {
        expect(request.url.queryParameters['user_id'], 'eq.${Fixture.userId}');
        expect(request.url.queryParameters['customer_status'], 'eq.active');
      }
      final records = fixture.requests
          .where((r) => r.url.path.endsWith('/disposal_record'))
          .toList();
      for (final request in records) {
        expect(request.url.queryParameters['customer_id'], 'eq.$customerId');
        expect(request.method, 'GET');
      }
      expect(records.last.url.queryParameters['disposal_id'], 'eq.$disposalId');
      expect(records.first.url.queryParameters['limit'], '31');
    },
  );

  test(
    'submitted review remains identifiable in history and detail after another QR',
    () async {
      await fixture.signIn();
      fixture.record = {
        ...disposalRow(fixture.now),
        'qr_session_id': 'previous-session',
        'item_type': 'computer_mouse',
        'qr_code_session': {'failure_reason': 'tray_result_review'},
      };
      final snapshot = await store.load();
      final detail = await store.detail(disposalId);
      expect(snapshot.records.single.statusLabel, 'Pending review');
      expect(detail!.statusLabel, 'Pending review');
      expect(snapshot.session!.qrSessionId, isNot(detail.qrSessionId));
      for (final request in fixture.requests.where(
        (r) => r.url.path.endsWith('/disposal_record'),
      )) {
        expect(
          request.url.queryParameters['select'],
          contains('failure_reason'),
        );
      }
    },
  );

  test(
    'creation binds the bin to an automatic QR and cancellation uses its session ID',
    () async {
      await fixture.signIn();
      final qr = await store.create(binCode);
      expect(qr.payload, qrPayload);
      expect(qr.session.customerId, customerId);
      expect(qr.session.declaredCategory, isNull);
      await store.cancel(sessionId);
      final rpc = fixture.requests
          .where((r) => r.url.path.contains('/rpc/'))
          .toList();
      expect(rpc.length, 2);
      expect(jsonDecode(rpc[0].body), {
        'p_bin_code': binCode,
        'p_declared_category': null,
      });
      expect(jsonDecode(rpc[1].body), {'p_qr_session_id': sessionId});
      expect(
        rpc.every(
          (r) => r.headers['authorization'] == 'Bearer ${fixture.token}',
        ),
        isTrue,
      );
    },
  );

  test(
    'a QR response with a declared item cannot be displayed as automatic',
    () async {
      await fixture.signIn();
      for (final category in ['phone_charger', 'computer_mouse']) {
        fixture.issuedCategory = category;
        await expectLater(
          store.create(binCode),
          throwsA(isA<DisposalException>()),
        );
      }
    },
  );

  test(
    'all merged bin and location attributes are read without a join',
    () async {
      await fixture.signIn();
      final bin = (await store.bins()).single;
      expect(bin.binCode, 'SB-JHR-001');
      expect(bin.location.locationName, 'Community Hall');
      expect(bin.lastUpdated, fixture.now);
      expect(bin.fillLevel, 40);
      final select = fixture.requests.last.url.queryParameters['select']!;
      expect(select, contains('location_name'));
      expect(select, isNot(contains('operating_status')));
      expect(select, isNot(contains('(')));
    },
  );

  test(
    'missing RPC stays an error, with an actionable deployment message',
    () async {
      await fixture.signIn();
      fixture.missing = 'create_smart_bin_qr_session';
      try {
        await store.create(binCode);
        fail('Must not invent a QR');
      } catch (error) {
        expect(disposalErrorMessage(error), contains('not available yet'));
      }
    },
  );

  for (final code in ['42703', 'PGRST204']) {
    test(
      'missing merged columns $code show a setup error instead of invented bins',
      () async {
        await fixture.signIn();
        fixture.missing = 'smart_bin';
        fixture.missingCode = code;
        try {
          await store.bins();
          fail('Expected a backend setup error');
        } catch (error) {
          expect(disposalErrorMessage(error), contains('not available yet'));
        }
      },
    );
  }

  test('late history response is rejected after logout', () async {
    await fixture.signIn();
    fixture.pendingHistory = Completer<void>();
    final loading = store.load();
    final rejected = expectLater(loading, throwsA(isA<DisposalException>()));
    while (!fixture.requests.any(
      (r) => r.url.path.endsWith('/disposal_record'),
    )) {
      await Future<void>.delayed(Duration.zero);
    }
    await fixture.client.auth.signOut(scope: SignOutScope.local);
    fixture.pendingHistory!.complete();
    await rejected;
  });

  test('backend errors are translated without exposing database details', () {
    for (final (message, expected) in [
      ('QR creation rate limit reached. Try again later.', '5 seconds'),
      ('Bin device is offline.', 'unavailable'),
      ('A disposal is already in progress.', 'already in progress'),
      ('No cancellable session.', 'can no longer be cancelled'),
      ('secret database detail', 'Could not confirm'),
    ]) {
      expect(
        disposalErrorMessage(PostgrestException(message: message)),
        contains(expected),
      );
    }
    expect(
      disposalErrorMessage(
        const PostgrestException(message: 'private', code: '42501'),
      ),
      contains('Access was denied'),
    );
  });
}
