-- Read-only health check for this feature's job only; never invokes the monitor.
begin;
set transaction read only;
select jsonb_build_object(
  'read_only',current_setting('transaction_read_only'),
  'runtime',(select jsonb_build_object('started_at',started_at,'last_run_at',last_run_at)
    from smart_bin_notification_private.runtime where singleton),
  'job',(select jsonb_build_object('active',j.active,'schedule',j.schedule,
    'latest_run',(select jsonb_build_object('status',d.status,'start_time',d.start_time,'end_time',d.end_time,'message',d.return_message)
      from cron.job_run_details d where d.jobid=j.jobid order by d.start_time desc limit 1))
    from cron.job j where j.jobname='ecocycle-smart-bin-notifications')
) as smart_bin_notification_monitor_health;
rollback;
