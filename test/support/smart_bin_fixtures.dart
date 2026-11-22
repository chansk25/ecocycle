import 'dart:async';

import 'package:ecocycle/src/models/smart_bin_disposal_data.dart';
import 'package:ecocycle/src/services/smart_bin_disposal_store.dart';

const binCode = 'SB-JHR-001';
const sessionId = 'dddddddd-dddd-dddd-dddd-dddddddddddd';
const customerId = 'cccccccc-cccc-cccc-cccc-cccccccccccc';
const disposalId = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
final qrPayload = 'ecocycle:disposal:v1:$sessionId:${'a' * 64}';

Map<String, dynamic> sessionRow(
  DateTime now, {
  String status = 'active',
  String? category = 'computer_mouse',
}) => {
  'qr_session_id': sessionId,
  'customer_id': customerId,
  'bin_code': binCode,
  'declared_category': category,
  'session_status': status,
  'created_at': now.toIso8601String(),
  'expired_at': now.add(const Duration(minutes: 2)).toIso8601String(),
  if (status == 'used') ...{
    'verified_at': now.toIso8601String(),
    'evidence_deadline': now.add(const Duration(minutes: 5)).toIso8601String(),
    'verified_device_id': 'device',
    'verification_request_id': 'request',
  },
};

Map<String, dynamic> disposalRow(DateTime now) => {
  'disposal_id': disposalId,
  'customer_id': customerId,
  'bin_code': binCode,
  'qr_session_id': sessionId,
  'item_type': 'unclassified',
  'disposal_status': 'pending',
  'disposed_at': now.toIso8601String(),
  'recorded_by_device_id': 'device',
  'device_event_id': 'event',
  'verified_at': null,
};

Map<String, dynamic> binRow(DateTime now) => {
  'bin_code': binCode,
  'fill_level': 40,
  'status': 'normal',
  'last_updated': now.toIso8601String(),
  'location_name': 'Community Hall',
  'address': '18 Jalan Maju',
  'latitude': 2.5,
  'longitude': 102.8,
};

class MemoryDisposalStore implements SmartBinDisposalStore {
  MemoryDisposalStore(this.time);
  DateTime time;
  @override
  String? userId = 'auth-user';
  final auth = StreamController<String?>.broadcast(sync: true);
  final events = StreamController<void>.broadcast(sync: true);
  Object? loadError, createError, cancelError;
  Completer<IssuedDisposalQr>? creation;
  Completer<DisposalSnapshot>? loading;
  Completer<SmartBinDisposal?>? detailLoading;
  DisposalQrSession? session;
  List<SmartBinDisposal> records = [];
  int createCount = 0, cancelCount = 0, loads = 0, lastLimit = 0;
  final issuedCategories = <DisposalItemCategory>[];
  bool hasMore = false;
  List<String> acceptedItemTypes = [
    'usb_cable',
    'phone_charger',
    'wired_earphones',
    'computer_mouse',
  ];
  int acceptedItemLoads = 0;
  Object? acceptedItemError;
  Completer<List<String>>? acceptedItemLoading;
  DisposalStationState station = const DisposalStationState(StationStage.ready);
  final stationActions = <({String session, String kind, String request})>[];
  final stationReads = <({String session, bool photo})>[];
  final mouseRechecks = <String>[];
  @override
  Future<DisposalStationState> requestMouseRecheck(String id) async {
    mouseRechecks.add(id);
    station = DisposalStationState(
      StationStage.mousePending,
      disposalId: id,
      points: 0,
      pendingReason: station.pendingReason,
      recheckStatus: 'requested',
    );
    return station;
  }

  Completer<DisposalStationState>? pendingStationAction;

  @override
  Future<DisposalStationState> stationState(
    String sessionId, {
    required bool includePhoto,
  }) async {
    stationReads.add((session: sessionId, photo: includePhoto));
    return includePhoto
        ? station
        : DisposalStationState(
            station.stage,
            captureId: station.captureId,
            detectedItem: station.detectedItem,
            disposalId: station.disposalId,
            points: station.points,
            pendingReason: station.pendingReason,
            creditedBasis: station.creditedBasis,
            reviewNote: station.reviewNote,
            canRecheck: station.canRecheck,
            recheckStatus: station.recheckStatus,
          );
  }

  @override
  Future<DisposalStationState> requestStationAction(
    String sessionId,
    String kind,
    String requestId,
  ) async {
    stationActions.add((session: sessionId, kind: kind, request: requestId));
    if (pendingStationAction != null) return pendingStationAction!.future;
    return station = DisposalStationState(
      kind == 'capture'
          ? StationStage.captureRequested
          : StationStage.trayRequested,
    );
  }

  @override
  Stream<String?> get accountChanges => auth.stream;
  @override
  Stream<void> changes(String customer) => events.stream;
  @override
  Future<List<DisposalBin>> bins() async => [DisposalBin.fromMap(binRow(time))];
  @override
  Future<List<String>> acceptedItems() async {
    acceptedItemLoads++;
    if (acceptedItemError != null) throw acceptedItemError!;
    return acceptedItemLoading == null
        ? List.of(acceptedItemTypes)
        : acceptedItemLoading!.future;
  }

  @override
  Future<DisposalSnapshot> load({int limit = 30}) async {
    loads++;
    lastLimit = limit;
    if (loadError != null) throw loadError!;
    if (loading != null) return loading!.future;
    return DisposalSnapshot(
      customerId: customerId,
      session: session,
      records: records,
      hasMore: hasMore,
    );
  }

  @override
  Future<IssuedDisposalQr> create(
    String bin,
    DisposalItemCategory category,
  ) async {
    createCount++;
    issuedCategories.add(category);
    if (createError != null) throw createError!;
    if (creation != null) return creation!.future;
    session = DisposalQrSession.fromMap(
      sessionRow(time, category: category.code),
    );
    return IssuedDisposalQr(
      session: session!,
      payload: qrPayload,
      serverTime: time,
    );
  }

  @override
  Future<void> cancel(String id) async {
    cancelCount++;
    if (cancelError != null) throw cancelError!;
    session = DisposalQrSession.fromMap({
      ...sessionRow(
        time,
        status: 'failed',
        category: session?.declaredCategory?.code,
      ),
      'failure_reason': 'cancelled',
      'closed_at': time.toIso8601String(),
    });
  }

  @override
  Future<SmartBinDisposal?> detail(String id) async => detailLoading != null
      ? detailLoading!.future
      : userId == null || records.isEmpty
      ? null
      : records.where((r) => r.disposalId == id).firstOrNull;

  void signOut() {
    userId = null;
    auth.add(null);
  }

  Future<void> close() async {
    await auth.close();
    await events.close();
  }
}
