import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../theme/app_theme.dart';

class PickupMapPicker extends StatefulWidget {
  const PickupMapPicker({super.key, this.initialPoint});

  final LatLng? initialPoint;

  @override
  State<PickupMapPicker> createState() => _PickupMapPickerState();
}

class _PickupMapPickerState extends State<PickupMapPicker> {
  LatLng? _point;

  @override
  void initState() {
    super.initState();
    _point = widget.initialPoint;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose pickup point')),
    body: Stack(
      children: [
        FlutterMap(
          options: MapOptions(
            initialCenter:
                widget.initialPoint ?? const LatLng(2.5149, 102.8158),
            initialZoom: 15,
            minZoom: 4,
            maxZoom: 18,
            onTap: (_, point) => setState(() => _point = point),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.ecocycle',
            ),
            if (_point != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _point!,
                    width: 48,
                    height: 48,
                    child: const Icon(
                      Icons.location_on,
                      color: AppColors.green,
                      size: 44,
                    ),
                  ),
                ],
              ),
            const SimpleAttributionWidget(
              source: Text('OpenStreetMap contributors'),
            ),
          ],
        ),
        Positioned(
          top: 16,
          left: 16,
          right: 16,
          child: Material(
            elevation: 3,
            borderRadius: BorderRadius.circular(8),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                'Tap the building entrance or pickup point on the map.',
                style: TextStyle(
                  color: AppColors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    bottomNavigationBar: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_point != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  '${_point!.latitude.toStringAsFixed(5)}, '
                  '${_point!.longitude.toStringAsFixed(5)}',
                  style: const TextStyle(color: AppColors.muted),
                ),
              ),
            FilledButton.icon(
              onPressed: _point == null
                  ? null
                  : () => Navigator.of(context).pop(_point),
              icon: const Icon(Icons.check),
              label: const Text('Use this point'),
            ),
          ],
        ),
      ),
    ),
  );
}
