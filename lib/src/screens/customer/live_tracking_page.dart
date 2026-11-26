import '../../widgets/app_loading_indicator.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/app_models.dart';
import '../../models/pickup_tracking_data.dart';
import '../../models/service_flow_data.dart';
import '../../services/pickup_tracking_store.dart';
import '../../services/road_routing_service.dart';
import '../../theme/app_icons.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_widgets.dart';
import '../../widgets/eco_map.dart';
import '../../widgets/road_route_map.dart';

class LiveTrackingPage extends StatefulWidget {
  const LiveTrackingPage({
    super.key,
    required this.bookingId,
    this.store,
    this.routingService,
  });

  final String bookingId;
  final PickupTrackingStore? store;
  final RoadRoutingService? routingService;

  @override
  State<LiveTrackingPage> createState() => _LiveTrackingPageState();
}

class _LiveTrackingPageState extends State<LiveTrackingPage> {
  PickupTrackingStore get store =>
      widget.store ?? SupabasePickupTrackingStore(Supabase.instance.client);

  Stream<PickupTrackingDetails?>? _details;
  Stream<PickupTrackingLocation?>? _location;
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _refresh();
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  void _refresh() => setState(() {
    _details = store.watchDetails(widget.bookingId);
    _location = store.watchLocation(widget.bookingId);
  });

