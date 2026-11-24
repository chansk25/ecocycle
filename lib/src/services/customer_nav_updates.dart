import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
class CustomerNavUpdates extends ValueNotifier<Set<int>> {
  CustomerNavUpdates(this.system) : super(const {});
  final Subsystem system;
  final _current = <_NavFeed, Set<String>>{};
  final _seen = <_NavFeed, Set<String>>{};
  final _earlyVisits = <_NavFeed, Set<String>>{};
  SharedPreferences? _prefs;
  String? _owner;
  int _selected = 0, _generation = 0;
  bool _ready = false;
  String _key(_NavFeed feed) =>
      'ecocycle.nav.v1.$_owner.${system.name}.${feed.name}';

  Future<void> bind(String? owner) async {
    if (owner == _owner) return;
    final version = ++_generation;
    _owner = owner;
    _current.clear();
    _seen.clear();
    _earlyVisits.clear();
    _ready = false;
    _prefs = null;
    if (value.isNotEmpty) value = const {};
    if (owner == null) return;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // Keep visit acknowledgements in memory when device storage is unavailable.
    }
    if (version != _generation) return;
    _prefs = prefs;
    for (final feed in _NavFeed.values) {
      final saved = prefs?.getStringList(_key(feed));
      if (saved != null) _seen[feed] = saved.toSet();
    }
    _ready = true;
    for (final entry in _earlyVisits.entries) {
      _remember(entry.key, entry.value);
    }
    _earlyVisits.clear();
    _refresh();
  }

  void visit(int tab) {
    _selected = tab;
    if (!_ready) {
      for (final entry in _current.entries.where((e) => e.key.tab == tab)) {
        _earlyVisits[entry.key] = {...?_earlyVisits[entry.key], ...entry.value};
      }
    }
    _refresh();
  }

  void notifications(List<AppNotification> rows) {
    if (_owner == null) return;
    final groups = {
      for (final f in _NavFeed.values.where((f) => f != _NavFeed.directory))
        f: <String>{},
    };
    for (final n in rows) {
      if (!n.unread || (n.recipientId != null && n.recipientId != _owner)) {
        continue;
      }
      final feed = _notificationFeed(n);
      if (feed != null) groups[feed]!.add(n.id);
    }
    _current.addAll(groups);
    _refresh();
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
    if (_owner == null) return;
    _current[_NavFeed.directory] = ids;
    _refresh();
  }

  void _refresh() {
    if (!_ready) return;
    final pending = <int>{};
    for (final entry in _current.entries) {
      final feed = entry.key;
      if (feed.tab == _selected ||
          (feed == _NavFeed.directory && !_seen.containsKey(feed))) {
        _remember(feed, entry.value);
      } else if (entry.value.any(
        (id) => !(_seen[feed]?.contains(id) ?? false),
      )) {
        pending.add(feed.tab);
      }
    }
    if (!setEquals(pending, value)) value = pending;
  }

  void _remember(_NavFeed feed, Set<String> ids) {
    final old = _seen[feed];
    // Keep recent notification IDs even if a later inbox snapshot is shorter.
    final next = feed == _NavFeed.directory
        ? ids
        : <String>{...ids, ...?old}.take(240).toSet();
    if (setEquals(next, old)) return;
    _seen[feed] = next;
    unawaited(
      _prefs
          ?.setStringList(_key(feed), next.toList())
          .catchError((Object _) => false),
    );
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }
}
