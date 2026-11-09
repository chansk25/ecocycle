import 'package:latlong2/latlong.dart';

bool validMapCoordinates(double? latitude, double? longitude) =>
    latitude != null &&
    longitude != null &&
    latitude.isFinite &&
    longitude.isFinite &&
    latitude >= -90 &&
    latitude <= 90 &&
    longitude >= -180 &&
    longitude <= 180;

/// Geodesic utility only. Customer distance displays and Nearby ranking use
/// SmartBinRoadDistances (driving routes), never this straight-line calculation.
double? smartBinDistanceKm(LatLng? origin, double latitude, double longitude) {
  if (origin == null ||
      !validMapCoordinates(origin.latitude, origin.longitude) ||
      !validMapCoordinates(latitude, longitude)) {
    return null;
  }
  return const Distance(
    roundResult: false,
  ).as(LengthUnit.Kilometer, origin, LatLng(latitude, longitude));
}

String formatSmartBinDistance(double distance) => distance > 0 && distance < .1
    ? '<0.1 km'
    : '${distance.toStringAsFixed(1)} km';
