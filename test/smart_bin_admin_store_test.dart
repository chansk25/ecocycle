import 'dart:async';
import 'dart:convert';
import 'package:ecocycle/src/services/smart_bin_admin_store.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/models/smart_bin_admin_disposal.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/smart_bin_fixtures.dart';

class _Fixture {
  final now = DateTime.now().toUtc();
  final requests = <http.Request>[];
  String? role = 'admin', failure;
  String failureCode = '42P01';
  int recordCount = 1;
  int binCount = 1;
  DateTime? connectedUntil;
  bool lifecycleInstalled = false;
  bool sortingInstalled = false;
  bool disposalBrowseInstalled = true;
  Object? disposalBrowseResponse;
  bool canDelete = false;
  Object? lifecycleResponse;
  Object? connectionResponse;
  Object? registrationResponse = 'SB-0001';
  Completer<void>? blockedRegistration;
  Completer<void>? blocked;
  Completer<void>? blockedConnections;
  static const user = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
  String get token {
    String part(Object v) =>
        base64Url.encode(utf8.encode(jsonEncode(v))).replaceAll('=', '');
    return '${part({'alg': 'HS256'})}.${part({'sub': user, 'role': 'authenticated', 'exp': now.millisecondsSinceEpoch ~/ 1000 + 3600})}.test';
  }

