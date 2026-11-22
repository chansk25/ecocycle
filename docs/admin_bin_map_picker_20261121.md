# Admin Smart Bin map picker

Register Smart Bin and Edit Smart Bin now include **Choose location on map**.
The picker shares the customer address map's layout and adds bin-specific text
plus an explicit place/address search. Manual coordinate entry remains available.

## Workflow

1. Open Register bin or Edit bin and choose the map button.
2. Search for a place/address, press Search or Enter, and choose a result; or
   tap the map directly. Existing coordinates are the initial edit position.
   A new bin has no selected pin until a result or map point is chosen.
3. Zoom in and tap the exact bin position if necessary. Current GPS is optional.
4. Confirm **Use this point**. Latitude and longitude fill automatically.
   An empty address fills when lookup succeeds. An existing address is preserved
   with an optional **Use** suggestion, matching the account address form.
5. Review the location name/address and choose **Save** in the bin form.

Cancelling the picker leaves the form unchanged. Choosing a pin makes no bin
write. Existing server validation, registration idempotency, admin identity checks,
move behavior and connected-ESP32 enablement requirements remain intact. An
account change during picking prevents applying that result or saving it.

Search is submitted explicitly (not on every keystroke); late results from a
previous query are ignored. Search failure does not clear an existing pin.
Reverse lookup failure returns the selected point and allows manual address
entry. GPS is not required for search or tapping. Pending GPS results cannot
overwrite a later manual selection. Map attribution uses the app's compact
OpenStreetMap control to avoid overflow on narrow screens.

## Service and data contract

New Edge Function: `search-bin-locations`. Bearer validation uses Auth.getUser;
an active, non-deleted admin profile is required. Platform legacy JWT checking
is disabled only for this function because the handler performs authentication
itself and supports the project's current token signing setup.

The function uses the already configured server-side `GEOAPIFY_API_KEY`, the
existing `claim_reverse_geocode_slot` server-only rate limiter and the
[Geoapify forward-geocoding API](https://apidocs.geoapify.com/docs/geocoding/forward-geocoding/).
Results prefer Malaysia and can still find places elsewhere. It returns at
most five validated coordinate/address matches. Coordinates, queries, URLs and
keys are not logged by the handler; error responses contain no provider secrets.
No SQL migration, new credential, table, column or bin-record migration is needed.
The existing `reverse-geocode` function is unchanged.

Existing dictionary attributes are retained. The search DTO is transient; its
mapping is documented in `supabase/data_dictionary_contract.md`.

## Validation and deployment

The new picker/service tests cover registration/edit, exact coordinate saving,
manual address preservation, cancellation, lookup failure, empty search,
stale responses, account changes, mobile dark layout and safe service errors.
Twelve server tests cover token/active-admin authorization, query validation,
upstream response validation, rate limiting and credential-safe error handling.
Existing account/address/admin tests also passed. Full-suite validation and
deployment verification are recorded below when complete.

### Completed checks

- Full Flutter suite: **936 tests passed**. The existing address/profile/admin
  subset passed 50 checks; the new picker/service subset passed 14.
- Flutter analysis: **no issues found**; Git whitespace check passed.
- Node/TypeScript server suite: **12 tests passed**. New Edge entrypoint syntax
  check passed. Automated map tests use in-memory tiles and fake search/location
  responses, so they do not claim physical GPS or live geocoder search accuracy.

### Deployment

Only `search-bin-locations` was deployed to shared ecoCycle
(`knhzluuoldxpvipzdmdr`) for this requested search feature. Preflight verified that
the name was unused and the existing Geoapify secret was configured; its value
was neither read nor displayed. Deployment reuses `_shared/api_keys.ts` unchanged.
The new function is ACTIVE at version 1 with handler-enforced authentication.
All ten pre-existing deployed function metadata records are unchanged.

Live checks: OPTIONS returned 200; missing and invalid bearer credentials each
returned the handler's 401 response. These checks created no bins, customer
records or external geocoder searches. No SQL migration was applied and no
existing functions or secrets were replaced. No Git commit or push was made.

Source SHA256:

- `search-bin-locations/index.ts`: `675260BC6A612050D0BBF895ACC0F4223146EE75F9A5AE483263A389A0EF86B0`
- `_shared/bin_location_search.ts`: `5A6C48682402D10719DE5599C62DE5DE232D83BECE43394DF03DE5DD16B64767`

Restart/hot-restart the Flutter app to load the new form and map UI. Test one
real authenticated admin search, then select and confirm its precise map point.
Existing latitude/longitude inputs remain editable before the normal Save.
