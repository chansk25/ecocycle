-- Read-only checks, AFTER both collector_planning SQL files have been run.
select table_name,column_name,data_type,is_nullable
from information_schema.columns
where table_schema='public' and (table_name in ('collection_service_area','collector_schedule_template')
 or (table_name='collector_schedule' and column_name in ('service_area_id','template_id','schedule_source'))
 or (table_name='booking_appointment' and column_name='service_area_id'))
order by table_name,ordinal_position;

select jobid,jobname,schedule,active
from cron.job where jobname='ecocycle-extend-collector-schedules';
select start_time,end_time,status,return_message
from cron.job_run_details
where jobid in (select jobid from cron.job where jobname='ecocycle-extend-collector-schedules')
order by start_time desc limit 10;

select name,is_active,latitude,longitude,radius_km from public.collection_service_area order by name;
select collector_id,service_area_id,is_active,auto_extend,effective_from,effective_to,
 last_generated_at,last_generation_error from public.collector_schedule_template;
select work_date,time_slot,service_area_id,schedule_status,schedule_source,count(*) as staff_slots
from public.collector_schedule
where work_date between (now() at time zone 'Asia/Kuala_Lumpur')::date
 and (now() at time zone 'Asia/Kuala_Lumpur')::date+30
group by work_date,time_slot,service_area_id,schedule_status,schedule_source
order by work_date,time_slot;

-- Expected 0 if the existing teammate Reward projection is installed and consistent.
select count(*) as reward_balance_mismatches
from public.reward_account a join public.customer c using(customer_id)
join public.profiles p on p.id=c.user_id where a.total_points is distinct from p.reward_points;
