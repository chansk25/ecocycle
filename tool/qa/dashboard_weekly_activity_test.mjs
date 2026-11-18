import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';

const db = new PGlite();
try {
  await db.exec(`
    create role anon; create role authenticated; create role service_role;
    create type app_role as enum ('customer','collector','admin');
    create function current_app_role() returns app_role language sql stable as
      $$select nullif(current_setting('qa.app_role',true),'')::public.app_role$$;
    create table booking_appointment(booking_id integer primary key,item_id integer,pickup_date date,booking_status text);
    create table pickup_task(pickup_task_id integer primary key,booking_id integer,task_status text,arrival_method text,
      proof_image_url text,started_at timestamptz,completed_at timestamptz);
    create table pickup_handover(pickup_task_id integer,verify_method text);
    create table price_appraisal(item_id integer,calculation_breakdown jsonb);
    create table orders(order_id integer,checkout_id integer);
    create table payment(order_id integer,paid_at timestamptz,payment_status text);
    create table marketplace_checkout(checkout_id integer,stripe_session_id text);
    create table disposal_record(disposal_status text,verified_at timestamptz,disposed_at timestamptz,is_demo boolean);
    create temp view times as select ((now() at time zone 'Asia/Kuala_Lumpur')::date-6)::timestamp
      at time zone 'Asia/Kuala_Lumpur' as first_day;
    insert into booking_appointment select i,i,(first_day at time zone 'Asia/Kuala_Lumpur')::date,'completed'
      from times,generate_series(1,7) i;
    insert into pickup_task select i,i,'completed',case when i=2 then 'demo' when i=4 then null else 'gps' end,
      null,first_day-case when i=5 then interval '1 hour' else interval '0' end,first_day+interval '3 hours'
      from times,generate_series(1,7) i;
    insert into pickup_handover select i,case when i=3 then 'demo' else 'code' end from generate_series(1,7) i;
    insert into price_appraisal values (6,'{"demo_seed":true}');
    update pickup_task set task_status='arrived' where pickup_task_id=7;
    insert into orders values(1,1),(2,2),(3,3),(4,4);
    insert into marketplace_checkout values(1,'cs_live_a'),(2,'cs_test_b'),(3,null),(4,'cs_live_d');
    insert into payment select i,first_day,case when i=1 then 'refunded' when i=4 then 'pending' else 'paid' end
      from times,generate_series(1,4) i;
    insert into disposal_record select s,first_day+delta,first_day-interval '2 days',demo from times,(values
      ('accepted',interval '0',false),('accepted',interval '23 hours 59 minutes',true),
      ('accepted',interval '24 hours',true),('accepted',interval '-1 second',false),
      ('accepted',interval '10 days',false),('rejected',interval '1 hour',false)) e(s,delta,demo);
  `);
  const sql = await readFile(new URL('../../supabase/admin_dashboard_weekly_activity_20261118.sql',import.meta.url),'utf8');
  await db.exec(sql);
  await db.exec(sql); // SQL Editor rerun.
  const read = () => db.query('select public.admin_dashboard_weekly_activity() as report');
  await db.exec('set role anon');
  await assert.rejects(read, /permission denied/i);
  await db.exec('reset role; set role authenticated');
  for (const role of ['customer','collector']) {
    await db.query("select set_config('qa.app_role',$1,false)",[role]);
    await assert.rejects(read,/administrator required/i);
  }
  await db.query("select set_config('qa.app_role','admin',false)");
  const {rows:[{report}]} = await read();
  assert.equal(report.days.length,7);
  const first = report.days[0].metrics;
  assert.deepEqual(first.pickups,{real:1,demo:4,unknown:1});
  assert.deepEqual(first.orders,{real:1,demo:1,unknown:1});
  assert.deepEqual(first.deposits,{real:1,demo:1,unknown:0});
  assert.deepEqual(report.days[1].metrics.deposits,{real:0,demo:1,unknown:0});
  for (const day of report.days.slice(2)) {
    for(const series of Object.values(day.metrics)) assert.deepEqual(series,{real:0,demo:0,unknown:0});
  }
  console.log('PASS weekly aggregation, MYT boundaries, demo provenance, access controls and reinstall.');
} finally {
  await db.close();
}

