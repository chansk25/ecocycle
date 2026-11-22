import 'dart:async';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/smart_bin_disposal_data.dart';
import '../models/smart_bin_admin_disposal.dart';

enum SmartBinAdminSection { bins, disposals, sessions }

const smartBinAdminSortOptions = {
  'name_asc': 'Alphabetical (A–Z)',
  'name_desc': 'Alphabetical (Z–A)',
  'fill_asc': 'Fill level: low to high',
  'fill_desc': 'Fill level: high to low',
  'updated_desc': 'Last updated: newest first',
  'updated_asc': 'Last updated: oldest first',
};

const smartBinAdminDisposalSortOptions = {
  'recorded_desc': 'Newest first',
  'recorded_asc': 'Oldest first',
  'points_desc': 'Points: high to low',
  'points_asc': 'Points: low to high',
};

const smartBinAdminDisposalPeriods = {
  'all': 'All time',
  '7days': 'Last 7 days',
  '30days': 'Last 30 days',
};

/// A page of existing dictionary models, not a new database entity.
class SmartBinAdminResult {
  const SmartBinAdminResult({
    required this.rows,
    required this.hasMore,
    this.connections,
    this.connectionsUnavailable = false,
    this.lifecycleAvailable = false,
    this.deletableCodes = const {},
  });
  final List<Object> rows;
  final bool hasMore;
  final SmartBinConnectionSnapshot? connections;
  final bool connectionsUnavailable;
  final bool lifecycleAvailable;
  final Set<String> deletableCodes;
}

/// Transient display metadata, not a database entity or another stored status.
/// Null deadlines mean Disconnected; missing metadata means the read failed.
class SmartBinConnectionSnapshot {
  const SmartBinConnectionSnapshot({
    required this.serverTime,
    required this.deadlines,
    this.responseDelay = Duration.zero,
  });
  final DateTime serverTime;
  final Map<String, DateTime?> deadlines;
  final Duration responseDelay;
}

abstract class SmartBinAdminStore {
  static const pageSize = 25;
  String? get userId;
  Stream<String?> get accountChanges;
  Stream<void> changes();

  Future<String> registerBin({
    required String requestId,
    required String locationName,
    required String address,
    required double latitude,
    required double longitude,
  });

  Future<void> saveBin({
    required String code,
    required String locationName,
    required String address,
    required double latitude,
    required double longitude,
    required bool acceptingDisposals,
    DisposalBin? expected,
  });

  Future<void> archiveBin(DisposalBin expected);
  Future<void> deleteBin(DisposalBin expected);
  Future<void> restoreBin(DisposalBin expected);
  Future<MouseReviewDetail> mouseReview(String disposalId);
  Future<MouseReviewDetail> decideMouseReview(
    String disposalId, {
    required bool approve,
    String? reason,
  });

  /// Bins match code/location/address. Disposal browsing adds customer/item/ID
  /// search through the admin RPC; QR sessions use an exact customer UUID.
  Future<SmartBinAdminResult> load(
    SmartBinAdminSection section, {
    String search = '',
    String status = 'all',
    String sort = 'code_asc',
    String period = 'all',
    int offset = 0,
  });
}

class SmartBinAdminException implements Exception {
  const SmartBinAdminException(
    this.message, {
    this.accessDenied = false,
    this.registrationRejected = false,
  });
  final String message;
  final bool accessDenied;
  final bool registrationRejected;
}

String smartBinAdminError(Object error) {
  if (smartBinAdminAccessDenied(error)) {
    return 'An active administrator account is required.';
  }
  if (error is SmartBinAdminException) return error.message;
  if (error is PostgrestException &&
      const {
        'PGRST202',
        'PGRST205',
        '42P01',
        '42703',
        'PGRST204',
      }.contains(error.code)) {
    return 'Smart Bin data is unavailable. Ask the project administrator to check database setup and access.';
  }
  if (error is PostgrestException && error.code == '23505') {
    return 'Another bin already uses this bin code, address or map point. Refresh and edit the existing bin.';
  }
  if (error is PostgrestException &&
      error.code == '22023' &&
      error.message == 'Connect the ESP32 before enabling this bin.') {
    return 'No ESP32 connection. Connect the ESP32, then try enabling this bin again.';
  }
  if (error is PostgrestException &&
      error.message.toLowerCase().contains('fresh device telemetry')) {
    return 'The bin-management update is not installed yet. Please try again after it is installed.';
  }
  if (error is PostgrestException &&
      error.message.contains('Monitoring fields changed unexpectedly')) {
    return 'The bin readings changed unexpectedly. Ask the project administrator to check the bin setup.';
  }
  if (error is PostgrestException &&
      const {'40001', '55000', '22023'}.contains(error.code)) {
    return error.message;
  }
  return 'Could not load Smart Bin data. Check your connection and try again.';
}