  late final client = SupabaseClient(
    'https://example.supabase.co',
    'test-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient((request) async {
      requests.add(request);
      final path = request.url.path.split('/').last;
      if (path == failure) {
        return http.Response(
          jsonEncode({'code': failureCode, 'message': 'Missing test backend'}),
          404,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }
      Object? value;
      switch (path) {
        case 'token':
          value = {
            'access_token': token,
            'refresh_token': 'test-refresh',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': user,
              'email': 'admin@example.com',
              'app_metadata': {},
              'user_metadata': {'role': 'admin'},
              'created_at': '2026-01-01T00:00:00Z',
            },
          };
        case 'logout':
          value = null;
        case 'current_app_role':
          value = role;
        case 'smart_bin':
          value = List.generate(
            binCount,
            (i) => {
              ...binRow(now),
              'bin_code': i == 0
                  ? binCode
                  : 'SB-JHR-${(i + 1).toString().padLeft(3, '0')}',
            },
          );
        case 'admin_list_smart_bins':
        case 'admin_list_smart_bins_sorted':
          if (!lifecycleInstalled ||
              (path == 'admin_list_smart_bins_sorted' && !sortingInstalled)) {
            return http.Response(
              jsonEncode({
                'code': 'PGRST202',
                'message': 'Function not installed',
              }),
              404,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          final params = jsonDecode(request.body) as Map;
          value =
              lifecycleResponse ??
              List.generate(
                binCount,
                (i) => {
                  ...binRow(now),
                  'bin_code': i == 0 ? binCode : 'BIN-$i',
                  'archived_at': params['p_status'] == 'archived'
                      ? now.toIso8601String()
                      : null,
                  'can_delete': canDelete,
                },
              );
        case 'admin_smart_bin_connections':
          if (blockedConnections != null) await blockedConnections!.future;
          value =
              connectionResponse ??
              {
                'server_time': now.toIso8601String(),
                'connections': [
                  for (final code
                      in (jsonDecode(request.body) as Map)['p_bin_codes']
                          as List)
                    {
                      'bin_code': code,
                      'connected_until': connectedUntil?.toIso8601String(),
                    },
                ],
              };
        case 'admin_save_smart_bin':
        case 'admin_archive_smart_bin':
        case 'admin_delete_smart_bin':
        case 'admin_restore_smart_bin':
          value = (jsonDecode(request.body) as Map)['p_bin_code'];
        case 'admin_register_smart_bin':
          if (blockedRegistration != null) await blockedRegistration!.future;
          value = registrationResponse;
        case 'qr_code_session':
          if (blocked != null) await blocked!.future;
          value = [
            {
              ...sessionRow(now),
              'smart_bin': {'bin_code': 'SB-JHR-001'},
            },
          ];
        case 'disposal_record':
          if (blocked != null) await blocked!.future;
          value = List.generate(
            recordCount,
            (_) => {
              ...disposalRow(now),
              'smart_bin': {'bin_code': 'SB-JHR-001'},
            },
          );
        case 'admin_list_smart_bin_disposals':
          if (!disposalBrowseInstalled) {
            return http.Response(
              jsonEncode({
                'code': 'PGRST202',
                'message': 'Function not installed',
              }),
              404,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (blocked != null) await blocked!.future;
          value =
              disposalBrowseResponse ??
              List.generate(
                recordCount,
                (_) => {
                  ...disposalRow(now),
                  'customer_name': 'Alex Tan',
                  'location_name': 'Community Hall',
                  'awarded_points': 20,
                  'reversed_points': 0,
                },
              );
        default:
          throw StateError('Unexpected request: $path');
      }
      return http.Response(
        jsonEncode(value),
        200,
        request: request,
        headers: {'content-type': 'application/json'},
      );
    }),
  );
  Future<void> signIn() => client.auth
      .signInWithPassword(email: 'admin@example.com', password: 'test-only')
      .then((_) {});
  Iterable<http.Request> get dataRequests => requests.where(
    (r) => [
      'smart_bin',
      'qr_code_session',
      'disposal_record',
    ].contains(r.url.path.split('/').last),
  );
}

void main() {
  late _Fixture f;
  late SupabaseSmartBinAdminStore store;
  setUp(() {
    f = _Fixture();
    store = SupabaseSmartBinAdminStore(f.client);
  });
  tearDown(() async {
    await f.client.dispose();
  });

  for (final sort in smartBinAdminDisposalSortOptions.keys) {
    test(
      'disposal $sort passes search, date, status and page to the server',
      () async {
        await f.signIn();
        f.recordCount = 26;
        final result = await store.load(
          SmartBinAdminSection.disposals,
          search: ' Alex ',
          status: 'accepted',
          period: '7days',
          sort: sort,
          offset: 25,
        );
        expect(result.rows, hasLength(25));
        expect(result.hasMore, isTrue);
        final call = f.requests.singleWhere(
          (r) => r.url.path.endsWith('admin_list_smart_bin_disposals'),
        );
        expect(jsonDecode(call.body), {
          'p_search': 'Alex',
          'p_status': 'accepted',
          'p_period': '7days',
          'p_sort': sort,
          'p_offset': 25,
        });
        final row = result.rows.first as SmartBinAdminDisposal;
        expect(row.customerName, 'Alex Tan');
        expect(row.locationName, 'Community Hall');
        expect(row.pointsLabel, '20 points awarded');
        expect(row.disposalId, disposalId);
        expect(row.deviceEventId, 'event');
        expect(f.dataRequests, isEmpty);
        expect(
          f.requests.any((r) => r.url.path.endsWith('reward_transaction')),
          isFalse,
        );
      },
    );
  }
  test(
    'missing disposal RPC does not invent empty records or reward totals',
    () async {
      await f.signIn();
      f.disposalBrowseInstalled = false;
      await expectLater(
        store.load(SmartBinAdminSection.disposals, sort: 'recorded_desc'),
        throwsA(
          isA<SmartBinAdminException>().having(
            (e) => e.message,
            'message',
            contains('approved and installed'),
          ),
        ),
      );
      expect(f.dataRequests, isEmpty);
    },
  );
  test('late disposal browsing response is discarded after sign-out', () async {
    await f.signIn();
    f.blocked = Completer<void>();
    final future = store.load(
      SmartBinAdminSection.disposals,
      sort: 'recorded_desc',
    );
    final expected = expectLater(
      future,
      throwsA(isA<SmartBinAdminException>()),
    );
    while (!f.requests.any(
      (r) => r.url.path.endsWith('admin_list_smart_bin_disposals'),
    )) {
      await Future<void>.delayed(Duration.zero);
    }
    await f.client.auth.signOut();
    f.blocked!.complete();
    await expected;
  });
  test('malformed disposal point totals are rejected', () async {
    await f.signIn();
    f.disposalBrowseResponse = [
      {
        ...disposalRow(f.now),
        'customer_name': 'Alex',
        'location_name': 'Hall',
        'awarded_points': null,
        'reversed_points': 0,
      },
    ];
    await expectLater(
      store.load(SmartBinAdminSection.disposals, sort: 'recorded_desc'),
      throwsA(isA<FormatException>()),
    );
  });

  test('late connection metadata is discarded after sign-out', () async {
    await f.signIn();
    f.blockedConnections = Completer<void>();
    final pending = store.load(SmartBinAdminSection.bins);
    final rejected = expectLater(
      pending,
      throwsA(isA<SmartBinAdminException>()),
    );
    while (!f.requests.any(
      (request) => request.url.path.endsWith('admin_smart_bin_connections'),
    )) {
      await Future<void>.delayed(Duration.zero);
    }
    await f.client.auth.signOut(scope: SignOutScope.local);
    f.blockedConnections!.complete();
    await rejected;
  });
  test('empty bin pages do not request connection metadata', () async {
    await f.signIn();
    f.binCount = 0;
    final result = await store.load(SmartBinAdminSection.bins);
    expect(result.rows, isEmpty);
    expect(result.connectionsUnavailable, isFalse);
    expect(
      f.requests.any(
        (request) => request.url.path.endsWith('admin_smart_bin_connections'),
      ),
      isFalse,
    );
  });
  test(
    'old enable backend message asks for the correction instead of hardware updates',
    () {
      expect(
        smartBinAdminError(
          const PostgrestException(
            message:
                'Fresh device telemetry is required before enabling this bin.',
            code: '22023',
          ),
        ),
        'The bin-management update is not installed yet. Please try again after it is installed.',
      );
    },
  );
  test(
    'connection-only enable rejection stays clear without a fill-reading requirement',
    () {
      expect(
        smartBinAdminError(
          const PostgrestException(
            message: 'Connect the ESP32 before enabling this bin.',
            code: '22023',
          ),
        ),
        'No ESP32 connection. Connect the ESP32, then try enabling this bin again.',
      );
    },
  );
  test('anonymous reads are rejected before network access', () async {
    for (final section in SmartBinAdminSection.values) {
      await expectLater(
        store.load(section),
        throwsA(isA<SmartBinAdminException>()),
      );
    }
    expect(f.requests, isEmpty);
  });
  for (final role in <String?>['customer', 'collector', null]) {
    test('server role $role is rejected despite admin user metadata', () async {
      await f.signIn();
      f.role = role;
      await expectLater(
        store.load(SmartBinAdminSection.disposals),
        throwsA(isA<SmartBinAdminException>()),
      );
      expect(f.dataRequests, isEmpty);
    });
  }
  test(
    'reads use existing complete models, owner JWT and public metadata only',
    () async {
      await f.signIn();
      final bins = await store.load(SmartBinAdminSection.bins);
      final disposals = await store.load(SmartBinAdminSection.disposals);
      final sessions = await store.load(SmartBinAdminSection.sessions);
      expect((bins.rows.single as DisposalBin).status, 'normal');
      expect(
        (disposals.rows.single as SmartBinDisposal).deviceEventId,
        'event',
      );
      expect(
        (sessions.rows.single as DisposalQrSession).expiredAt,
        f.now.add(const Duration(minutes: 2)),
      );
      expect((disposals.rows.single as SmartBinDisposal).binCode, 'SB-JHR-001');
      expect(f.dataRequests.every((r) => r.method == 'GET'), isTrue);
      expect(
        f.dataRequests.every(
          (r) => r.headers['authorization'] == 'Bearer ${f.token}',
        ),
        isTrue,
      );
      expect(
        f.requests
            .where((r) => r.url.path.contains('/rpc/'))
            .every(
              (r) =>
                  r.url.path.endsWith('current_app_role') ||
                  r.url.path.endsWith('admin_list_smart_bins') ||
                  r.url.path.endsWith('admin_smart_bin_connections'),
            ),
        isTrue,
      );
      expect(
        f.dataRequests.any((r) => r.url.query.contains('secret')),
        isFalse,
      );
    },
  );
  test(
    'server pagination fetches one extra row with deterministic ordering',
    () async {
      await f.signIn();
      f.recordCount = 26;
      final page = await store.load(
        SmartBinAdminSection.disposals,
        offset: 25,
        status: 'pending',
        search: customerId,
      );
      expect(page.rows, hasLength(25));
      expect(page.hasMore, isTrue);
      final query = f.dataRequests.single.url.queryParameters;
      expect(query['offset'], '25');
      expect(query['limit'], '26');
      expect(
        query['order'],
        'disposed_at.desc.nullslast,disposal_id.asc.nullslast',
      );
      expect(query['customer_id'], 'eq.$customerId');
      expect(query['disposal_status'], 'eq.pending');
    },
  );
  test(
    'connection projection reads only visible bin codes and contains no device fields',
    () async {
      await f.signIn();
      f.binCount = 26;
      f.connectedUntil = f.now.add(const Duration(seconds: 90));
      final result = await store.load(SmartBinAdminSection.bins);
      expect(result.rows, hasLength(25));
      expect(result.hasMore, isTrue);
      final request = f.requests.singleWhere(
        (r) => r.url.path.endsWith('admin_smart_bin_connections'),
      );
      final codes = (jsonDecode(request.body) as Map)['p_bin_codes'] as List;
      expect(codes, hasLength(25));
      expect(
        codes,
        result.rows.cast<DisposalBin>().map((b) => b.binCode).toList(),
      );
      expect(
        result.connections!.deadlines.values.every(
          (d) => d == f.connectedUntil,
        ),
        isTrue,
      );
      expect(result.connectionsUnavailable, isFalse);
      expect(
        f.requests.any(
          (r) =>
              r.url.path.contains('smart_bin_private') ||
              r.body.contains('device_secret'),
        ),
        isFalse,
      );
    },
  );
  test(
    'missing connection RPC keeps bins and does not invent Disconnected',
    () async {
      await f.signIn();
      f.failure = 'admin_smart_bin_connections';
      final result = await store.load(SmartBinAdminSection.bins);
      expect(result.rows, hasLength(1));
      expect(result.connections, isNull);
      expect(result.connectionsUnavailable, isTrue);
    },
  );
  test(
    'connection access denial is not treated as a missing deployment',
    () async {
      await f.signIn();
      f.failure = 'admin_smart_bin_connections';
      f.failureCode = '42501';
      await expectLater(
        store.load(SmartBinAdminSection.bins),
        throwsA(isA<PostgrestException>()),
      );
    },
  );
  for (final response in [
    42,
    {'server_time': 'bad', 'connections': []},
    {'server_time': DateTime.now().toIso8601String(), 'connections': []},
  ]) {
    test(
      'invalid connection response $response keeps unverified indicators hidden',
      () async {
        await f.signIn();
        f.connectionResponse = response;
        final result = await store.load(SmartBinAdminSection.bins);
        expect(result.rows, hasLength(1));
        expect(result.connectionsUnavailable, isTrue);
        expect(result.connections, isNull);
      },
    );
  }
  test(
    'directory search treats wildcard characters literally in all fields',
    () async {
      await f.signIn();
      await store.load(
        SmartBinAdminSection.bins,
        search: 'SB_%',
        status: 'unavailable',
      );
      final query = f.dataRequests.single.url.queryParameters;
      expect(
        query['or'],
        r'(bin_code.ilike."%SB\\_\\%%",location_name.ilike."%SB\\_\\%%",address.ilike."%SB\\_\\%%")',
      );
      expect(query['status'], 'eq.unavailable');
    },
  );
  for (final term in ['BKT-SPT-002', 'Bukit Siput', 'Segamat']) {
    test(
      'directory search matches all three fields for $term before pagination',
      () async {
        await f.signIn();
        await store.load(
          SmartBinAdminSection.bins,
          search: ' $term ',
          status: 'normal',
          offset: 25,
        );
        final query = f.dataRequests.single.url.queryParameters;
        expect(
          query['or'],
          '(bin_code.ilike."%$term%",location_name.ilike."%$term%",address.ilike."%$term%")',
        );
        expect(query['status'], 'eq.normal');
        expect(query['offset'], '25');
        expect(query['limit'], '26');
        expect(query['order'], 'bin_code.asc.nullslast');
        expect(f.dataRequests.single.method, 'GET');
      },
    );
  }
  test('address punctuation stays inside quoted search values', () async {
    await f.signIn();
    await store.load(
      SmartBinAdminSection.bins,
      search: r'Jalan "A", Lot (2)\_%',
    );
    final query = f.dataRequests.single.url.queryParameters;
    const pattern = r'"%Jalan \"A\", Lot (2)\\\\\\_\\%%"';
    expect(
      query['or'],
      '(bin_code.ilike.$pattern,location_name.ilike.$pattern,address.ilike.$pattern)',
    );
  });
  test(
    'expired filter includes active rows past expiry without writing them',
    () async {
      await f.signIn();
      await store.load(SmartBinAdminSection.sessions, status: 'expired');
      final query = f.dataRequests.single.url.queryParameters;
      expect(query['or'], contains('session_status.eq.expired'));
      expect(
        query['or'],
        contains('and(session_status.eq.active,expired_at.lte.'),
      );
      expect(f.dataRequests.single.method, 'GET');
    },
  );
  test('active filter checks expiry on the server', () async {
    await f.signIn();
    await store.load(SmartBinAdminSection.sessions, status: 'active');
    expect(
      f.dataRequests.single.url.queryParameters['expired_at'],
      startsWith('gt.'),
    );
  });
  test(
    'invalid filters and customer IDs never query activity tables',
    () async {
      await f.signIn();
      for (final request in [
        () => store.load(SmartBinAdminSection.disposals, search: 'not-an-id'),
        () => store.load(SmartBinAdminSection.bins, status: 'accepted'),
        () => store.load(SmartBinAdminSection.bins, offset: -1),
      ]) {
        await expectLater(request(), throwsA(isA<SmartBinAdminException>()));
      }
      expect(f.dataRequests, isEmpty);
    },
  );
  test('a response arriving after sign-out is discarded', () async {
    await f.signIn();
    f.blocked = Completer<void>();
    final pending = store.load(SmartBinAdminSection.disposals);
    final expectation = expectLater(
      pending,
      throwsA(isA<SmartBinAdminException>()),
    );
    while (f.dataRequests.isEmpty) {
      await Future<void>.delayed(Duration.zero);
    }
    await f.client.auth.signOut();
    f.blocked!.complete();
    await expectation;
  });
  test('missing backend is an error, not an empty successful result', () async {
    await f.signIn();
    f.failure = 'disposal_record';
    try {
      await store.load(SmartBinAdminSection.disposals);
      fail('Expected missing backend');
    } catch (error) {
      expect(smartBinAdminError(error), contains('database setup'));
    }
  });
  test(
    'directory writes use exact RPCs, expected snapshots and no telemetry payload',
    () async {
      await f.signIn();
      final bin = DisposalBin.fromMap(binRow(f.now));
      await store.saveBin(
        code: bin.binCode,
        locationName: 'Updated hall',
        address: 'New address',
        latitude: 2.6,
        longitude: 102.9,
        acceptingDisposals: false,
        expected: bin,
      );
      final mutations = f.requests
          .where((r) => r.url.path.contains('admin_save'))
          .toList();
      expect(mutations, hasLength(1));
      final binPayload = jsonDecode(mutations[0].body) as Map;
      expect(binPayload['p_expected'], {
        'bin_code': bin.binCode,
        'is_unavailable': false,
        'location_name': bin.location.locationName,
        'address': bin.location.address,
        'latitude': bin.location.latitude,
        'longitude': bin.location.longitude,
      });
      expect(binPayload.containsKey('fill_level'), isFalse);
      expect(binPayload.containsKey('last_updated'), isFalse);
      expect(binPayload['p_location_name'], 'Updated hall');
      expect(binPayload.containsKey('p_location_id'), isFalse);
      expect(binPayload.containsKey('p_bin_id'), isFalse);
      expect(f.dataRequests, isEmpty);
    },
  );

  test(
    'automatic registration sends a stable request ID and no manually chosen code',
    () async {
      await f.signIn();
      final code = await store.registerBin(
        requestId: sessionId,
        locationName: ' New hall ',
        address: ' New address ',
        latitude: 2.6,
        longitude: 102.9,
      );
      expect(code, 'SB-0001');
      final req = f.requests.singleWhere(
        (r) => r.url.path.endsWith('admin_register_smart_bin'),
      );
      expect(jsonDecode(req.body), {
        'p_request_id': sessionId,
        'p_location_name': 'New hall',
        'p_address': 'New address',
        'p_latitude': 2.6,
        'p_longitude': 102.9,
      });
      expect(
        f.requests.any((r) => r.url.path.endsWith('admin_save_smart_bin')),
        isFalse,
      );
    },
  );
  test(
    'missing automatic registration backend is a definite failure, without falling back to manual save',
    () async {
      await f.signIn();
      f.failure = 'admin_register_smart_bin';
      f.failureCode = 'PGRST202';
      await expectLater(
        store.registerBin(
          requestId: sessionId,
          locationName: 'Hall',
          address: 'Address',
          latitude: 2.6,
          longitude: 102.9,
        ),
        throwsA(
          isA<SmartBinAdminException>().having(
            (e) => e.registrationRejected,
            'registrationRejected',
            true,
          ),
        ),
      );
      expect(
        f.requests.any((r) => r.url.path.endsWith('admin_save_smart_bin')),
        isFalse,
      );
    },
  );
  test(
    'invalid registration responses are not reported as successful creates',
    () async {
      await f.signIn();
      for (final response in [null, true, 'MANUAL-CODE', 'SB-1']) {
        f.registrationResponse = response;
        await expectLater(
          store.registerBin(
            requestId: sessionId,
            locationName: 'Hall',
            address: 'Address',
            latitude: 2.6,
            longitude: 102.9,
          ),
          throwsA(isA<SmartBinAdminException>()),
        );
      }
    },
  );
  test(
    'non-admin cannot request an automatically generated bin code',
    () async {
      await f.signIn();
      f.role = 'customer';
      await expectLater(
        store.registerBin(
          requestId: sessionId,
          locationName: 'Hall',
          address: 'Address',
          latitude: 2.6,
          longitude: 102.9,
        ),
        throwsA(isA<SmartBinAdminException>()),
      );
      expect(
        f.requests.any((r) => r.url.path.endsWith('admin_register_smart_bin')),
        isFalse,
      );
    },
  );
  test('late registration response is discarded after sign-out', () async {
    await f.signIn();
    f.blockedRegistration = Completer<void>();
    final future = store.registerBin(
      requestId: sessionId,
      locationName: 'Hall',
      address: 'Address',
      latitude: 2.6,
      longitude: 102.9,
    );
    final checked = expectLater(future, throwsA(isA<SmartBinAdminException>()));
    while (!f.requests.any(
      (r) => r.url.path.endsWith('admin_register_smart_bin'),
    )) {
      await Future<void>.delayed(Duration.zero);
    }
    await f.client.auth.signOut();
    f.blockedRegistration!.complete();
    await checked;
  });
  test(
    'missing management RPC is reported without pretending to save',
    () async {
      await f.signIn();
      f.failure = 'admin_save_smart_bin';
      f.failureCode = 'PGRST202';
      try {
        await store.saveBin(
          code: 'NEW',
          locationName: 'New hall',
          address: 'New address',
          latitude: 2.6,
          longitude: 102.9,
          acceptingDisposals: true,
        );
        fail('Expected failure');
      } catch (error) {
        expect(smartBinAdminError(error), contains('Editing is not available'));
      }
    },
  );
  test('non-admin cannot invoke a management RPC', () async {
    await f.signIn();
    f.role = 'customer';
    await expectLater(
      store.saveBin(
        code: 'NEW',
        locationName: 'New hall',
        address: 'New address',
        latitude: 2.6,
        longitude: 102.9,
        acceptingDisposals: true,
      ),
      throwsA(isA<SmartBinAdminException>()),
    );
    expect(f.requests.any((r) => r.url.path.contains('admin_save')), isFalse);
  });
  test('undeployed merged columns report unavailable setup', () async {
    await f.signIn();
    f.failure = 'smart_bin';
    f.failureCode = '42703';
    try {
      await store.load(SmartBinAdminSection.bins);
      fail('Expected setup failure');
    } catch (error) {
      expect(smartBinAdminError(error), contains('database setup'));
    }
  });

  test(
    'lifecycle list uses server filters and eligibility without legacy table reads',
    () async {
      await f.signIn();
      f.lifecycleInstalled = true;
      f.canDelete = true;
      final result = await store.load(
        SmartBinAdminSection.bins,
        search: 'Hall,%_',
        status: 'normal',
        offset: 25,
      );
      expect(result.lifecycleAvailable, isTrue);
      expect(result.deletableCodes, {binCode});
      final call = f.requests.singleWhere(
        (r) => r.url.path.endsWith('admin_list_smart_bins'),
      );
      expect(jsonDecode(call.body), {
        'p_search': 'Hall,%_',
        'p_status': 'normal',
        'p_offset': 25,
      });
      expect(f.dataRequests, isEmpty);
    },
  );
  test(
    'archived list retains archive time and original bin attributes',
    () async {
      await f.signIn();
      f.lifecycleInstalled = true;
      final result = await store.load(
        SmartBinAdminSection.bins,
        status: 'archived',
      );
      final bin = result.rows.single as DisposalBin;
      expect(bin.archivedAt, f.now);
      expect(bin.location.address, '18 Jalan Maju');
      expect(result.deletableCodes, isEmpty);
    },
  );
  test(
    'missing lifecycle function keeps current directory usable but fails archived reads',
    () async {
      await f.signIn();
      final result = await store.load(SmartBinAdminSection.bins);
      expect(result.rows, hasLength(1));
      expect(result.lifecycleAvailable, isFalse);
      expect(result.deletableCodes, isEmpty);
      await expectLater(
        store.load(SmartBinAdminSection.bins, status: 'archived'),
        throwsA(isA<SmartBinAdminException>()),
      );
    },
  );
  test(
    'malformed lifecycle metadata does not invent delete eligibility or fall back',
    () async {
      await f.signIn();
      f.lifecycleInstalled = true;
      f.lifecycleResponse = [
        {'bin_code': binCode},
      ];
      await expectLater(
        store.load(SmartBinAdminSection.bins),
        throwsFormatException,
      );
      expect(f.dataRequests, isEmpty);
    },
  );
  for (final delete in [false, true]) {
    test(
      '${delete ? 'delete' : 'archive'} calls the admin-only RPC with a checked snapshot',
      () async {
        await f.signIn();
        final bin = DisposalBin.fromMap(binRow(f.now));
        await (delete ? store.deleteBin(bin) : store.archiveBin(bin));
        final call = f.requests.singleWhere(
          (r) => r.url.path.endsWith(
            delete ? 'admin_delete_smart_bin' : 'admin_archive_smart_bin',
          ),
        );
        final body = jsonDecode(call.body) as Map;
        expect(body.keys.toSet(), {'p_bin_code', 'p_expected'});
        expect(body['p_bin_code'], binCode);
        expect((body['p_expected'] as Map)['location_name'], 'Community Hall');
        expect(f.requests.any((r) => r.method == 'DELETE'), isFalse);
      },
    );
    test('non-admin cannot request ${delete ? 'delete' : 'archive'}', () async {
      await f.signIn();
      f.role = 'customer';
      final bin = DisposalBin.fromMap(binRow(f.now));
      await expectLater(
        delete ? store.deleteBin(bin) : store.archiveBin(bin),
        throwsA(isA<SmartBinAdminException>()),
      );
      expect(
        f.requests.any(
          (r) =>
              r.url.path.contains('admin_archive') ||
              r.url.path.contains('admin_delete'),
        ),
        isFalse,
      );
    });
    test(
      'missing ${delete ? 'delete' : 'archive'} RPC reports installation requirement',
      () async {
        await f.signIn();
        f.failure = delete
            ? 'admin_delete_smart_bin'
            : 'admin_archive_smart_bin';
        f.failureCode = 'PGRST202';
        final bin = DisposalBin.fromMap(binRow(f.now));
        try {
          await (delete ? store.deleteBin(bin) : store.archiveBin(bin));
          fail('Expected missing backend');
        } catch (error) {
          expect(
            smartBinAdminError(error),
            contains('Archive and delete are not available yet'),
          );
        }
      },
    );
  }
  test(
    'restore sends the archive timestamp with the original confirmation snapshot',
    () async {
      await f.signIn();
      const archivedAt = '2026-11-11T01:02:03.123456Z';
      final bin = DisposalBin.fromMap({
        ...binRow(f.now),
        'status': 'unavailable',
        'archived_at': archivedAt,
      });
      await store.restoreBin(bin);
      final call = f.requests.singleWhere(
        (r) => r.url.path.endsWith('admin_restore_smart_bin'),
      );
      final body = jsonDecode(call.body) as Map;
      expect(body.keys.toSet(), {'p_bin_code', 'p_expected', 'p_archived_at'});
      expect(body['p_archived_at'], archivedAt);
      expect((body['p_expected'] as Map)['is_unavailable'], isTrue);
      expect(body.containsKey('p_accepting_disposals'), isFalse);
    },
  );
  test('a current bin cannot request restore', () async {
    await f.signIn();
    expect(
      () => store.restoreBin(DisposalBin.fromMap(binRow(f.now))),
      throwsA(isA<SmartBinAdminException>()),
    );
    expect(
      f.requests.any((r) => r.url.path.endsWith('admin_restore_smart_bin')),
      isFalse,
    );
  });
  test(
    'restore reports a missing deployment instead of pretending success',
    () async {
      await f.signIn();
      f.failure = 'admin_restore_smart_bin';
      f.failureCode = 'PGRST202';
      final bin = DisposalBin.fromMap({
        ...binRow(f.now),
        'archived_at': f.now.toIso8601String(),
      });
      try {
        await store.restoreBin(bin);
        fail('Expected missing backend');
      } catch (error) {
        expect(
          smartBinAdminError(error),
          startsWith('Restore is not available yet.'),
        );
      }
    },
  );
  test('non-admin cannot call restore', () async {
    await f.signIn();
    f.role = 'customer';
    final bin = DisposalBin.fromMap({
      ...binRow(f.now),
      'archived_at': f.now.toIso8601String(),
    });
    await expectLater(
      store.restoreBin(bin),
      throwsA(isA<SmartBinAdminException>()),
    );
    expect(
      f.requests.any((r) => r.url.path.endsWith('admin_restore_smart_bin')),
      isFalse,
    );
  });
  for (final sort in smartBinAdminSortOptions.keys.where(
    (key) => key != 'code_asc',
  )) {
    test(
      '$sort uses server ordering with search, status and page preserved',
      () async {
        await f.signIn();
        f.lifecycleInstalled = true;
        f.sortingInstalled = true;
        await store.load(
          SmartBinAdminSection.bins,
          search: 'Hall',
          status: 'archived',
          sort: sort,
          offset: 25,
        );
        final call = f.requests.singleWhere(
          (r) => r.url.path.endsWith('admin_list_smart_bins_sorted'),
        );
        expect(jsonDecode(call.body), {
          'p_search': 'Hall',
          'p_status': 'archived',
          'p_sort': sort,
          'p_offset': 25,
        });
        expect(f.dataRequests, isEmpty);
      },
    );
  }
  test(
    'sorting missing deployment is explicit and does not fall back to sorting one page',
    () async {
      await f.signIn();
      f.lifecycleInstalled = true;
      try {
        await store.load(SmartBinAdminSection.bins, sort: 'fill_desc');
        fail('Expected sorting deployment error');
      } catch (error) {
        expect(
          smartBinAdminError(error),
          startsWith('Sorting is not available yet.'),
        );
      }
      expect(f.dataRequests, isEmpty);
      expect(
        f.requests.any((r) => r.url.path.endsWith('admin_list_smart_bins')),
        isFalse,
      );
      final current = await store.load(SmartBinAdminSection.bins);
      expect(current.rows, hasLength(1));
    },
  );
  test(
    'unknown sorts and activity sorting are rejected without querying data',
    () async {
      await f.signIn();
      await expectLater(
        store.load(SmartBinAdminSection.bins, sort: 'fill;delete'),
        throwsA(isA<SmartBinAdminException>()),
      );
      await expectLater(
        store.load(SmartBinAdminSection.disposals, sort: 'fill_desc'),
        throwsA(isA<SmartBinAdminException>()),
      );
      expect(f.dataRequests, isEmpty);
      expect(
        f.requests.any(
          (r) => r.url.path.endsWith('admin_list_smart_bins_sorted'),
        ),
        isFalse,
      );
    },
  );
  test(
    'merged directory selects every original attribute without joins',
    () async {
      await f.signIn();
      final result = await store.load(SmartBinAdminSection.bins);
      expect(
        (result.rows.single as DisposalBin).location.address,
        '18 Jalan Maju',
      );
      final columns = f.dataRequests.single.url.queryParameters['select']!;
      expect(columns, isNot(contains('operating_status')));
      expect(columns, isNot(contains('location_id')));
      expect(columns, contains('longitude'));
      expect(columns, isNot(contains('(')));
    },
  );
}
