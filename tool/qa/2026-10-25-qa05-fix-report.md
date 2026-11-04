# QA05 — Map address recognition: fix and regression

Date: 25 October 2026 (Asia/Kuala_Lumpur)

Result: **PASS for the tested profile and booking address workflows.**
Scope: QA05 only. The earlier seven-issue regression report remains a historical
record; other issue statuses are not changed by this follow-up.

## Confirmed cause

The original deployed Supabase `reverse-geocode` function received HTTP 403
from public Nominatim. The client returned HTTP 503 with the safe diagnostic
`code=upstream_http; upstream=403` at 03:02:58 UTC. Cache and throttle tables
and server-role permissions already existed. Missing map data was therefore
not the explanation for the failed test point.

## Changes

- Replaced the Nominatim request with server-side Geoapify reverse geocoding.
- Added `GEOAPIFY_API_KEY` as a Supabase Edge Function secret, supplied directly
  by the project owner. No credential was copied into Flutter or source files.
- Deployed `reverse-geocode` version 4; function status ACTIVE; JWT verification
  remains enabled. Authentication and coordinate validation remain in place.
- Kept OpenStreetMap map tiles. Added a clickable Geoapify attribution link
  alongside OSM attribution in the map picker.
- Preserved exact pickup coordinates and editable addresses. Existing typed
  addresses require **Use** before replacement; **Keep my address** dismisses
  the suggestion without removing the pin.
- Separated provider failure, sign-in failure, rate limiting, malformed replies
  and genuine no-address results. Provider failures no longer appear as an
  absence of mapped address data.
- Kept the existing shared request throttle and positive cache (30 days).
  Empty results now expire after 5 minutes; provider errors are never cached.

## Automated verification

| Check | Result |
| --- | --- |
| Flutter service, map picker and profile-address tests | 15 passed |
| Deno Geoapify adapter and cache tests | 12 passed |
| `flutter analyze --no-pub` | No issues found |
| `deno check supabase/functions/reverse-geocode/index.ts` | Passed |
| `git diff --check` | Passed |

Tests cover exact coordinates, editable suggestions, pin preservation on
failure, 429 retry limits, empty results, malformed replies, HTTP 401/403/404/
429/500, network failure, timeout classification, missing credentials,
invalid coordinates, safe errors, address length and cache expiry.

## Actual cloud and UI verification

Environment: Flutter Debug web app at `127.0.0.1:51375`, an existing authenticated
Customer A session and the real Supabase project `knhzluuoldxpvipzdmdr`.
No mocked response was used for the following checks.

| Scenario | Observed result |
| --- | --- |
| Profile > Pickup address > Change map point > Use this point | Geoapify returned a readable address in Batu Pahat; **Address found for this pin** displayed |
| Adopt suggestion | **Use** populated the address field and preserved the selected pin |
| Manually edit and save | A clearly marked QA05 address was saved; Supabase `profiles.address` contained the edited value |
| Reload profile | **Refresh profile** retrieved and displayed the saved edited address |
| Restore test data | Original address restored in both `profiles.address` and `customer.default_address`; original pin retained |
| Existing quote > Arrange pickup > Edit pickup point | Same address suggestion displayed successfully in Booking |
| Keep original booking address | **Keep my address** removed the suggestion and retained **Pickup point selected** |
| Repeat lookup | Cache timestamp and global upstream-slot timestamp remained unchanged; no additional provider request was needed |

Exact pin: latitude `1.869805`, longitude `102.9462233`. The UI displays five
decimal places; rounded cache keys are `186981` and `10294622`.

First successful cache write: `2026-10-25T03:11:54.552Z`.
Upstream slot after both successful UI lookups: `2026-10-25T03:11:54.950312Z`.
The returned suggestion includes a nearby business name and Jalan Setia Jaya
Utama, 83050 Batu Pahat, JHR, Malaysia. Reverse geocoding provides the nearest
mapped address, not a guarantee of the correct house number or entrance.

No new booking was submitted. Original customer address was restored after
the temporary save-and-reload test.

Evidence:

- `F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/qa05-geoapify-2026-10-25/01-address-found.png`
- `F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/qa05-geoapify-2026-10-25/02-booking-address-found.png`
- `results/qa05-geoapify-2026-10-25/cloud-verification.json`

## Supabase and report impact

The existing Supabase installation requires **no new SQL, tables or columns**.
The owner-supplied secret is present and the updated function is already
deployed. Project 1 section 4.2.2 attributes remain unchanged. The existing
operational cache and throttle tables continue to be used.

Suggested FYP2 architecture explanation:

> OpenStreetMap provides the map display for pickup location selection.
> After confirmation of a map point, an authenticated Supabase Edge Function
> sends the selected coordinates to the Geoapify Reverse Geocoding API and
> returns an editable address suggestion. The exact selected coordinates
> remain the pickup location. Supabase stores the confirmed address and
> coordinates for collection and navigation. The Geoapify API key remains
> in Supabase Edge Function Secrets. Address recognition operates separately
> from the locally developed AI price appraisal model.

Limits: actual UI regression used the Flutter web build, not a physical
Android device. Exception/rebooking uses the same map picker and service;
no new exception case was created during this focused retest. Geoapify
availability, map coverage and account quota still apply.
