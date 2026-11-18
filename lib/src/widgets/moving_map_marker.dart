import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../theme/app_theme.dart';

/// The position animation is local to the marker layer. It never moves the camera.
class MovingMapMarker extends StatelessWidget {
  const MovingMapMarker({
    super.key,
    required this.point,
    required this.builder,
  });
  final LatLng point;
  final Marker Function(LatLng) builder;

  @override
  Widget build(BuildContext context) {
    final target = Offset(point.longitude, point.latitude);
    return TweenAnimationBuilder<Offset>(
      tween: Tween(begin: target, end: target),
      duration: AppMotion.of(context, AppMotion.medium),
      curve: AppMotion.curve,
      builder: (_, value, _) =>
          MarkerLayer(markers: [builder(LatLng(value.dy, value.dx))]),
    );
  }
}
