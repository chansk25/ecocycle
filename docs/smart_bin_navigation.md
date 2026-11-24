# Customer Smart Bin navigation

## Live progress and route drawing — 24 November 2026

The standalone Mock GPS website now starts navigation automatically once the
production GPS reading and road route are usable. Start movement is the only
presentation start button. Normal EcoCycle navigation still requires explicit
Start navigation. Both preview and active guidance calculate remaining distance
and ETA from each fresh GPS position, rather than preview displaying the original
full-route totals. ETA includes seconds and remains estimated driving time,
independent of the demo's playback multiplier.

The road path is split at the nearest point on the route: the travelled part
is muted, and the remaining part is green. Both portions use the same animated
position as the marker, so their join moves with it. Demo navigation follows the
marker automatically; using the overview or dragging the map still suspends
following until recenter is selected. Stationary pause/rerouting safeguards and
the production browser location adapter remain intact. Route-split points and
remaining seconds are derived in memory, never saved as journey/GPS records.

## Direct Mock GPS website link — 24 November 2026

The button now opens the selected bin's demo website from an ordinary app browser.
One-time Windows setup (`tool/qa/install_mock_gps_link.ps1`) registers the local
`ecocycle-mock-gps:` handler. A button click supplies only the bin navigation
projection and start point; the handler automatically starts/reuses the dedicated
loopback companion and controlled browser. No copied app URL or demo sign-in is
needed. The browser may ask the user to open the registered handler.

The website embeds the production navigation screen with its production browser
location adapter. Chromium's geolocation emulation still supplies the positions;
this is not a return to the old Dart percentage player. The source app's normal
GPS is unchanged. A missing starting position asks for a map tap. Additional bin
clicks reuse one demo session and start paused. End test closes that session.
The optional full-app mode below still supports its existing in-app controls.
See [setup, uninstall and checks](../tool/qa/browser_gps/README.md).

## Mock GPS presentation — replaces internal playback, 24 November 2026

The old in-app Auto/Manual/five-percent player has been removed. **Mock GPS demo**
on the existing navigation page now prepares the selected Smart Bin and a starting
point through the browser GPS companion, with controls inside the full app. It does not substitute a Dart position
stream or inject coordinates directly into the app's map.

1. Start `tool/qa/start_browser_gps.cmd` once on the presentation laptop. Leave
   its command window running. Paste your running EcoCycle localhost URL into
   the setup form. That same test browser tab opens the full app. Sign in normally.
2. In that EcoCycle window, open **Bins → bin details → Get
   directions → Mock GPS demo**. A fresh usable location supplies the start.
   Without one, tap the map to choose a mock starting point. That choice does
   not overwrite the original page's device position.
3. The companion prepares the road route to that exact bin. The controls appear
   inside the existing navigation page, with no popup or separate viewer.
4. Click **Start movement**. Pause, Restart, travel
   speed and playback acceleration operate the browser's reported geolocation.
   Restart returns to the start and stays paused without reloading the app.
5. **End demo** clears the override and reacquires normal location in the same
   app. Leaving navigation also ends its owned demo. No existing personal
   browser profile is attached.

A desktop browser cannot grant itself access to change its own physical GPS.
The local companion is therefore required once per presentation session. The
in-app button checks the origin-scoped control bridge; outside the controlled
browser it explains how to open the full app there. The button is unavailable
in native mobile builds. The setup form accepts only local HTTP app addresses.

The handoff contains only a version, start coordinates and a navigation projection
of the selected bin: `id`, `binCode`, `locationName`, `address`, `latitude`,
`longitude`. It contains no login, token, wallet or disposal data. The control
bridge uses an isolated top-level document context. A new
route starts paused, follows real OSRM driving geometry by metres/second, and
stops at the road endpoint. A bin farther than 30 metres from that endpoint is
shown as such; simulation never invents a straight road across that gap or proves
physical arrival. Internet remains necessary for OSRM and map tiles.

