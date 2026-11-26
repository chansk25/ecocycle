// ignore_for_file: unused_import, unused_element
// Isolated fixtures for UI screenshots; never writes to Supabase.
import 'dart:typed_data';

import 'package:ecocycle/src/models/account_data.dart';
import 'package:ecocycle/src/models/app_models.dart';
import 'package:ecocycle/src/models/appraisal_data.dart';
import 'package:ecocycle/src/models/booking_data.dart';
import 'package:ecocycle/src/models/pickup_tracking_data.dart';
import 'package:ecocycle/src/models/service_flow_data.dart';
import 'package:ecocycle/src/screens/customer/activity_page.dart';
import 'package:ecocycle/src/screens/customer/booking_page.dart';
import 'package:ecocycle/src/services/account_store.dart';
import 'package:ecocycle/src/services/appraisal_store.dart';
import 'package:ecocycle/src/services/booking_store.dart';
import 'package:ecocycle/src/services/pickup_tracking_store.dart';
import 'package:ecocycle/src/theme/app_theme.dart';
import 'package:ecocycle/src/widgets/app_widgets.dart';
import 'package:flutter/material.dart';

import 'package:latlong2/latlong.dart';

import 'dart:async';
import 'package:ecocycle/src/models/notification_data.dart';
import 'package:ecocycle/src/services/notification_store.dart';
import 'package:ecocycle/src/models/onsite_collection_data.dart';
import 'package:ecocycle/src/services/onsite_collection_store.dart';

AppraisalRecord makeQuote({DateTime? appraisedAt, String id = 'quote-1'}) =>
    AppraisalRecord(
      appraisalId: id,
      itemId: 'item-1',
      deviceName: 'Apple iPhone 12 128GB',
      status: 'estimated',
      estimatedPrice: 820,
      finalPrice: null,
      referencePrice: 1000,
      grade: 'B',
      factor: 0.82,
      ruleVersion: 2,
      appraisedAt: appraisedAt ?? DateTime.now(),
      adminNote: null,
    );

final quote = makeQuote();

class ShotAccountStore implements AccountStore {
  ShotAccountStore({this.points = 0});
  final int points;
  late final details = AccountDetails(
    user: UserAccountData(
      userId: 'user-1',
      fullName: 'Alice',
      email: 'alice@example.com',
      phoneNo: null,
      address: null,
      userType: 'customer',
      status: 'active',
      createdAt: DateTime.utc(2026, 10, 1),
      rewardPoints: points,
    ),
    customer: CustomerAccountData(
      customerId: 'customer-1',
      userId: 'user-1',
      defaultAddress: '18 Jalan Maju, Segamat, Johor',
      preferredContact: 'email',
      customerStatus: 'active',
      createdAt: DateTime.utc(2026, 10, 1),
      pickupLat: 2.5149,
      pickupLng: 102.8158,
    ),
  );

  @override
  Future<AccountDetails> load() async => details;
  @override
  Future<AccountDetails> removeAvatar() async => details;

  @override
  Future<bool> deleteAccount() async => true;
  @override
  Future<AccountDetails> saveAvatar(Uint8List pngBytes) async => details;
  @override
  Future<AccountDetails> savePersonalInfo({
    required String fullName,
    String? phoneNo,
  }) async => details;
  @override
  Future<AccountDetails> savePickupAddress({
    required String address,
    required LatLng point,
    required String preferredContact,
  }) async => details;
}

class ShotAppraisalStore implements AppraisalStore {
  ShotAppraisalStore({List<AppraisalRecord>? quotes})
    : quotes = quotes ?? [quote];

  final List<AppraisalRecord> quotes;

  @override
  Future<List<String>> brands(String category) async => ['Apple'];
  @override
  Future<List<String>> models({
    required String category,
    required String brand,
    required String query,
  }) async => ['iPhone 12'];
  @override
  Future<List<AppraisalCatalogItem>> variants({
    required String category,
    required String brand,
    required String model,
  }) async => [];
  @override
  Future<AppraisalRecord> savedAppraisal(String id) async =>
      quotes.firstWhere((r) => r.appraisalId == id);
  @override
  Future<List<AppraisalRecord>> recent({int limit = 5, int offset = 0}) async =>
      quotes.skip(offset).take(limit).toList();
  @override
  Future<AppraisalRecord> preview(AppraisalSubmission submission) async =>
      quote;
  @override
  Future<AppraisalRecord> submit(AppraisalSubmission submission) async => quote;
}

class ShotBookingStore implements BookingStore {
  ShotBookingStore({this.bookings = const [], this.slots = const []});

  final List<BookingAppointment> bookings;
  final List<SlotAvailability> slots;
  String? itemId;
  String? address;
  LatLng? point;
  DateTime? date;
  String? time;
  bool? dataRemoved;
  bool? resetAllowed;
  bool? certificate;
  PayoutDetails? payout;
  final refreshedCodes = <String>[];

