# Customer Smart Bin navigation

From **Bins**, open a bin's details and choose **Get directions**. This now
opens **Route to Smart Bin** inside ecoCycle. It first shows a full-route
preview with road distance and estimated time. **Start navigation** explicitly
enables live turn guidance and following the GPS marker. **Close preview** or
**End navigation** returns to the bin details. No external map app is launched.

## What the screen does

- Requests device location only after the customer opens navigation.
- Uses current device GPS as the route origin and the selected bin's stored
  latitude/longitude as the destination. The profile pickup address is used
  only for distance estimates on the bin list.
- Uses the existing `OsrmRoadRoutingService.directions` and OpenStreetMap tiles.
  This provides a driving route, visual next-turn guidance, remaining road
  distance and an estimated travel time that excludes live traffic.
- Collects fresh location updates to calculate the preview, without starting
  turn guidance or following the marker automatically. Starting navigation
  requires a route and fresh GPS accurate to 100 m or better.
- After **Start navigation**, follows fresh location updates, with controls to recenter or view the route.
  Leaving the route triggers another road-route request with a minimum
  10-second automatic retry interval. Other automatic refreshes are throttled
  to movement after 25 seconds or route age of 60 seconds.
- Withholds precise turns if GPS accuracy is worse than 100 m; shows an
  approximate route up to 500 m accuracy. Readings older than 40 seconds,
  implausibly future-dated readings and unknown accuracy cannot provide live
  route guidance. A 5-second clock also expires readings when updates stop.
- Shows a near-bin message within 30 m only with fresh GPS accuracy of 30 m or
  better. The user still needs to locate the actual bin entrance/sign.
- Stops its location subscription while backgrounded and when closed; a return
  to the foreground starts with a new GPS reading. Late async responses are
  ignored after closing or restarting navigation.

GPS readings are held in memory. This screen does not write them to Supabase,
start collector location sharing, create QR sessions, verify disposals or award
points. Route requests send the current point and destination to the configured
road-routing provider. The collector's services, screen and tracking logic are
unchanged. The iOS permission description now also explains Smart Bin navigation.

## Testing on a phone

1. Restart the Flutter app. For iOS, rebuild after the permission-description change.
2. Enable Location and grant precise location permission when prompted.
3. Open a real bin's details and choose **Get directions**. Confirm that
   **Route to Smart Bin** stays inside ecoCycle and shows the entire route
   before any turn guidance starts. Check the destination and device marker.
4. Tap **Start navigation**. While moving safely, check that the marker, turn text, remaining distance and
   ETA update. Check the overview and recenter controls.
5. Check rerouting after leaving the route, denied permissions, lost internet,
   background/resume and **End navigation**.

Mobile web needs a secure context: HTTPS, or localhost on the same device.
An HTTP LAN address opened on a phone is not localhost. The geolocator package
documents these web restrictions in its [web setup](https://pub.dev/packages/geolocator#web).

The implementation provides visual driving guidance, without spoken directions
or background navigation. Automated tests use mocked GPS/routes; real movement,
Android/iOS hardware and mobile-browser location permissions require device testing.

## Routing deployment

The existing `ROUTING_BASE_URL` build setting selects the routing endpoint; its
default remains `https://router.project-osrm.org`. This public demo endpoint and
the public map tiles require network access and are external dependencies. For
production, configure suitable routing/tile capacity and service terms. No server
deployment, database migration, new key or package upgrade was needed here.

API reference: [OSRM route service](https://project-osrm.org/docs/v5.5.1/api/#route-service).

## Updating an older Android installation

A previously installed APK retains its packaged code until it is updated.
Hot reload of a separate Chrome run does not update the Android installation.
Build/run this project with the connected Android phone as the target. Preserve
app data when updating; do not uninstall to force a refresh. The obsolete Google
Maps URL helper has been removed from the source. If **Get directions** opens an
external maps app, that behaviour does not match this implementation.
