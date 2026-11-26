import 'package:flutter/material.dart';

/// Observe both the market tab navigator and any enclosing app route. A
/// payment deep link or notification may cover the list through either one.
mixin OrdersRouteRefresh<T extends StatefulWidget> on State<T>
    implements RouteAware {
  final _routes = <RouteObserver<PageRoute<dynamic>>, PageRoute<dynamic>>{};
  void refreshVisibleOrders();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = <RouteObserver<PageRoute<dynamic>>, PageRoute<dynamic>>{};
    BuildContext? scope = context;
    while (scope != null) {
      final route = ModalRoute.of(scope);
      final navigator = Navigator.maybeOf(scope);
      if (navigator == null) break;
      final observer = navigator.widget.observers
          .whereType<RouteObserver<PageRoute<dynamic>>>()
          .firstOrNull;
      if (route is PageRoute<dynamic> && observer != null) {
        current[observer] = route;
      }
      BuildContext? parentScope;
      navigator.context.visitAncestorElements((parent) {
        parentScope = parent;
        return false;
      });
      scope = parentScope;
    }
    for (final entry in _routes.entries) {
      if (current[entry.key] != entry.value) entry.key.unsubscribe(this);
    }
    for (final entry in current.entries) {
      if (_routes[entry.key] != entry.value) {
        entry.key.subscribe(this, entry.value);
      }
    }
    _routes
      ..clear()
      ..addAll(current);
  }

  @override
  void didPopNext() => refreshVisibleOrders();
  @override
  void didPush() {}
  @override
  void didPop() {}
  @override
  void didPushNext() {}

  @override
  void dispose() {
    for (final observer in _routes.keys) {
      observer.unsubscribe(this);
    }
    super.dispose();
  }
}