  @override
  Future<String> create({
    required String itemId,
    required String pickupAddress,
    required LatLng pickupPoint,
    required DateTime pickupDate,
    required String pickupTime,
    required bool dataRemovalConfirmed,
    required bool factoryResetAllowed,
    required bool wipeCertificateRequested,
    required PayoutDetails payout,
  }) async {
    this.itemId = itemId;
    address = pickupAddress;
    point = pickupPoint;
    date = pickupDate;
    time = pickupTime;
    dataRemoved = dataRemovalConfirmed;
    resetAllowed = factoryResetAllowed;
    certificate = wipeCertificateRequested;
    this.payout = payout;
    return 'booking-1';
  }

  @override
  Future<List<SlotAvailability>> slotAvailability(
    DateTime date, {
    LatLng? pickupPoint,
  }) async => slots;

  @override
  Future<void> refreshHandoverCode(String bookingId) async =>
      refreshedCodes.add(bookingId);

  int rescheduleCalls = 0;

  @override
  Future<void> cancel(String bookingId) async {}
  @override
  Future<void> reschedule({
    required String bookingId,
    required DateTime pickupDate,
    required String pickupTime,
  }) async {
    rescheduleCalls++;
  }

  @override
  Stream<List<BookingAppointment>> watch({String? bookingId}) =>
      Stream.value(bookings);
}

class ShotNotificationStore implements NotificationStore {
  ShotNotificationStore(this.rows);

  final List<AppNotification> rows;
  final _controller = StreamController<List<AppNotification>>.broadcast();
  final read = <String>[];
  int markAllCalls = 0;
  int syncCalls = 0;
  int audience = 12;
  final sent = <String>[];
  final deleted = <String>[];
  final toggled = <String>[];
  List<Announcement> announcements = [];

  @override
  Stream<List<AppNotification>> watch() async* {
    yield rows;
    yield* _controller.stream;
  }

  @override
  Future<void> markRead(List<String> ids) async => read.addAll(ids);

  @override
  Future<void> markAllRead() async => markAllCalls++;

  @override
  Future<void> syncReminders() async => syncCalls++;

  @override
  Future<List<Announcement>> loadAnnouncements() async => announcements;

  @override
  Future<int> audienceCount(String audience) async => this.audience;

  @override
  Future<int> sendAnnouncement({
    required String subsystem,
    required String audience,
    required String title,
    required String body,
  }) async {
    sent.add('$subsystem|$audience|$title|$body');
    return this.audience;
  }

  @override
  Future<void> deleteAnnouncement(String announcementId) async =>
      deleted.add(announcementId);

  @override
  Future<List<NotificationSetting>> loadSettings() async => const [
    NotificationSetting(
      eventKey: 'booking_confirmed',
      category: 'collection',
      audience: 'customer',
      label: 'Pickup confirmed',
      enabled: true,
    ),
    NotificationSetting(
      eventKey: 'task_assigned',
      category: 'collection',
      audience: 'collector',
      label: 'New pickup assigned',
      enabled: true,
    ),
  ];

  @override
  Future<void> setSetting(String eventKey, bool enabled) async =>
      toggled.add('$eventKey:$enabled');
}

class ShotOnsiteStore implements OnsiteCollectionStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
  CollectionReview review = const CollectionReview(
    bookingId: 'booking-1',
    bookingStatus: 'awaiting_customer',
    deviceName: 'Apple iPhone 16 256GB',
    conditionAnswers: {
      'unlocked': true,
      'screen_condition': 'minor_scratches',
      'body_condition': 'flawless',
      'battery': 'healthy',
      'biometric_ok': true,
      'core_functions_ok': true,
      'cameras_ok': true,
      'issues': <String>[],
    },
    inspectionReport: 'Screen has light scratches; all functions pass.',
    proposedPrice: 620,
    proofImageUrl: 'proof.jpg',
    offerStatus: 'pending_customer',
    collectorName: 'Collector A',
    estimatedPrice: 680,
  );
  int submitCount = 0;

  @override
  Future<CollectionReview?> loadReview(String bookingId) async => review;

  @override
  Future<void> respond(
    String bookingId, {
    required bool accept,
    String? reason,
  }) async {
    review = CollectionReview(
      bookingId: review.bookingId,
      bookingStatus: accept ? 'completed' : 'cancelled',
      deviceName: review.deviceName,
      conditionAnswers: review.conditionAnswers,
      inspectionReport: review.inspectionReport,
      proposedPrice: review.proposedPrice,
      proofImageUrl: review.proofImageUrl,
      offerStatus: accept ? 'accepted' : 'declined',
      declineReason: reason,
    );
  }

  @override
  Future<void> rate(
    String bookingId, {
    required int processRating,
    required int collectorRating,
    String? comment,
  }) async {
    submitCount++;
    review = CollectionReview(
      bookingId: review.bookingId,
      bookingStatus: review.bookingStatus,
      deviceName: review.deviceName,
      conditionAnswers: review.conditionAnswers,
      inspectionReport: review.inspectionReport,
      proposedPrice: review.proposedPrice,
      proofImageUrl: review.proofImageUrl,
      offerStatus: review.offerStatus,
      processRating: processRating,
      collectorRating: collectorRating,
      ratingComment: comment,
    );
  }

  @override
  Future<String> signedProofUrl(String path) async =>
      'https://invalid.test/proof';

  @override
  Future<void> submitInspection(OnsiteInspectionSubmission submission) async {}
}
