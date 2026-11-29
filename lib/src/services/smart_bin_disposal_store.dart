import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/smart_bin_disposal_data.dart';

abstract class SmartBinDisposalStore {
  String? get userId;
  Stream<String?> get accountChanges;
  Future<List<DisposalBin>> bins();
  Future<List<String>> acceptedItems();
  Future<DisposalSnapshot> load({int limit = 30});
  Future<IssuedDisposalQr> create(String binId);
  Future<void> cancel(String sessionId);
  Future<bool> rejectedQrScanned(String sessionId);
  Future<SmartBinDisposal?> detail(String disposalId);
  Future<DisposalStationState> requestMouseRecheck(String disposalId);
  Future<DisposalStationState> endTrayAttempt(String sessionId);
  Future<DisposalStationState> submitTrayReview(String sessionId);
  Future<DisposalStationState> stationState(
    String sessionId, {
    required bool includePhoto,
  });
  Future<DisposalStationState> requestStationAction(
    String sessionId,
    String kind,
    String requestId, {
    String? captureId,
  });
  Stream<void> changes(String customerId);
}

class SupabaseSmartBinDisposalStore implements SmartBinDisposalStore {
  SupabaseSmartBinDisposalStore(this._client);
  final SupabaseClient _client;
  static const _disposalFields =
      '*,qr_code_session!sb_disposal_session_origin_fk(failure_reason)';

  @override
  String? get userId => _client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      _client.auth.onAuthStateChange.map((_) => userId).distinct();

  String _requireUser() =>
      userId ??
      (throw const DisposalException(
        'Please sign in to use Smart Bin disposal.',
      ));

  void _checkUser(String expected) {
    if (userId != expected) {
      throw const DisposalException('Your account changed. Please reload.');
    }
  }

  Future<String> _customer(String owner) async {
    final row = await _client
        .from('customer')
        .select('customer_id')
        .eq('user_id', owner)
        .eq('customer_status', 'active')
        .maybeSingle();
    _checkUser(owner);
    if (row == null) {
      throw const DisposalException('An active customer account is required.');
    }
    return row['customer_id'] as String;
  }

  Future<List<SmartBinDisposal>> _withPoints(
    List<Map<String, dynamic>> records,
    String owner,
  ) async {
    final points = <String, Map<String, dynamic>>{};
    for (var start = 0; start < records.length; start += 100) {
      try {
        final rows = await _client
            .rpc<List<dynamic>>(
              'my_smart_bin_disposal_points',
              params: {
                'p_disposal_ids': records
                    .skip(start)
                    .take(100)
                    .map((row) => row['disposal_id'])
                    .toList(),
              },
            )
            .timeout(const Duration(seconds: 5));
        for (final row in rows) {
          if (row case {
            'disposal_id': final String id,
            'awarded_points': final num earned,
            'reversed_points': final num reversed,
          }) {
            points[id] = {
              'awarded_points': earned,
              'reversed_points': reversed,
            };
          }
        }
      } catch (_) {
        // History remains available if the points lookup cannot be completed.
        break;
      }
      _checkUser(owner);
    }
    _checkUser(owner);
    return [
      for (final row in records)
        SmartBinDisposal.fromMap({...row, ...?points[row['disposal_id']]}),
    ];
  }

  @override
  Future<List<DisposalBin>> bins() async {
    final owner = _requireUser();
    final rows = await _client
        .from('smart_bin')
        .select(smartBinDirectoryColumns)
        .order('bin_code');
    _checkUser(owner);
    return rows.map(DisposalBin.fromMap).toList();
  }

  @override
  Future<List<String>> acceptedItems() async {
    final owner = _requireUser();
    final result = await _client.rpc(
      'get_smart_bin_accepted_items',
      params: const {},
    );
    _checkUser(owner);
    if (result is! List || result.any((item) => item is! String)) {
      throw const DisposalException('Accepted items could not be loaded.');
    }
    return result.cast<String>().toList(growable: false);
  }

