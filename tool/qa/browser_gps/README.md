# EcoCycle mock GPS companion

This replaces the older in-app Auto/Manual navigation demonstration. It changes
only a new isolated browser's reported location through Chromium's DevTools
Protocol. EcoCycle reads those locations through its normal browser Geolocation
API, Geolocator and DeviceSmartBinPositionSource. There is no JavaScript API
replacement, direct map position injection or five-percent Dart player.

## Direct demo website link — 24 November 2026

Run `tool/qa/install_mock_gps_link.ps1` once on the presentation laptop. It builds
the demo website outside the repository and registers the current user's
`ecocycle-mock-gps:` URL handler. It needs Node.js 22+, Edge/Chrome and Flutter
for that initial build. It requires no administrator account, browser extension,
startup task or changes to an existing browser profile.

After setup, use **Get directions → Mock GPS demo** in your ordinary EcoCycle
browser. Accept the browser's **Open** prompt if shown. The selected bin and
starting point are sent automatically. The handler starts the dedicated local
service on `127.0.0.1:49685` if needed and opens its controlled demo website.
The website uses the production navigation screen without sign-in or database
access. Navigation follows automatically once GPS and the road route are ready.
Click **Start movement**. Pause, Restart and
speed controls remain available. **End test** closes the demo session.

No pasted app address, manually launched command window or repeated assistance
is needed. Without a fresh usable location, the source app asks for a starting
point on its map first. Further clicks reuse the same demo service/window and
load the newly selected bin paused. The ordinary app keeps its own location.
In an already controlled full EcoCycle browser, the existing in-app controls
continue to work instead of opening another website.

The handler runs the fixed Node script with a single validated URL argument,
without invoking a shell. The URL can contain only a bounded navigation request;
it cannot select commands, executable paths, websites, ports or browser profiles.
Coordinates go to the local companion and normal OSRM routing, not a new backend.
Authentication data is not copied. The browser's external-app confirmation is
left enabled. This is desktop Windows presentation support, not phone mock GPS
and not an ordinary public website that can change a visitor's physical GPS.

To rebuild after source updates, run the installer again. To remove only this
link registration, run `tool/qa/install_mock_gps_link.ps1 -Uninstall`.
`-SkipBuild` is available when the current external build is already prepared.

## Optional: run the full app inside the controlled browser

1. Run the updated EcoCycle web app, then double-click
   `F:\ecocycle\tool\qa\start_browser_gps.cmd` in File Explorer.
   Keep its command window running. No separate Flutter preview build is needed.
2. Paste the full EcoCycle localhost address into the setup form and click
   **Open EcoCycle**. The same test browser tab navigates to your full app.
   Sign in normally in this isolated profile; no existing login is copied.
3. Inside that EcoCycle window, open a Smart Bin's **Get directions**, then **Mock GPS demo**.
   The button uses a fresh location when available, or asks you to tap the map
   to select a starting point. If the companion is not running, the page explains
   how to start it.
4. The controls appear inside the existing navigation page. Click **Start movement**
   to start normal turn guidance and browser movement together. Pause/Restart,
   travel speed and 1×/5×/10×/20× playback are available. Restart returns to the
   start and stays paused without reloading the app or opening another viewer.
5. **End demo** clears the override and reacquires ordinary browser location.
   Leaving navigation ends its owned demo session. Closing the test browser or
   pressing Ctrl+C in the command window also ends it.

The main app's old internal demo player has been removed. This desktop web
feature requires the local companion because an ordinary website cannot change
its own physical GPS or attach a debugger to its browser. The source app's GPS
is untouched; the full EcoCycle app runs inside the controlled presentation browser.
In full-app mode there is no popup or iframe handoff during navigation. The bridge carries only
commands and status; actual position updates still come from the browser's
native Geolocation API after Chromium emulation.

The in-app controls show the coordinates sent to Chromium. The app independently
receives them through its normal Geolocation adapter. Updates occur every second.
Pause keeps the same point fresh. Route interpolation uses metres and speed,
not a fixed percentage. A paused valid route stays steady. A brief Chromium
POSITION_UNAVAILABLE pulse is allowed 350 ms to recover before showing loss;
permission errors and lasting loss still stop navigation. Local diagnostics
record errors, page loads and road requests in memory.

The navigation display recalculates remaining distance and ETA (including seconds)
from each fresh location, even when viewing a route preview. A muted travelled
section joins the green remaining road at the animated marker. The demo opts into
automatic navigation; an ordinary customer navigation page still requires Start
navigation. Overview/manual panning suspends following until recenter is used.

A selected bin may be beyond the last driving-road point. The companion shows
its endpoint offset when greater than 30 m, ends replay at the real road end,
and never claims that simulated movement verifies a real visit. Points over
100 m from a road are rejected for the starting location. The default launcher
waits for EcoCycle: it does not start an unrelated sample route.

The handoff carries only start coordinates and the bin's navigation attributes.
No login/cookie, reward, wallet or disposal data is copied by the companion.
The full app uses its normal Supabase authentication and business services;
the mock GPS feature itself writes no business records and needs no SQL or
Edge Function deployment. Internet is required for OSRM
and map tiles. Selected route coordinates go to the same public OSRM provider
used by the app. Node.js 22+ and Edge/Chrome are required; no paid API, browser
extension, phone mock-location app or new Python package is needed.

## Rebuild after Flutter source changes

```powershell
& 'F:\ecocycle\tool\qa\start_browser_gps.ps1'
```

Both launchers open the setup form without a preview build. PowerShell accepts
`-AppUrl 'http://localhost:50869/#/subsystem'` to open the full app directly.
Only automated sample checks need the optional `-BuildPreview` output. Those builds go to
`F:/StudioProjects1/EcoCycle_Local_Artifacts/browser-gps-2026-11-24/web/`.
Restart/hot-restart a running Flutter development app to load its updated button.

The local server binds only 127.0.0.1, validates control tokens and Origin/Host,
and starts a fresh temporary browser profile with a loopback debugging port.
Only the chosen local app origin receives test geolocation permission. The
control bridge accepts commands only from its top-level app document. It never attaches to
an existing personal browser. The health endpoint exposes only a protocol ID
and connection flag for the main app's preflight. Do not sign in to unrelated
services in this test profile.

## Checks

```powershell
node --test tool/qa/browser_gps/route.test.mjs tool/qa/browser_gps/handoff.test.mjs
node --test tool/qa/browser_gps/browser.test.mjs
node --test tool/qa/browser_gps/full_app.test.mjs
node --test tool/qa/browser_gps/demo_link.test.mjs
```

The browser check uses its own headless profile and explicit `--sample` switch
only as an initial fixture, then exercises the same selected-bin handoff as
EcoCycle. It checks actual browser location callbacks, 70-second paused stability,
selected-bin identity/coordinates, invalid handoffs, movement, restart, arrival,
control API protection and shutdown. `test/mock_gps_demo_test.dart` checks the
in-app controls, starting-point selection, unchanged device source, ending the
override and failures. The full-app integration test checks the native browser
API and prepare/play/pause/restart/end in one original app document without reloads.
The direct-link test checks URL validation, service cold start, browser GPS
observations, movement, pause and reuse for another bin.

Official mechanism references:
[Chromium geolocation override](https://chromedevtools.github.io/devtools-protocol/tot/Emulation/#method-setGeolocationOverride),
[Chrome geolocation emulation](https://developer.chrome.com/docs/devtools/sensors),
[isolated debugging profiles](https://developer.chrome.com/blog/remote-debugging-port).
