-- Reuse the existing deadline and command fields. A capture accepted by the
-- intake station reserves the same bounded finishing window at any point in
-- the visit. A new capture still cannot be claimed after the public timer.
begin;
set local lock_timeout='8s';
set local statement_timeout='30s';

create or replace function smart_bin_private.extend_disposal_evidence() returns trigger
language plpgsql set search_path = '' as $$
declare s public.qr_code_session; base timestamptz; stamp timestamptz; until timestamptz;
begin
  if old.claimed_at is not null or new.claimed_at is null
     or new.kind not in ('capture','open_tray') then return new; end if;
  select * into s from public.qr_code_session where qr_session_id=new.qr_session_id for update;
  stamp:=new.claimed_at;
  if s.closed_at is not null or s.verified_at is null or stamp>=s.evidence_deadline then
    return new;
  end if;
  base:=s.verified_at+interval '5 minutes';
  if new.kind='capture' then
    if stamp>=base then return null; end if;
    if stamp<base-interval '45 seconds' and not exists(
      select 1 from smart_bin_private.station_command where qr_session_id=s.qr_session_id
        and kind='open_intake' and claimed_at is not null
    ) then return new; end if;
    until:=base+interval '60 seconds';
    new.expires_at:=least(until,greatest(new.expires_at,stamp+interval '35 seconds'));
  else
    until:=least(base+interval '95 seconds',stamp+interval '35 seconds');
    new.expires_at:=greatest(new.expires_at,until);
  end if;
  update public.qr_code_session set evidence_deadline=greatest(evidence_deadline,until)
    where qr_session_id=s.qr_session_id and evidence_deadline<until;
  return new;
end $$;

commit;
