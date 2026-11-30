import 'package:flutter/material.dart';
import 'app_notice.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/app_models.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';
import 'moments.dart';
import 'moving_map_marker.dart';

class EcoMap extends StatelessWidget {
  const EcoMap({
    super.key,
    required this.center,
    required this.pins,
    this.route = const [],
    this.height = 220,
    this.zoom = 13.2,
    this.fitPins = false,
    this.movingPinIndex,
    this.onPinTap,
    this.mapController,
    this.onMapReady,
    this.selectedPinIndex,
    this.tileProvider,
    this.radius = AppRadii.lg,
    this.pulseMoving = false,
  });

  /// Corner radius of the map itself.
  final double radius;

  /// Send rings out from the moving pin each time its position updates.
  final bool pulseMoving;

  final LatLng center;
  final List<MapPinData> pins;
  final List<LatLng> route;
  final double height;
  final double zoom;
  final bool fitPins;
  final int? movingPinIndex;
  final ValueChanged<MapPinData>? onPinTap;
  final MapController? mapController;
  final VoidCallback? onMapReady;
  final int? selectedPinIndex;
  final TileProvider? tileProvider;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: FlutterMap(
          mapController: mapController,
          options: MapOptions(
            onMapReady: onMapReady,
            initialCenter: center,
            initialZoom: zoom,
            initialCameraFit: fitPins && pins.length + route.length > 1
                ? CameraFit.coordinates(
                    coordinates: [...pins.map((pin) => pin.point), ...route],
                    padding: const EdgeInsets.all(56),
                    maxZoom: 14,
                    minZoom: 4,
                  )
                : null,
            minZoom: 4,
            maxZoom: 18,
          ),
          children: [
            TileLayer(
              tileProvider: tileProvider,
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.ecocycle',
            ),
            if (route.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: route,
                    strokeWidth: 4,
                    color: context.accent,
                  ),
                ],
              ),
            MarkerLayer(
              markers: [
                for (var i = 0; i < pins.length; i++)
                  if (i != movingPinIndex) _buildMarker(context, pins[i], i),
              ],
            ),
            if (movingPinIndex case final i? when i >= 0 && i < pins.length)
              MovingMapMarker(
                point: pins[i].point,
                layersBehindMarker: !pulseMoving
                    ? null
                    : (position) => [
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: position,
                              width: 104,
                              height: 104,
                              // Keyed by the reported fix, so each update
                              // restarts the rings and a stale one is still.
                              child: MapPulse(
                                key: ValueKey(pins[i].point),
                                color: context.colors.tone(pins[i].color),
                              ),
                            ),
                          ],
                        ),
                      ],
                builder: (position) =>
                    _buildMarker(context, pins[i], i, position),
              ),
            const RichAttributionWidget(
              attributions: [
                TextSourceAttribution('OpenStreetMap contributors'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Marker _buildMarker(
    BuildContext context,
    MapPinData pin,
    int index, [
    LatLng? position,
  ]) {
    final selected = selectedPinIndex == index;
    return Marker(
      point: position ?? pin.point,
      width: selected ? 56 : 44,
      height: selected ? 56 : 44,
      child: Semantics(
        button: true,
        selected: selected,
        label: '${pin.title}. ${pin.subtitle}',
        child: Tooltip(
          message: '${pin.title}\n${pin.subtitle}',
          child: GestureDetector(
            key: ValueKey('eco-map-pin-$index'),
            onTap: () {
              if (onPinTap != null) {
                onPinTap!(pin);
              } else {
                _showPinSheet(context, pin);
              }
            },
            child: Container(
              decoration: BoxDecoration(
                color: selected ? context.accentSoft : context.colors.panel,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? context.accent : pin.color,
                  width: selected ? 3 : 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.ink.withValues(alpha: 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                ],
              ),
              child: Icon(
                pin.icon,
                color: context.colors.tone(pin.color),
                size: selected ? 27 : 22,
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showPinSheet(BuildContext context, MapPinData pin) {
    showEcoSheet<void>(
      context: context,
      builder: (context) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SoftIcon(icon: pin.icon, color: pin.color),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pin.title,
                          style: TextStyle(
                            color: context.colors.ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          pin.subtitle,
                          style: TextStyle(color: context.colors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              // The sheet only shows details; the button just closes it.
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(AppIcons.close),
                label: const Text('Close'),
              ),
            ],
          ),
        );
      },
    );
  }
}