bool smartBinAdminAccessDenied(Object error) =>
    (error is SmartBinAdminException && error.accessDenied) ||
    error is AuthException ||
    (error is PostgrestException &&
        const {
          '42501',
          'PGRST301',
          'PGRST303',
          '401',
          '403',
        }.contains(error.code));

class SupabaseSmartBinAdminStore implements SmartBinAdminStore {
  SupabaseSmartBinAdminStore(this._client);
  final SupabaseClient _client;
  static const _denied = SmartBinAdminException(
    'An active administrator account is required.',
    accessDenied: true,
  );

  @override
  String? get userId => _client.auth.currentUser?.id;
  @override
  Stream<String?> get accountChanges =>
      _client.auth.onAuthStateChange.map((_) => userId).distinct();

  void _checkOwner(String owner) {
    if (userId != owner) throw _denied;
  }

  Future<String> _admin() async {
    final owner = userId;
    if (owner == null) throw _denied;
    // Use the server's active-role helper, never user-editable JWT metadata.
    final role = await _client
        .rpc('current_app_role')
        .timeout(const Duration(seconds: 20));
    _checkOwner(owner);
    if (role != 'admin') throw _denied;
    return owner;
  }

  @override
  Future<MouseReviewDetail> mouseReview(String disposalId) =>
      _reviewRpc('admin_mouse_review_detail', disposalId, const {});

  @override
  Future<MouseReviewDetail> decideMouseReview(
    String disposalId, {
    required bool approve,
    String? reason,
  }) => _reviewRpc('admin_decide_mouse_review', disposalId, {
    'p_decision': approve ? 'approve' : 'reject',
    'p_reason': approve ? null : reason?.trim(),
  });

  Future<MouseReviewDetail> _reviewRpc(
    String rpc,
    String disposalId,
    Map<String, dynamic> params,
  ) async {
    final owner = await _admin();
    final row = await _client
        .rpc<Map<String, dynamic>>(
          rpc,
          params: {'p_disposal_id': disposalId, ...params},
        )
        .timeout(const Duration(seconds: 25));
    _checkOwner(owner);
    if (row['disposal_id'] != disposalId) {
      throw const SmartBinAdminException(
        'The review could not be confirmed. Reload the disposal.',
      );
    }
    return MouseReviewDetail.fromMap(row);
  }

  Future<SmartBinConnectionSnapshot> _connections(
    List<String> codes,
    String owner,
  ) async {
    final elapsed = Stopwatch()..start();
    final response = await _client
        .rpc('admin_smart_bin_connections', params: {'p_bin_codes': codes})
        .timeout(const Duration(seconds: 10));
    _checkOwner(owner);
    if (response is! Map ||
        response['connections'] is! List ||
        response['server_time'] is! String) {
      throw const FormatException('Invalid connection response');
    }
    final checkedAt = DateTime.parse(response['server_time'] as String);
    final deadlines = <String, DateTime?>{};
    for (final row in response['connections'] as List) {
      if (row is! Map ||
          row['bin_code'] is! String ||
          !codes.contains(row['bin_code']) ||
          deadlines.containsKey(row['bin_code']) ||
          !row.containsKey('connected_until')) {
        throw const FormatException('Invalid connection response');
      }
      deadlines[row['bin_code'] as String] = row['connected_until'] == null
          ? null
          : DateTime.parse(row['connected_until'] as String);
    }
    if (deadlines.length != codes.length) {
      throw const FormatException('Incomplete connection response');
    }
    return SmartBinConnectionSnapshot(
      serverTime: checkedAt,
      deadlines: Map.unmodifiable(deadlines),
      responseDelay: elapsed.elapsed,
    );
  }

