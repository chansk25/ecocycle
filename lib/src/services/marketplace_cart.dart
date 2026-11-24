import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Device-local draft for one customer. Prices and stock come from the catalogue.
class MarketplaceCart {
  MarketplaceCart(this.owner);
  final String? owner;
  final items = <String, String>{};
  final selected = <String>{};
  String? checkoutId;
  SharedPreferences? _preferences;
  String get _key => 'ecocycle.marketplace.cart.v1.$owner';

  Future<void> restore() async {
    if (owner == null) return;
    final prefs = _preferences = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return;
    final draft = jsonDecode(raw);
    if (draft is! Map) return;
    if (draft['checkout'] case final String id) checkoutId = id;
    if (draft['items'] case final Map entries) {
      for (final entry in entries.entries) {
        if (entry.value case {
          'name': final String name,
          'selected': final bool checked,
        }) {
          final id = entry.key as String;
          items[id] = name;
          if (checked) selected.add(id);
        }
      }
    }
  }

  Future<bool> save() async {
    if (owner == null) return true;
    final prefs = _preferences ??= await SharedPreferences.getInstance();
    return prefs.setString(
      _key,
      jsonEncode({
        'checkout': checkoutId,
        'items': {
          for (final entry in items.entries)
            entry.key: {
              'name': entry.value,
              'selected': selected.contains(entry.key),
            },
        },
      }),
    );
  }
}
