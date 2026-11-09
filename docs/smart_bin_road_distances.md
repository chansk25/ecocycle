# Smart Bin driving distances

Home, Bins cards, Nearby sorting and details use road distances from the current
customer's saved pickup/home map pin. Get directions still uses foreground GPS.
The existing collector routing service is unchanged.

SmartBinRoadDistances uses the existing ROUTING_BASE_URL and OSRM table/v1/driving
with sources=0, explicit destinations and annotations=distance. These are distances
along the fastest driving routes, not straight lines, not necessarily the shortest
road paths, and not adjusted for live traffic.

- At most 40 destinations per batch, sequentially. The default OSRM source spaces
  batch starts by at least one second. Duplicate coordinates and pending work are
  shared across Home, Bins and details in the customer shell.
- Successes cache for ten minutes; failures for one minute; at most 500 route
  pairs in memory. No Supabase, profile, SharedPreferences or log writes. The
  shell's owned cache is cleared on disposal/logout.
- Keys use both exact endpoints. Profile/bin pin edits recalculate results; late
  results for an old input snapshot cannot replace current values. Fill updates,
  search, filters and pagination reuse fresh routes.
- Previous successful results remain visible while refreshing expired entries.
  Failed refreshes become Route unavailable, never straight-line substitutes.
- Missing profile pins show Distance unavailable with the existing profile hint.
  Pending unknown values show Calculating route. Failed/unreachable routes show
  Route unavailable and sort last. Home shows the three nearest routed bins;
  when none route, View bins remains available to browse all locations.
- Invalid numbers/dimensions and road snap offsets above 1 km are rejected. No
  fallback_speed is enabled. No QR, reward, hardware or backend changes.
- Details opened during a request receives the finished distance without reopening.
  Back, directions and Dispose preserve their existing workflows.

Default router: https://router.project-osrm.org (public demo; no service guarantee).
A managed/self-hosted router can use the existing build setting for production.
Protocol: https://project-osrm.org/docs/v26.6.1/http.html#table-service
Policy: https://github.com/Project-OSRM/osrm-backend/wiki/Demo-server

Validation includes HTTP fixtures, cache/ordering/race widget checks and a single
read-only public-coordinate smoke request: HTTP 200, code Ok, 1888 metres. This
was not a customer's saved address or a physical driving/GPS trial.
