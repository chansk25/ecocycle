import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/collector_schedule.dart';
import '../models/home_collection_data.dart';
import '../models/notification_data.dart';
import 'bin_clearance_store.dart';
import 'nav_visits.dart';

enum CollectorNavFeed {
  pickups(0),
  clearances(0),
  schedule(1),
  scheduleAlerts(1),
  pastPickups(2),
  pastClearances(2),
  profile(3),
  accountAlerts(3);

  const CollectorNavFeed(this.tab);
  final int tab;
}

class CollectorNavUpdates extends NavVisits<CollectorNavFeed> {
  CollectorNavUpdates()
    : super(
        'collector',
        CollectorNavFeed.values,
        (f) => f.tab,
        snapshotFeeds: {
          CollectorNavFeed.schedule,
          CollectorNavFeed.pastPickups,
          CollectorNavFeed.pastClearances,
          CollectorNavFeed.profile,
        },
      );

  static String _digest(List<Object?> fields) =>
      sha256.convert(utf8.encode(jsonEncode(fields))).toString();

  void jobs(List<CollectionJob> rows) {
    final active = <String>{}, history = <String>{};
    for (final job in rows) {
      final version = _digest([
        job.pickupTaskId,
        job.bookingId,
        job.bookingStatus,
        job.taskStatus,
        scheduleDate(job.pickupDate),
        job.pickupTime,
        job.pickupAddress,
        job.inspectionStatus,
        job.exceptionStatus,
        job.payout?.status,
        job.proposedPrice,
        job.finalPrice,
        job.handoverVerified,
        job.processRating,
        job.collectorRating,
      ]);
      if (job.isActive || job.bookingStatus == 'exception_review') {
        active.add(version);
      }
      if (job.bookingStatus == 'completed' ||
          job.bookingStatus == 'cancelled') {
        history.add(version);
      }
    }
    updateFeeds({
      CollectorNavFeed.pickups: active,
      CollectorNavFeed.pastPickups: history,
    });
  }

  void clearances(List<BinClearance> rows) => updateFeeds({
    CollectorNavFeed.clearances: {
      for (final task in rows.where((t) => t.pendingForCollector))
        '${task.id}:${task.revision}',
    },
    CollectorNavFeed.pastClearances: {
      for (final task in rows.where((t) => t.history))
        '${task.id}:${task.revision}',
    },
  });

  Set<String>? _lastSchedule;

  bool timetable(CollectorTimetable table) {
    final slots = <String>{
      for (final e in table.entries.where(
        (e) => e.working || (e.note?.isNotEmpty ?? false),
      ))
        '${scheduleDate(e.date)}:${_digest([e.slot, e.working, e.note, e.areaName, e.serviceAreaId])}',
    };
    final previous = _lastSchedule;
    _lastSchedule = slots;
    updateFeeds({CollectorNavFeed.schedule: slots});
    return previous != null &&
        hasChanges(CollectorNavFeed.schedule, slots, previous);
  }

  @override
  Future<void> bind(String? owner) {
    if (this.owner != owner) _lastSchedule = null;
    return super.bind(owner);
  }

  @override
  bool hasChanges(
    CollectorNavFeed feed,
    Set<String> current,
    Set<String> seen,
  ) {
    if (feed != CollectorNavFeed.schedule) {
      return super.hasChanges(feed, current, seen);
    }
    final today = scheduleDate(kualaLumpurToday());
    return super.hasChanges(feed, current, seen) ||
        seen.any(
          (slot) => slot.compareTo(today) >= 0 && !current.contains(slot),
        );
  }

  void profile(CollectorAccount? p) {
    if (p == null || p.userId != owner) return;
    updateFeeds({
      CollectorNavFeed.profile: {
        _digest([
          p.name,
          p.vehicleNo,
          p.assignedArea,
          p.availabilityStatus,
          p.accountStatus,
          if (p.approvedPhoto != null ||
              p.pendingPhoto != null ||
              p.photoDecision != null) ...[
            p.approvedPhoto,
            p.pendingPhoto,
            p.photoDecision,
          ],
        ]),
      },
    });
  }

  void notifications(List<AppNotification> rows) {
    final schedule = <String>{}, account = <String>{};
    for (final n in rows) {
      if (!n.unread || (n.recipientId != null && n.recipientId != owner)) {
        continue;
      }
      if (n.eventKey == 'collector_schedule' ||
          n.eventKey == 'collector_reminder') {
        schedule.add(n.id);
      }
      if (n.category == 'profile' || n.category == 'account') account.add(n.id);
    }
    updateFeeds({
      CollectorNavFeed.scheduleAlerts: schedule,
      CollectorNavFeed.accountAlerts: account,
    });
  }
}
