-- Owner-requested map appearance demo, 5 November 2026.
-- DATA ONLY: no schema changes, devices, telemetry, sessions or rewards.
-- Coordinates are illustrative offsets near the existing Tarumt Johor marker.
-- These are not real disposal points. Inactive locations prevent QR issuance.
-- Run as one statement. A duplicate demo bin code rolls back all six inserts.
with examples(location_name, latitude, longitude, bin_code, fill_level, status) as (
  values
    ('DEMO - Available (visual test only)', 2.46583523, 102.90192909,
     'DEMO-JHR-AVAILABLE', 25.00, 'normal'),
    ('DEMO - Almost full (visual test only)', 2.46583523, 102.90492909,
     'DEMO-JHR-ALMOST-FULL', 80.00, 'almost_full'),
    ('DEMO - Full (visual test only)', 2.46283523, 102.90492909,
     'DEMO-JHR-FULL', 95.00, 'full')
), demo_locations as (
  insert into public.bin_location
    (location_name, address, latitude, longitude, operating_status)
  select location_name,
    'DEMO ONLY - illustrative map position, not a real collection point.',
    latitude, longitude, 'inactive'
  from examples
  returning location_id, location_name, operating_status
), demo_bins as (
  insert into public.smart_bin
    (location_id, bin_code, fill_level, status, last_updated)
  select l.location_id, e.bin_code, e.fill_level, e.status, now()
  from examples e join demo_locations l using (location_name)
  returning bin_id, location_id, bin_code, fill_level, status
)
select b.bin_code, b.fill_level, b.status, l.location_name, l.operating_status
from demo_bins b join demo_locations l using (location_id)
order by b.bin_code;
