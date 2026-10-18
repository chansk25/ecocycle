import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../models/app_models.dart';
import '../theme/app_icons.dart';
import '../theme/app_theme.dart';
import 'app_widgets.dart';

class EcoMap extends StatelessWidget {
  const EcoMap({
    super.key,
    required this.center,
    required this.pins,
    this.route = const [],
    this.height = 220,
    this.zoom = 13.2,
    this.fitPins = false,
  });

  final LatLng center;
  final List<MapPinData> pins;
  final List<LatLng> route;
  final double height;
  final double zoom;
  final bool fitPins;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadii.lg),
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: FlutterMap(
          options: MapOptions(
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
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.ecocycle',
            ),
            if (route.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: route,
                    strokeWidth: 4,
                    color: AppColors.green,
                  ),
                ],
              ),
            MarkerLayer(
              markers: pins.map((pin) => _buildMarker(context, pin)).toList(),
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

  Marker _buildMarker(BuildContext context, MapPinData pin) {
    return Marker(
      point: pin.point,
      width: 44,
      height: 44,
      child: GestureDetector(
        onTap: () => _showPinSheet(context, pin),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: pin.color, width: 2),
            boxShadow: [
              BoxShadow(
                color: AppColors.ink.withValues(alpha: 0.18),
                blurRadius: 12,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Icon(pin.icon, color: pin.color, size: 22),
        ),
      ),
    );
  }

  void _showPinSheet(BuildContext context, MapPinData pin) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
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
                          style: const TextStyle(
                            color: AppColors.ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          pin.subtitle,
                          style: const TextStyle(color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(AppIcons.checkCircle),
                label: const Text('Select location'),
              ),
            ],
          ),
        );
      },
    );
  }
}