  @override
  Future<DisposalSnapshot> load({int limit = 30}) async {
    final owner = _requireUser();
    final customer = await _customer(owner);
    final sessions = await _client
        .from('qr_code_session')
        .select()
        .eq('customer_id', customer)
        .order('created_at', ascending: false)
        .limit(1);
    _checkUser(owner);
    final records = await _client
        .from('disposal_record')
        .select(_disposalFields)
        .eq('customer_id', customer)
        .order('disposed_at', ascending: false)
        .order('disposal_id')
        .limit(limit + 1);
    _checkUser(owner);
    final recoveries = await _readWithTimeoutStages<List<dynamic>>(
      'my_smart_bin_tray_recoveries',
      const {},
    );
    _checkUser(owner);
    final history = await _withPoints(records.take(limit).toList(), owner);
    return DisposalSnapshot(
      customerId: customer,
      session: sessions.isEmpty
          ? null
          : DisposalQrSession.fromMap(sessions.single),
      records: history,
      hasMore: records.length > limit,
      recoveries: recoveries
          .map((row) => TrayRecovery.fromMap(row as Map<String, dynamic>))
          .toList(),
    );
  }

  @override
  Future<IssuedDisposalQr> create(String binId) async {
    final owner = _requireUser();
    final customer = await _customer(owner);
    final result = Map<String, dynamic>.from(
      await _client.rpc(
            'create_smart_bin_qr_session',
            params: {'p_bin_code': binId, 'p_declared_category': null},
          )
          as Map,
    );
    _checkUser(owner);
    final session = DisposalQrSession.fromMap({
      ...result,
      'customer_id': customer,
    });
    final payload = result['qr_payload'] as String;
    if (session.binCode != binId ||
        result['auto_detect_item'] != true ||
        session.declaredCategory != null ||
        session.sessionStatus != 'active' ||
        !RegExp(
          '^ecocycle:disposal:v1:${session.qrSessionId}:[0-9a-f]{64}\$',
        ).hasMatch(payload)) {
      throw const DisposalException(
        'The QR response could not be validated. Reload before retrying.',
      );
    }
    return IssuedDisposalQr(
      session: session,
      payload: payload,
      serverTime: DateTime.parse(result['server_time'] as String),
    );
  }

  @override
  Future<void> cancel(String sessionId) async {
    final owner = _requireUser();
    await _client.rpc(
      'cancel_smart_bin_qr_session',
      params: {'p_qr_session_id': sessionId},
    );
    _checkUser(owner);
  }

  @override
  Future<SmartBinDisposal?> detail(String disposalId) async {
    final owner = _requireUser();
    final customer = await _customer(owner);
    final row = await _client
        .from('disposal_record')
        .select(_disposalFields)
        .eq('customer_id', customer)
        .eq('disposal_id', disposalId)
        .maybeSingle();
    _checkUser(owner);
    return row == null ? null : (await _withPoints([row], owner)).single;
  }

  @override
  Future<DisposalStationState> requestMouseRecheck(String disposalId) =>
      _stationRpc('request_mouse_recheck', {'p_disposal_id': disposalId});

  @override
  Future<DisposalStationState> endTrayAttempt(String sessionId) => _stationRpc(
    'end_unreceived_tray_attempt',
    {'p_qr_session_id': sessionId},
  );

  @override
  Future<DisposalStationState> submitTrayReview(String sessionId) =>
      _stationRpc('submit_tray_result_review', {'p_qr_session_id': sessionId});

  @override
  Future<bool> rejectedQrScanned(String sessionId) async {
    final owner = _requireUser();
    final scanned = await _client.rpc<bool>(
      'my_smart_bin_rejected_qr_scanned',
      params: {'p_qr_session_id': sessionId},
    );
    _checkUser(owner);
    return scanned;
  }

  @override
  Future<DisposalStationState> stationState(
    String sessionId, {
    required bool includePhoto,
  }) => _stationRpc('smart_bin_station_state', {
    'p_qr_session_id': sessionId,
    'p_include_photo': includePhoto,
  }, includeTimeoutStages: true);

