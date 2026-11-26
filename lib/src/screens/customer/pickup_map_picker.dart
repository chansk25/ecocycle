import 'package:flutter/foundation.dart' show kIsWeb;
import 'dart:async';
import '../../widgets/app_loading_indicator.dart';
import 'package:ecocycle/src/widgets/app_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/link.dart';

import '../../services/reverse_geocoding_service.dart';
import '../../services/bin_location_search_service.dart';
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
  const PickupMapPicker({
    super.key,
    this.initialPoint,
    this.geocoder,
    this.searchService,
    this.tileProvider,
    this.title = 'Choose pickup point',
    this.instructions =
        'GPS points nearby? Zoom in and tap your entrance. Add the house or unit number on the next page.',
  });

  final LatLng? initialPoint;
  final ReverseGeocodingService? geocoder;
  final BinLocationSearchService? searchService;
  final TileProvider? tileProvider;
  final String title, instructions;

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
  final _search = TextEditingController();
  List<BinLocationMatch> _matches = [];
  String? _searchError, _searchAddress;
  bool _searching = false;
  int _searchEpoch = 0;
  int _pointEpoch = 0;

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
    _searchEpoch++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _locate() async {
    if (_locating || _resolving) return;
    final epoch = ++_pointEpoch;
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
          kIsWeb ? 'Open this site’s permissions in your browser, allow Location, then try again.' : 'Location access is blocked. Enable it in app settings.',
        );
      }
      if (permission == LocationPermission.denied) {
        throw const _LocationPickerException(
          kIsWeb ? 'Open this site’s permissions in your browser, allow Location, then try again.' : 'Allow location access to use your current position.',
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
      if (!mounted || epoch != _pointEpoch) return;
      final point = LatLng(position.latitude, position.longitude);
      setState(() {
        _devicePoint = point;
        _accuracyMeters = position.accuracy;
        _point = point;
        _searchAddress = null;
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
    _pointEpoch++;
    setState(() => _resolving = true);
    String? address = _searchAddress;
    var lookupFailed = false;
    String? lookupFailureMessage;
    try {
      address ??= await _geocoder.addressAt(point);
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

  Future<void> _searchLocations() async {
    if (_searching || _resolving || widget.searchService == null) return;
    final query = _search.text.trim();
    if (query.length < 3) {
      setState(
        () => _searchError = 'Enter at least 3 characters, or tap the map.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    final epoch = ++_searchEpoch;
    setState(() {
      _searching = true;
      _searchError = null;
      _matches = [];
    });
    try {
      final matches = await widget.searchService!
          .search(query)
          .timeout(const Duration(seconds: 18));
      if (!mounted || epoch != _searchEpoch) return;
      setState(() {
        _matches = matches;
        _searchError = matches.isEmpty
            ? 'No locations found. Try a fuller address or tap the map.'
            : null;
      });
    } catch (error) {
      if (!mounted || epoch != _searchEpoch) return;
      setState(
        () => _searchError = error is BinLocationSearchException
            ? error.message
            : 'Location search is unavailable. Try again or tap the map.',
      );
    } finally {
      if (mounted && epoch == _searchEpoch) setState(() => _searching = false);
    }
  }

  void _chooseMatch(BinLocationMatch match) {
    if (_resolving) return;
    _searchEpoch++;
    _pointEpoch++;
    FocusScope.of(context).unfocus();
    setState(() {
      _point = match.point;
      _searchAddress = match.address;
      _matches = [];
      _searching = false;
      _searchError = null;
    });
    _mapController.move(match.point, 17);
  }

  Widget _searchPanel(BuildContext context, double height) => Material(
    elevation: 3,
    borderRadius: BorderRadius.circular(AppRadii.md),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: height * .65),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.searchService != null) ...[
                TextField(
                  key: const ValueKey('bin-location-search'),
                  controller: _search,
                  enabled: !_resolving,
                  maxLength: 200,
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Search location',
                    hintText: 'e.g. Segamat, Johor',
                    counterText: '',
                    suffixIcon: _searching
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: AppLoadingIndicator(size: 20),
                          )
                        : IconButton(
                            tooltip: 'Search location',
                            onPressed: _resolving ? null : _searchLocations,
                            icon: const Icon(AppIcons.search),
                          ),
                  ),
                  onSubmitted: (_) => _searchLocations(),
                  onChanged: (_) {
                    _searchEpoch++;
                    setState(() {
                      _searching = false;
                      _matches = [];
                      _searchError = null;
                    });
                  },
                ),
                const SizedBox(height: 10),
                if (_searchError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(_searchError!),
                    ),
                  ),
                for (final match in _matches)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(AppIcons.mapPin),
                    title: Text(match.label),
                    subtitle: Text(
                      match.address,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: _resolving ? null : () => _chooseMatch(match),
                  ),
              ],
              Text(
                widget.instructions,
                style: TextStyle(
                  color: context.colors.ink,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: LayoutBuilder(
      builder: (context, size) => Stack(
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
                if (!_resolving) {
                  _searchEpoch++;
                  _pointEpoch++;
                  FocusScope.of(context).unfocus();
                  setState(() {
                    _point = point;
                    _searchAddress = null;
                    _matches = [];
                    _searching = false;
                  });
                }
              },
            ),
            children: [
              TileLayer(
                tileProvider: widget.tileProvider,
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
              const RichAttributionWidget(
                attributions: [
                  TextSourceAttribution('OpenStreetMap contributors'),
                ],
              ),
            ],
          ),
          Positioned(
            top: 16,
            left: 16,
            right: 16,
            child: _searchPanel(context, size.maxHeight),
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