  Future<void> _pullToRefresh() => refreshPageStream(
    store.watchDetails(widget.bookingId),
    (stream) => setState(() {
      _details = stream;
      _location = store.watchLocation(widget.bookingId);
    }),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Live tracking'),
      actions: [
        IconButton(
          tooltip: 'Refresh tracking',
          onPressed: _refresh,
          icon: const Icon(AppIcons.refresh),
        ),
      ],
    ),
    body: StreamBuilder<PickupTrackingDetails?>(
      stream: _details,
      builder: (context, detailsSnapshot) {
        if (detailsSnapshot.hasError) {
          return _statePage(pickupTrackingErrorMessage(detailsSnapshot.error!));
        }
        if (!detailsSnapshot.hasData) {
          if (detailsSnapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: AppLoadingIndicator());
          }
          return _statePage('This pickup is no longer available.');
        }
        final details = detailsSnapshot.data!;
        return StreamBuilder<PickupTrackingLocation?>(
          stream: _location,
          builder: (context, locationSnapshot) {
            if (locationSnapshot.hasError) {
              return _statePage(
                pickupTrackingErrorMessage(locationSnapshot.error!),
              );
            }
            return _content(details, locationSnapshot.data);
          },
        );
      },
    ),
  );

  Widget _statePage(String message) => AppPage(
    onRefresh: _pullToRefresh,
    maxWidth: 520,
    children: [
      const SizedBox(height: 30),
      SurfaceCard(
        child: Column(
          children: [
            Icon(AppIcons.locationOff, color: context.colors.muted),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: _refresh,
              icon: const Icon(AppIcons.refresh),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _content(
    PickupTrackingDetails details,
    PickupTrackingLocation? location,
  ) {
    final now = DateTime.now();
    final live =
        details.isInProgress && location != null && location.isFreshAt(now);
    final collectorPoint = live ? location.point : null;
    final accuracy = location?.accuracyMeters;
    final routeReady =
        live &&
        accuracy != null &&
        accuracy.isFinite &&
        accuracy >= 0 &&
        accuracy <= maxApproximateRouteAccuracyMeters;
    final lastPoint =
        details.isInProgress && location != null && location.canShowPointAt(now)
        ? location.point
        : null;
    final pickupPoint = details.pickupPoint;
    final mapPoint = collectorPoint ?? lastPoint ?? pickupPoint;
    final pins = <MapPinData>[
      if (pickupPoint != null)
        MapPinData(
          title: 'Pickup address',
          subtitle: details.pickupAddress,
          point: pickupPoint,
          icon: AppIcons.home,
          color: AppColors.blue,
        ),
      if (lastPoint != null)
        MapPinData(
          title: details.collectorName ?? 'Collector',
          subtitle: live ? 'Live position' : 'Last known position',
          point: lastPoint,
          icon: AppIcons.truck,
          color: AppColors.green,
        ),
    ];
    return AppPage(
      onRefresh: _pullToRefresh,
      maxWidth: 520,
      children: [
        ScreenTitle(
          title: 'Your collector',
          subtitle: 'Home collection progress',
          trailing: StatusBadge(
            _statusText(details.bookingStatus),
            color: live ? AppColors.green : AppColors.blue,
          ),
        ),
        const SizedBox(height: 18),
        SurfaceCard(
          child: Column(
            children: [
              InfoRow(
                label: 'Collector',
                value: details.collectorName ?? 'Awaiting assignment',
              ),
              if (details.vehicleNo?.isNotEmpty == true)
                InfoRow(label: 'Vehicle', value: details.vehicleNo!),
              InfoRow(
                label: 'Pickup',
                value:
                    '${formatDay(details.pickupDate)} · ${details.pickupTime}',
              ),
              InfoRow(label: 'Address', value: details.pickupAddress),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _locationStatus(details, location, live, now),
        const SizedBox(height: 18),
        if (mapPoint != null &&
            !const {
              'awaiting_customer',
              'exception_review',
              'completed',
              'cancelled',
              'rejected',
            }.contains(details.bookingStatus)) ...[
          if (routeReady && pickupPoint != null && collectorPoint != null)
            RoadRouteMap(
              origin: collectorPoint,
              destination: pickupPoint,
              pins: pins,
              originAccuracyMeters: accuracy,
              routingService: widget.routingService,
            )
          else
            EcoMap(
              center: _mapCenter(pickupPoint, lastPoint) ?? mapPoint,
              pins: pins,
              movingPinIndex: live && lastPoint != null
                  ? pins.length - 1
                  : null,
              height: 285,
              zoom: pickupPoint != null && lastPoint != null ? 12.8 : 14,
              fitPins: true,
            ),
          const SizedBox(height: 14),
        ],
        SurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Collection progress',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 12),
              _progressRow('Assigned', details.pickupTaskId != null),
              _progressRow(
                'On the way',
                const {
                  'en_route',
                  'arrived',
                  'awaiting_customer',
                  'exception_review',
                  'completed',
                }.contains(details.bookingStatus),
              ),
              _progressRow(
                'Arrived',
                const {
                  'arrived',
                  'awaiting_customer',
                  'exception_review',
                  'completed',
                }.contains(details.bookingStatus),
              ),
              _progressRow('Collected', details.bookingStatus == 'completed'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _locationStatus(
    PickupTrackingDetails details,
    PickupTrackingLocation? location,
    bool live,
    DateTime now,
  ) {
    final status = details.bookingStatus;
    final message = switch (status) {
      'assigned' =>
        'Collector assigned. Tracking begins when the journey starts.',
      'awaiting_customer' =>
        'Inspection submitted. Review the final offer in Activity. '
            'Location sharing has ended.',
      'exception_review' =>
        'A visit exception was reported. Review it in Activity. '
            'Location sharing has ended.',
      'completed' => 'Pickup completed. Location sharing has ended.',
      'cancelled' ||
      'rejected' => 'This pickup is closed. Location sharing has ended.',
      _ when location == null =>
        'Waiting for the collector\'s first GPS update.',
      _ when !location.sharingActive => 'Collector location sharing is paused.',
      _ when !location.canShowPointAt(now) =>
        'Location unavailable. Waiting for a new GPS update.',
      _ when !live => 'Signal delayed. Showing the last known position.',
      _
          when (location.accuracyMeters ?? 1000) >
              maxApproximateRouteAccuracyMeters =>
        'Collector GPS is live but too inaccurate for even an approximate road route.',
      _
          when (location.accuracyMeters ?? 1000) >
              maxPreciseNavigationAccuracyMeters =>
        'Collector GPS is live. The road route starts from an approximate position.',
      _ => 'Collector location is live.',
    };
    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                live ? AppIcons.broadcast : AppIcons.noSignal,
                size: 20,
                color: live ? context.colors.green : context.colors.amber,
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  message,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
          if (location != null && location.updatedAt.isBefore(now)) ...[
            const SizedBox(height: 6),
            Text(
              'Last updated ${_elapsed(now.difference(location.updatedAt))}',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
          ],
          if (location?.accuracyMeters != null)
            Text(
              'GPS accuracy: about +/-${location!.accuracyMeters!.round()} m',
              style: TextStyle(color: context.colors.muted, fontSize: 12),
            ),
        ],
      ),
    );
  }

  Widget _progressRow(String label, bool done) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Icon(
          done ? AppIcons.checkCircleSolid : AppIcons.circle,
          size: 20,
          color: done ? context.colors.green : context.colors.muted,
        ),
        const SizedBox(width: 10),
        Text(label),
      ],
    ),
  );

  LatLng? _mapCenter(LatLng? pickup, LatLng? collector) {
    if (pickup == null) return collector;
    if (collector == null) return pickup;
    return LatLng(
      (pickup.latitude + collector.latitude) / 2,
      (pickup.longitude + collector.longitude) / 2,
    );
  }

  String _elapsed(Duration duration) {
    if (duration.inSeconds < 15) return 'just now';
    if (duration.inMinutes < 1) return '${duration.inSeconds}s ago';
    if (duration.inHours < 1) return '${duration.inMinutes}m ago';
    return '${duration.inHours}h ago';
  }

  String _statusText(String status) => switch (status) {
    'assigned' => 'Assigned',
    'en_route' => 'On the way',
    'arrived' => 'Arrived',
    'awaiting_customer' => 'Review offer',
    'exception_review' => 'Visit exception',
    'completed' => 'Completed',
    'cancelled' => 'Cancelled',
    'rejected' => 'Declined',
    _ => status,
  };
}
