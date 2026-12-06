-- OPTIONAL. Puts the audit entries that already exist into the same wording
-- as new ones ("<reference>: <what happened>"). Run AFTER
-- audit_trail_gaps_20261206.sql. Safe to reapply.
--
-- Only the readable `summary` text of booking, order, listing and collector
-- account entries changes. Who acted, the action, the target, the details and
-- the time of every entry stay exactly as recorded. Skip this file if the
-- original sentences should be kept as they were written.
begin;

update public.audit_log a
set summary = left(private.audit_summary_text(a.action, a.target_type,
  a.target_id, a.summary, a.details, false), 300)
where a.target_type in ('booking', 'order', 'product', 'user')
  and private.audit_summary_text(a.action, a.target_type, a.target_id,
    a.summary, a.details, false) is distinct from a.summary;

commit;
