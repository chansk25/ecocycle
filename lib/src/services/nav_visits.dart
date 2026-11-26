import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Acknowledges individual feeds when their tab is visible, per account on this device.
class NavVisits<T extends Enum> extends ValueNotifier<Set<int>> {
  NavVisits(this.scope, this.feeds, this.tabOf, {this.snapshotFeeds = const {}})
    : super(const {});
  final String scope;
  final List<T> feeds;
  final int Function(T) tabOf;
  final Set<T> snapshotFeeds;
  final _current = <T, Set<String>>{};
  final _seen = <T, Set<String>>{};
  final _earlyVisits = <T, Set<String>>{};
  SharedPreferences? _prefs;
  String? _owner;
  String? get owner => _owner;
  int _selected = 0, _generation = 0;
  bool _ready = false;
  String _key(T feed) => 'ecocycle.nav.v1.$_owner.$scope.${feed.name}';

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
    for (final feed in feeds) {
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
      for (final entry in _current.entries.where((e) => tabOf(e.key) == tab)) {
        _earlyVisits[entry.key] = {...?_earlyVisits[entry.key], ...entry.value};
      }
    }
    _refresh();
  }

  void updateFeeds(Map<T, Set<String>> values) {
    if (_owner == null) return;
    _current.addAll(values);
    if (!_ready) {
      for (final entry in values.entries.where(
        (e) => tabOf(e.key) == _selected,
      )) {
        _earlyVisits[entry.key] = {...?_earlyVisits[entry.key], ...entry.value};
      }
    }
    _refresh();
  }

  bool hasChanges(T feed, Set<String> current, Set<String> seen) =>
      current.any((id) => !seen.contains(id));

  void _refresh() {
    if (!_ready) return;
    final pending = <int>{};
    for (final entry in _current.entries) {
      final feed = entry.key;
      if (tabOf(feed) == _selected ||
          (snapshotFeeds.contains(feed) && !_seen.containsKey(feed))) {
        _remember(feed, entry.value);
      } else if (hasChanges(feed, entry.value, _seen[feed] ?? const {})) {
        pending.add(tabOf(feed));
      }
    }
    if (!setEquals(pending, value)) value = pending;
  }

  void _remember(T feed, Set<String> ids) {
    final old = _seen[feed];
    // Keep recent notification IDs even if a later inbox snapshot is shorter.
    final next = snapshotFeeds.contains(feed)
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