The data path is **companion → Chromium geolocation override → browser Geolocation
API → Geolocator → DeviceSmartBinPositionSource → normal navigation**. Coordinates
update every second, including fresh stationary readings when paused. The
presentation is always labelled Simulated GPS. No GPS, QR, reward, collection,
arrival or disposal record is written by the demonstration.

### Stationary reading and Chromium recovery safeguards

Fresh stationary updates do not re-request an existing valid road route.
Timed refresh requires displacement (80 m after 25 seconds, or 20 m after
60 seconds); off-route/missing-route retries and manual refresh remain available.
Duplicate points avoid unnecessary camera moves.

Chromium can emit POSITION_UNAVAILABLE immediately before its valid override
reading. Only that update error receives a bounded 350 ms recovery when the
previous position is fresh. A valid update preserves the route. Lasting loss,
permission denial, invalid positions and stream closure still stop guidance.
Local diagnostics count these errors, iframe loads and road requests in memory.
The real-browser regression checks 70 seconds paused with one iframe load and
one road request, then selected-bin handoff, movement, restart and arrival.

See [companion setup and validation](../tool/qa/browser_gps/README.md). Preview
builds stay outside Git under
`F:/StudioProjects1/EcoCycle_Local_Artifacts/browser-gps-2026-11-24/web/`.
No database, persistent model, schema or package change is required.

The full app authenticates and accesses business services normally. The companion
does not copy cookies or credentials. The mock feature itself writes no business
records. The browser integration fixture verifies control actions and native
geolocation callbacks in one original app document, with no popup or reload.

Validation for the in-app revision: 41 affected Flutter tests, 11 Node/browser
checks, Flutter analysis, and both the full-app and navigation-fixture web builds
passed. The browser checks include actual native geolocation callbacks and
70-second paused stability. A freshly built full app was opened in its controlled
browser with the “Mock GPS browser · Ready” indicator. An authenticated customer
journey in that fresh profile still requires the customer's normal sign-in.

## Normal navigation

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
  10-second automatic retry interval. Other automatic refreshes require at
  least 80 metres of displacement after 25 seconds, or 20 metres after 60
  seconds. Stationary readings do not refresh an existing valid road route.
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

## Browser location fix — 20 November 2026

The installed `geolocator_web` 4.1.4 adapter constructs `Position` with the
browser's numeric accuracy, but does not set the newer `hasAccuracy` flag.
That flag defaults to false. The previous navigation source therefore replaced
valid browser accuracy with infinity, preventing any route request and showing
an indefinite waiting message, even with location permission granted.

The foreground Smart Bin position mapper now accepts a positive, finite browser
accuracy when the presence flag is absent. Missing web accuracy falls back to zero
in the plugin; this remains unknown rather than being treated as perfect GPS.
Native readings still honor the presence flag. Invalid numeric accuracy remains
unknown and original coordinates/timestamps are retained.

Freshness (40 seconds), approximate preview accuracy (500 m), precise navigation
accuracy (100 m), permission handling and collector tracking are unchanged. The
page now distinguishes unknown accuracy, overly coarse readings, stale readings
and invalid device timestamps. It shows finite reported uncertainty even when a
reading cannot be used, with Retry location guidance. No database or IoT changes
are involved.

Reload the running web app with the updated code, reopen **Get directions** and
allow location. If the browser reports uncertainty greater than 500 m, a route
is still withheld; use Retry location or test on a phone with a more precise fix.
Automated tests cover the missing-flag regression, browser/native conversion,
unknown/invalid accuracy and route recovery. Physical GPS testing remains needed.
The 38 focused location/routing tests passed and Flutter analysis found no issues.
An additional headless Chrome run could not finish in this environment: the
prebuilt Flutter runner referenced a missing build-machine browser asset; the
source-runner retry remained at browser-suite loading and was stopped. No actual
browser/device GPS success is claimed by those checks.
