import 'nav_visits.dart';
import '../models/app_models.dart';
import '../models/marketplace_data.dart';
import '../models/notification_data.dart';

enum _NavFeed {
  home(0),
  browse(1),
  activity(3),
  profile(4),
  directory(1);

  const _NavFeed(this.tab);
  final int tab;
}

/// Tab visits are local to this account and subsystem. Notification Center
/// owns its own read receipts. Directory snapshots exclude sensor heartbeats.
class CustomerNavUpdates extends NavVisits<_NavFeed> {
  CustomerNavUpdates(this.system)
    : super(
        system.name,
        _NavFeed.values,
        (f) => f.tab,
        snapshotFeeds: {_NavFeed.directory},
      );
  final Subsystem system;
  void notifications(List<AppNotification> rows) {
    if (owner == null) return;
    final groups = {
      for (final f in _NavFeed.values.where((f) => f != _NavFeed.directory))
        f: <String>{},
    };
    for (final n in rows) {
      if (!n.unread || (n.recipientId != null && n.recipientId != owner)) {
        continue;
      }
      final feed = _notificationFeed(n);
      if (feed != null) groups[feed]!.add(n.id);
    }
    updateFeeds(groups);
  }

  _NavFeed? _notificationFeed(AppNotification n) {
    final collection = system == Subsystem.homeCollection;
    switch (n.category) {
      case 'announcement':
        if (n.subsystem == 'general' ||
            n.subsystem == (collection ? 'home_collection' : 'smart_bin')) {
          return _NavFeed.home;
        }
        return null;
      case 'collection':
        return collection ? _NavFeed.activity : null;
      case 'market':
        return collection ? _NavFeed.browse : _NavFeed.profile;
      case 'reward':
        return collection ? _NavFeed.profile : _NavFeed.activity;
      case 'smart_bin':
        if (collection) return null;
        return n.relatedType == 'smart_bin' ? _NavFeed.browse : _NavFeed.home;
      case 'account':
      case 'profile':
        return _NavFeed.profile;
      default:
        return null;
    }
  }

  void products(List<MarketplaceProduct> products) {
    _directory({
      for (final p in products.where((p) => p.available))
        '${p.productId}:${p.listedAt?.microsecondsSinceEpoch ?? 0}',
    });
  }

  void bins(List<SmartBinRecord> bins) {
    _directory({for (final b in bins) '${b.id}:${b.status}'});
  }

  void _directory(Set<String> ids) {
    if (owner == null) return;
    updateFeeds({_NavFeed.directory: ids});
  }
}