  Future<void> _save(String rpc, Map<String, dynamic> parameters) async {
    final owner = await _admin();
    try {
      final result = await _client
          .rpc(rpc, params: parameters)
          .timeout(const Duration(seconds: 25));
      final expectedId = parameters['p_bin_code'];
      if (result is! String || result != expectedId) {
        throw const SmartBinAdminException(
          'The save response could not be confirmed. Refresh before retrying.',
        );
      }
    } on PostgrestException catch (error) {
      if (const {'PGRST202', '42883'}.contains(error.code)) {
        throw SmartBinAdminException(
          rpc == 'admin_save_smart_bin'
              ? 'Editing is not available yet. The project administrator must approve and install the bin management backend.'
              : rpc == 'admin_restore_smart_bin'
              ? 'Restore is not available yet. The database update needs to be approved and installed.'
              : 'Archive and delete are not available yet. The database update needs to be approved and installed.',
        );
      }
      rethrow;
    } on TimeoutException {
      throw const SmartBinAdminException(
        'The change could not be confirmed. Refresh the bin list before retrying.',
      );
    }
    _checkOwner(owner);
  }

  @override
  Future<void> saveBin({
    required String code,
    required String locationName,
    required String address,
    required double latitude,
    required double longitude,
    required bool acceptingDisposals,
    DisposalBin? expected,
  }) => _save('admin_save_smart_bin', {
    'p_bin_code': code.trim(),
    'p_location_name': locationName.trim(),
    'p_address': address.trim(),
    'p_latitude': latitude,
    'p_longitude': longitude,
    'p_accepting_disposals': acceptingDisposals,
    'p_expected': expected == null
        ? null
        : {
            'bin_code': expected.binCode,
            'location_name': expected.location.locationName,
            'address': expected.location.address,
            'latitude': expected.location.latitude,
            'longitude': expected.location.longitude,
            'is_unavailable': expected.status == 'unavailable',
          },
  });

  @override
  Future<String> registerBin({
    required String requestId,
    required String locationName,
    required String address,
    required double latitude,
    required double longitude,
  }) async {
    final owner = await _admin();
    try {
      final code = await _client
          .rpc(
            'admin_register_smart_bin',
            params: {
              'p_request_id': requestId,
              'p_location_name': locationName.trim(),
              'p_address': address.trim(),
              'p_latitude': latitude,
              'p_longitude': longitude,
            },
          )
          .timeout(const Duration(seconds: 25));
      _checkOwner(owner);
      if (code is! String || !RegExp(r'^SB-[0-9]{4,19}$').hasMatch(code)) {
        throw const SmartBinAdminException(
          'The registration response could not be confirmed. Retry Save with the same details, or close and refresh the bin list.',
        );
      }
      return code;
    } on PostgrestException catch (error) {
      if (const {'PGRST202', '42883'}.contains(error.code)) {
        throw const SmartBinAdminException(
          'Automatic bin codes are not available yet. The database update needs to be installed.',
          registrationRejected: true,
        );
      }
      rethrow;
    } on TimeoutException {
      throw const SmartBinAdminException(
        'Registration could not be confirmed. Retry Save with the same details, or close and refresh the bin list.',
      );
    } catch (error) {
      if (error is SmartBinAdminException || error is AuthException) rethrow;
      throw const SmartBinAdminException(
        'Registration could not be confirmed. Retry Save with the same details, or close and refresh the bin list.',
      );
    }
  }

  Map<String, dynamic> _lifecycleParameters(DisposalBin expected) => {
    'p_bin_code': expected.binCode,
    'p_expected': {
      'bin_code': expected.binCode,
      'location_name': expected.location.locationName,
      'address': expected.location.address,
      'latitude': expected.location.latitude,
      'longitude': expected.location.longitude,
      'is_unavailable': expected.status == 'unavailable',
    },
  };

  @override
  Future<void> archiveBin(DisposalBin expected) =>
      _save('admin_archive_smart_bin', _lifecycleParameters(expected));

  @override
  Future<void> deleteBin(DisposalBin expected) =>
      _save('admin_delete_smart_bin', _lifecycleParameters(expected));

  @override
  Future<void> restoreBin(DisposalBin expected) {
    if (expected.archivedAt == null) {
      throw const SmartBinAdminException('Choose an archived bin to restore.');
    }
    return _save('admin_restore_smart_bin', {
      ..._lifecycleParameters(expected),
      'p_archived_at': expected.archivedAt!.toUtc().toIso8601String(),
    });
  }