  @override
  Future<DisposalStationState> requestStationAction(
    String sessionId,
    String kind,
    String requestId, {
    String? captureId,
  }) => _stationRpc('smart_bin_station_request', {
    'p_qr_session_id': sessionId,
    'p_kind': kind,
    'p_request_id': requestId,
    'p_capture_id': ?captureId,
  });

  Future<DisposalStationState> _stationRpc(
    String name,
    Map<String, dynamic> params, {
    bool includeTimeoutStages = false,
  }) async {
    final owner = _requireUser();
    final row = includeTimeoutStages
        ? await _readWithTimeoutStages<Map<String, dynamic>>(name, params)
        : await _client.rpc<Map<String, dynamic>>(name, params: params);
    _checkUser(owner);
    if (row['ok'] != true) {
      throw const DisposalException(
        'The station could not complete this request. Refresh its status.',
      );
    }
    return DisposalStationState.fromMap(row);
  }

  Future<T> _readWithTimeoutStages<T>(
    String name,
    Map<String, dynamic> params,
  ) async {
    final owner = _requireUser();
    try {
      return await _client.rpc<T>(
        name,
        params: {...params, 'p_include_timeout': true},
      );
    } on PostgrestException catch (error) {
      _checkUser(owner);
      if (error.code != 'PGRST202' && error.code != '42883') rethrow;
      return _client.rpc<T>(name, params: params);
    }
  }

  @override
  Stream<void> changes(String customerId) {
    late StreamController<void> events;
    RealtimeChannel? channel;
    events = StreamController<void>(
      onListen: () {
        channel = _client.channel(
          'disposal-$customerId-${identityHashCode(events)}',
        );
        for (final table in ['qr_code_session', 'disposal_record']) {
          channel!.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'customer_id',
              value: customerId,
            ),
            callback: (_) {
              if (!events.isClosed) events.add(null);
            },
          );
        }
        channel!.subscribe((status, error) {
          if (events.isClosed) return;
          // A fresh read on subscription/reconnect; periodic reads also recover
          // from missed events or a publication that is not yet configured.
          if (status == RealtimeSubscribeStatus.subscribed) events.add(null);
        });
      },
      onCancel: () async {
        if (channel != null) await _client.removeChannel(channel!);
      },
    );
    return events.stream;
  }
}

class DisposalException implements Exception {
  const DisposalException(this.message);
  final String message;
}

bool isDisposalQrRateLimit(Object error) =>
    error is PostgrestException &&
    error.message == 'QR creation rate limit reached. Try again later.';

String disposalErrorMessage(Object error) {
  if (error is DisposalException) return error.message;
  if (error is PostgrestException) {
    if ([
      'PGRST202',
      'PGRST205',
      '42P01',
      '42883',
      '42703',
      'PGRST204',
    ].contains(error.code)) {
      return 'Smart Bin QR and disposal history are not available yet. Please try again after the service is enabled.';
    }
    final message = error.message;
    if (isDisposalQrRateLimit(error)) {
      return 'Too many QR requests. Wait at least 5 seconds before trying again. An hourly limit also applies.';
    }
    if (message.contains('already in progress')) {
      return 'A disposal is already in progress. Check its status before starting another.';
    }
    if (message.contains('Bin device is offline') ||
        message.contains('Bin unavailable')) {
      return 'This bin is unavailable right now. Choose another bin or try again later.';
    }
    if (message.contains('No cancellable session')) {
      return 'This QR can no longer be cancelled. Reload to check whether it was used or expired.';
    }
    if (error.code == '42501' ||
        error.code == 'PGRST301' ||
        error.code == 'PGRST303') {
      return 'Access was denied. Check that you are signed in with an active customer account.';
    }
  }
  return 'Could not confirm the latest Smart Bin data. Check your connection and retry. A failed request may still have reached the server.';
}
