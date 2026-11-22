import 'dart:async';
import 'package:ecocycle/src/services/smart_bin_admin_store.dart';
import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'smart_bin_fixtures.dart';

class MemorySmartBinAdminStore implements SmartBinAdminStore {
  @override
  String? userId = 'admin';
  final auth = StreamController<String?>.broadcast(sync: true);
  final events = StreamController<void>.broadcast(sync: true);
  @override
  Stream<String?> get accountChanges => auth.stream;
  @override
  Stream<void> changes() => events.stream;
  final calls = <(SmartBinAdminSection, String, String, int)>[];
  final sortCalls = <String>[];
  final periodCalls = <String>[];
  Object? error;
  Completer<SmartBinAdminResult>? pending;
  bool more = false;
  bool empty = false;
  List<Object>? rowsOverride;
  SmartBinConnectionSnapshot? connections;
  bool connectionsUnavailable = false;
  bool lifecycleAvailable = true;
  bool canDelete = true;
  bool archived = false;
  Completer<void>? removalPending;
  final removals = <String>[];
  final writes = <Map<String, dynamic>>[];
  final registrations = <String>[];
  final registrationCodes = <String, String>{};
  final now = DateTime.now().toUtc();

  @override
  Future<SmartBinAdminResult> load(
    SmartBinAdminSection section, {
    String search = '',
    String status = 'all',
    String sort = 'code_asc',
    String period = 'all',
    int offset = 0,
  }) async {
    calls.add((section, search, status, offset));
    sortCalls.add(sort);
    periodCalls.add(period);
    if (userId == null) {
      throw const SmartBinAdminException(
        'An active administrator account is required.',
        accessDenied: true,
      );
    }
    if (error != null) throw error!;
    if (pending != null) return pending!.future;
    final Object row = switch (section) {
      SmartBinAdminSection.bins => DisposalBin.fromMap({
        ...binRow(now),
        if (archived) 'archived_at': now.toIso8601String(),
      }),
      SmartBinAdminSection.disposals => SmartBinDisposal.fromMap(
        disposalRow(now),
      ),
      SmartBinAdminSection.sessions => DisposalQrSession.fromMap(
        sessionRow(now, status: 'used'),
      ),
    };
    return SmartBinAdminResult(
      rows: empty ? [] : rowsOverride ?? [row],
      hasMore: more,
      lifecycleAvailable: lifecycleAvailable,
      deletableCodes: canDelete && !archived ? {binCode} : {},
      connections:
          section == SmartBinAdminSection.bins && !connectionsUnavailable
          ? connections ??
                SmartBinConnectionSnapshot(
                  serverTime: now,
                  deadlines: {binCode: null},
                )
          : null,
      connectionsUnavailable: connectionsUnavailable,
    );
  }

  @override
  Future<String> registerBin({
    required String requestId,
    required String locationName,
    required String address,
    required double latitude,
    required double longitude,
  }) async {
    registrations.add(requestId);
    if (error != null) throw error!;
    if (registrationCodes.containsKey(requestId)) {
      return registrationCodes[requestId]!;
    }
    final code =
        'SB-${(registrationCodes.length + 1).toString().padLeft(4, '0')}';
    await saveBin(
      code: code,
      locationName: locationName,
      address: address,
      latitude: latitude,
      longitude: longitude,
      acceptingDisposals: false,
    );
    registrationCodes[requestId] = code;
    return code;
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
  }) async {
    if (error != null) throw error!;
    writes.add({
      'code': code,
      'name': locationName,
      'address': address,
      'latitude': latitude,
      'longitude': longitude,
      'accepting': acceptingDisposals,
      'expected': expected,
    });
  }

  void signOut() {
    userId = null;
    auth.add(null);
  }

  @override
  Future<void> archiveBin(DisposalBin expected) async {
    removals.add('archive:${expected.binCode}');
    if (removalPending != null) await removalPending!.future;
    if (error != null) throw error!;
    archived = true;
    empty = true;
  }

  @override
  Future<void> deleteBin(DisposalBin expected) async {
    removals.add('delete:${expected.binCode}');
    if (removalPending != null) await removalPending!.future;
    if (error != null) throw error!;
    empty = true;
  }

  @override
  Future<void> restoreBin(DisposalBin expected) async {
    removals.add('restore:${expected.binCode}');
    if (removalPending != null) await removalPending!.future;
    if (error != null) throw error!;
    archived = false;
    empty = true;
  }

  Future<void> close() async {
    await auth.close();
    await events.close();
  }
}