  @override
  Future<SmartBinAdminResult> load(
    SmartBinAdminSection section, {
    String search = '',
    String status = 'all',
    String sort = 'code_asc',
    String period = 'all',
    int offset = 0,
  }) async {
    final owner = await _admin();
    // Keep the original store default for existing callers and activity pages;
    // bin code is no longer an option in the admin sorting selector.
    final supportedSorts = switch (section) {
      SmartBinAdminSection.bins => smartBinAdminSortOptions,
      SmartBinAdminSection.disposals => smartBinAdminDisposalSortOptions,
      SmartBinAdminSection.sessions => const <String, String>{},
    };
    if ((!supportedSorts.containsKey(sort) && sort != 'code_asc') ||
        !smartBinAdminDisposalPeriods.containsKey(period) ||
        (section != SmartBinAdminSection.disposals && period != 'all') ||
        (sort == 'code_asc' && period != 'all')) {
      throw const SmartBinAdminException(
        'Choose a supported Smart Bin sort option.',
      );
    }
    if (offset < 0 || offset % SmartBinAdminStore.pageSize != 0) {
      throw const SmartBinAdminException(
        'Invalid page. Refresh and try again.',
      );
    }
    final term = search.trim();
    if (term.length > 80) {
      throw const SmartBinAdminException('Keep the search to 80 characters.');
    }
    final statuses = switch (section) {
      SmartBinAdminSection.bins => {
        'all',
        'normal',
        'almost_full',
        'full',
        'unavailable',
        'archived',
      },
      SmartBinAdminSection.disposals => {
        'all',
        'pending',
        'accepted',
        'rejected',
        'reviewed',
      },
      SmartBinAdminSection.sessions => {
        'all',
        'active',
        'used',
        'expired',
        'failed',
      },
    };
    if (!statuses.contains(status)) {
      throw const SmartBinAdminException('Choose a supported status filter.');
    }
    List<Map<String, dynamic>>? directoryRows;
    var enrichedDisposals = false;
    var lifecycleAvailable = false;
    if (section == SmartBinAdminSection.disposals && sort != 'code_asc') {
      try {
        final response = await _client
            .rpc(
              'admin_list_smart_bin_disposals',
              params: {
                'p_search': term,
                'p_status': status,
                'p_offset': offset,
                'p_sort': sort,
                'p_period': period,
              },
            )
            .timeout(const Duration(seconds: 20));
        _checkOwner(owner);
        if (response is! List ||
            response.any(
              (row) =>
                  row is! Map ||
                  row['awarded_points'] is! num ||
                  row['reversed_points'] is! num ||
                  !row.containsKey('customer_name') ||
                  !row.containsKey('location_name'),
            )) {
          throw const FormatException('Invalid disposal response');
        }
        directoryRows = response
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        enrichedDisposals = true;
      } on PostgrestException catch (error) {
        _checkOwner(owner);
        if (!const {'PGRST202', '42883'}.contains(error.code)) rethrow;
        throw const SmartBinAdminException(
          'Disposal search and sorting are not available yet. The database update needs to be approved and installed.',
        );
      }
    }
    if (section == SmartBinAdminSection.bins) {
      try {
        final response = await _client
            .rpc(
              sort == 'code_asc'
                  ? 'admin_list_smart_bins'
                  : 'admin_list_smart_bins_sorted',
              params: {
                'p_search': term,
                'p_status': status,
                'p_offset': offset,
                if (sort != 'code_asc') 'p_sort': sort,
              },
            )
            .timeout(const Duration(seconds: 20));
        _checkOwner(owner);
        if (response is! List ||
            response.any(
              (row) =>
                  row is! Map ||
                  row['can_delete'] is! bool ||
                  !row.containsKey('archived_at'),
            )) {
          throw const FormatException('Invalid bin management response');
        }
        directoryRows = response
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        lifecycleAvailable = true;
      } on PostgrestException catch (error) {
        _checkOwner(owner);
        if (!const {'PGRST202', '42883'}.contains(error.code)) rethrow;
        if (sort != 'code_asc') {
          throw const SmartBinAdminException(
            'Sorting is not available yet. Ask the project administrator to check the database update.',
          );
        }
        if (status == 'archived') {
          throw const SmartBinAdminException(
            'Archive and delete are not available yet. The database update needs to be approved and installed.',
          );
        }
        // Keep existing bin viewing/editing usable before approval/deployment.
      }
    }
    if (directoryRows == null &&
        section != SmartBinAdminSection.bins &&
        term.isNotEmpty &&
        !RegExp(
          r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
        ).hasMatch(term)) {
      throw const SmartBinAdminException(
        'Enter the complete customer ID, or clear the search.',
      );
    }
    final table = switch (section) {
      SmartBinAdminSection.bins => 'smart_bin',
      SmartBinAdminSection.disposals => 'disposal_record',
      SmartBinAdminSection.sessions => 'qr_code_session',
    };
    var query = _client
        .from(table)
        .select(
          section == SmartBinAdminSection.bins ? smartBinDirectoryColumns : '*',
        );
    if (term.isNotEmpty) {
      if (section == SmartBinAdminSection.bins) {
        final literal = term
            .replaceAll(r'\', r'\\')
            .replaceAll('%', r'\%')
            .replaceAll('_', r'\_');
        // OR values use PostgREST's quoted-string grammar in addition to LIKE
        // escaping, so commas, parentheses, quotes and backslashes stay data.
        final pattern =
            '"%${literal.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}%"';
        query = query.or(
          [
            'bin_code',
            'location_name',
            'address',
          ].map((column) => '$column.ilike.$pattern').join(','),
        );
      } else {
        query = query.eq('customer_id', term);
      }
    }
    if (status != 'all') {
      if (section == SmartBinAdminSection.sessions && status == 'expired') {
        final now = DateTime.now().toUtc().toIso8601String();
        query = query.or(
          'session_status.eq.expired,and(session_status.eq.active,expired_at.lte.$now)',
        );
      } else {
        query = query.eq(switch (section) {
          SmartBinAdminSection.bins => 'status',
          SmartBinAdminSection.disposals => 'disposal_status',
          SmartBinAdminSection.sessions => 'session_status',
        }, status);
        if (section == SmartBinAdminSection.sessions && status == 'active') {
          query = query.gt(
            'expired_at',
            DateTime.now().toUtc().toIso8601String(),
          );
        }
      }
    }
    final ordering = switch (section) {
      SmartBinAdminSection.bins => ('bin_code', 'bin_code'),
      SmartBinAdminSection.disposals => ('disposed_at', 'disposal_id'),
      SmartBinAdminSection.sessions => ('created_at', 'qr_session_id'),
    };
    var ordered = query.order(
      ordering.$1,
      ascending: section == SmartBinAdminSection.bins,
    );
    if (section != SmartBinAdminSection.bins) {
      ordered = ordered.order(ordering.$2, ascending: true);
    }
    final rows =
        directoryRows ??
        await ordered
            .range(offset, offset + SmartBinAdminStore.pageSize)
            .timeout(const Duration(seconds: 20));
    _checkOwner(owner);
    final page = rows.take(SmartBinAdminStore.pageSize).toList();
    SmartBinConnectionSnapshot? connections;
    var connectionsUnavailable = false;
    if (section == SmartBinAdminSection.bins && page.isNotEmpty) {
      try {
        connections = await _connections(
          page.map((row) => row['bin_code'] as String).toList(),
          owner,
        );
      } catch (error) {
        _checkOwner(owner);
        if (smartBinAdminAccessDenied(error)) rethrow;
        // Missing deployment/network failures must not invent Disconnected.
        // Keep the directory usable while omitting unverified indicators.
        connectionsUnavailable = true;
      }
    }
    _checkOwner(owner);
    return SmartBinAdminResult(
      connections: connections,
      connectionsUnavailable: connectionsUnavailable,
      lifecycleAvailable: lifecycleAvailable,
      deletableCodes: {
        for (final row in page)
          if (row['can_delete'] == true) row['bin_code'] as String,
      },
      hasMore: rows.length > SmartBinAdminStore.pageSize,
      rows: page
          .map<Object>(
            (row) => switch (section) {
              SmartBinAdminSection.bins => DisposalBin.fromMap(row),
              SmartBinAdminSection.disposals =>
                enrichedDisposals
                    ? SmartBinAdminDisposal.fromMap(row)
                    : SmartBinDisposal.fromMap(row),
              SmartBinAdminSection.sessions => DisposalQrSession.fromMap(row),
            },
          )
          .toList(),
    );
  }

  @override
  Stream<void> changes() {
    late StreamController<void> events;
    RealtimeChannel? channel;
    Future<void> connect() async {
      try {
        await _admin();
        if (events.isClosed || !events.hasListener) return;
        channel = _client.channel(
          'smart-bin-admin-${identityHashCode(events)}',
        );
        for (final table in [
          'smart_bin',
          'qr_code_session',
          'disposal_record',
        ]) {
          channel!.onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: table,
            callback: (_) {
              if (!events.isClosed) events.add(null);
            },
          );
        }
        channel!.subscribe((status, error) {
          if (!events.isClosed &&
              status == RealtimeSubscribeStatus.subscribed) {
            events.add(null);
          }
        });
      } catch (error) {
        if (!events.isClosed) events.addError(error);
      }
    }

    events = StreamController<void>(
      onListen: () => unawaited(connect()),
      onCancel: () async {
        if (channel != null) await _client.removeChannel(channel!);
      },
    );
    return events.stream;
  }
}
