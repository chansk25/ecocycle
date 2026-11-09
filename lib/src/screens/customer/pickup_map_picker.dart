import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/link.dart';

import '../../services/reverse_geocoding_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';

class PickupMapSelection {
  const PickupMapSelection(
    this.point, {
    this.suggestedAddress,
    this.lookupFailed = false,
    this.lookupFailureMessage,
  });

  final LatLng point;
  final String? suggestedAddress;
  final bool lookupFailed;
  final String? lookupFailureMessage;

  String? get lookupWarning => lookupFailed
      ? lookupFailureMessage ??
            'Address lookup is temporarily unavailable. Your map pin is kept; enter the address manually or try again.'
      : suggestedAddress == null
      ? 'No mapped address was found here. Your map pin is kept; enter the address manually.'
      : null;
}

class PickupMapPicker extends StatefulWidget {
  const PickupMapPicker({super.key, this.initialPoint, this.geocoder});

  final LatLng? initialPoint;
  final ReverseGeocodingService? geocoder;

  @override
  State<PickupMapPicker> createState() => _PickupMapPickerState();
}

class _PickupMapPickerState extends State<PickupMapPicker> {
  final MapController _mapController = MapController();
  LatLng? _point;
  LatLng? _devicePoint;
  double? _accuracyMeters;
  bool _locating = false;
  bool _resolving = false;

  ReverseGeocodingService get _geocoder =>
      widget.geocoder ??
      SupabaseReverseGeocodingService(Supabase.instance.client);

  @override
  void initState() {
    super.initState();
    _point = widget.initialPoint;
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    if (_locating || _resolving) return;
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const _LocationPickerException(
          'Turn on Location on this device.',
        );
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        throw const _LocationPickerException(
          'Location access is blocked. Enable it in app settings.',
        );
      }
      if (permission == LocationPermission.denied) {
        throw const _LocationPickerException(
          'Allow location access to use your current position.',
        );
      }
      final position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 20),
        ),
      );
      if (position.isMocked) {
        throw const _LocationPickerException(
          'Mock location detected. Turn off simulated GPS and try again.',
        );
      }
      if (!mounted) return;
      final point = LatLng(position.latitude, position.longitude);
      setState(() {
        _devicePoint = point;
        _accuracyMeters = position.accuracy;
        _point = point;
      });
      _mapController.move(point, 17);
    } catch (error) {
      if (mounted) {
        AppNotice.show(
          context,
          error is _LocationPickerException
              ? error.message
              : 'Could not get GPS location. Try again or tap the map.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _usePoint() async {
    final point = _point;
    if (point == null || _resolving) return;
    setState(() => _resolving = true);
    String? address;
    var lookupFailed = false;
    String? lookupFailureMessage;
    try {
      address = await _geocoder.addressAt(point);
    } on AddressLookupException catch (error) {
      lookupFailed = true;
      lookupFailureMessage = error.message;
    } catch (_) {
      lookupFailed = true;
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      PickupMapSelection(
        point,
        suggestedAddress: address,
        lookupFailed: lookupFailed,
        lookupFailureMessage: lookupFailureMessage,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Choose pickup point')),
    body: Stack(
      children: [
        FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter:
                widget.initialPoint ?? const LatLng(2.5149, 102.8158),
            initialZoom: 15,
            minZoom: 4,
            maxZoom: 18,
            onTap: (_, point) {
              if (!_resolving) setState(() => _point = point);
            },
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'com.example.ecocycle',
            ),
            if (_devicePoint != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _devicePoint!,
                    width: 28,
                    height: 28,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.blue,
                        border: Border.all(
                          color: context.colors.panel,
                          width: 3,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            if (_point != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: _point!,
                    width: 48,
                    height: 48,
                    child: Icon(
                      AppIcons.mapPinSolid,
                      color: context.colors.green,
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
            borderRadius: BorderRadius.circular(AppRadii.md),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Text(
                'GPS points nearby? Zoom in and tap your entrance. Add the house or unit number on the next page.',
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: FloatingActionButton.small(
            heroTag: 'pickup-current-location',
            tooltip: 'Use my current GPS location',
            onPressed: _locating || _resolving ? null : _locate,
            child: _locating
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: AppLoadingIndicator(strokeWidth: 2),
                  )
                : const Icon(AppIcons.currentLocation),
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
                  style: TextStyle(color: context.colors.muted),
                ),
              ),
            if (_accuracyMeters != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Device GPS accuracy: about +/-${_accuracyMeters!.round()} m. '
                  'Tap the entrance on the map if needed.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.colors.muted, fontSize: 12),
                ),
              ),
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Link(
                    uri: Uri.parse('https://www.geoapify.com/'),
                    target: LinkTarget.blank,
                    builder: (context, followLink) => TextButton(
                      onPressed: followLink,
                      child: const Text('Powered by Geoapify'),
                    ),
                  ),
                  Text(
                    'Address data \u00a9 OpenStreetMap contributors',
                    style: TextStyle(color: context.colors.muted, fontSize: 11),
                  ),
                ],
              ),
            ),
            FilledButton.icon(
              onPressed: _point == null || _resolving ? null : _usePoint,
              icon: _resolving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: AppLoadingIndicator(strokeWidth: 2),
                    )
                  : const Icon(AppIcons.check),
              label: Text(_resolving ? 'Finding address...' : 'Use this point'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _LocationPickerException implements Exception {
  const _LocationPickerException(this.message);
  final String message;
}
