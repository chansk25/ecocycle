import 'dart:async';

import 'package:flutter/material.dart';

import '../models/app_models.dart';

/// Detail routes and dialogs inherit the subsystem that opened them. Named
/// account routes (including logout) start with the default EcoCycle theme.
class CustomerThemeObserver extends RouteObserver<PageRoute<dynamic>> {
  CustomerThemeObserver(this.onChange);
  final ValueChanged<bool> onChange;
  final _smartBin = Expando<bool>();
  Route<dynamic>? _top;

  /// Profile and any detail opened from it use the shared account palette.
  void selectTab(Route<dynamic> route, {required bool useBlue}) {
    _smartBin[route] = useBlue;
    if (_top == route) onChange(useBlue);
  }

  bool _usesBlue(Route<dynamic> route, Route<dynamic>? previous) {
    final service = route.settings.arguments;
    if (service is Subsystem) return service == Subsystem.smartBin;
    return route.settings.name == null &&
        previous != null &&
        _smartBin[previous] == true;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _smartBin[route] = _usesBlue(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (newRoute != null) _smartBin[newRoute] = _usesBlue(newRoute, oldRoute);
  }

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _top = topRoute;
    scheduleMicrotask(() {
      if (_top == topRoute) onChange(_smartBin[topRoute] ?? false);
    });
  }
}
