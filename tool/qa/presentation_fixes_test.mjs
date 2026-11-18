import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const db = new PGlite({ extensions: { pgcrypto } });
const file = (name) => readFile(new URL(name, import.meta.url), 'utf8');
const migration = await file('../../supabase/presentation_fixes_20261118.sql');
const query = async (sql, params = []) => (await db.query(sql, params)).rows;
const buyer = randomUUID(), other = randomUUID();
try {
  await db.exec(await file('bootstrap.sql'));
  const baseline = (await file('database_test.mjs')).split('const migrations = [')[1].split('];')[0];
  const scripts = [...baseline.matchAll(/'([^']+\.sql)'/g)].map(m => m[1]);
  for (const name of [...scripts, 'feedback_security_20261102.sql', 'marketplace_feedback_20261102.sql']) {
    await db.exec(await file('../../supabase/' + name));
  }
  const accounts = [[buyer,'sunranchan8@gmail.com','customer'], [other,'other@example.invalid','customer'],
    [randomUUID(),'admin@ecocycle.com','admin'], [randomUUID(),'chansoonkit1225@gmail.com','collector']];
  for (const [id,email,role] of accounts) {
    await query('insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())',[id,email]);
    await query('update public.profiles set role=$2 where id=$1',[id,role]);
  }
  await db.exec(await file('../../supabase/marketplace_demo_seed.sql'));
  await query("insert into notification(recipient_id,category,event_key,title,body,related_type,related_id) values($1,'collection','qa','History','Pickup BK-EC0C0000','booking','ec0c0000-0000-4000-8000-000000000301')",[buyer]);
  await db.exec(migration);
  await db.exec(migration);
  const bookings = await query("select private.ref_code('BK',booking_id) ref from booking_appointment order by booking_id");
  assert.deepEqual(bookings.map(b=>b.ref), ['BK-DEMO-301','BK-DEMO-302','BK-DEMO-303']);
  assert.equal((await query("select body from notification where event_key='qa'"))[0].body,'Pickup BK-DEMO-301');
  const raw = "insert into booking_appointment(booking_id,customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) select $1,customer_id,item_id,pickup_address,current_date-70,'11:00-13:00','cancelled' from booking_appointment limit 1";
  await query(raw,['11112222-0000-4000-8000-000000000001']);
  await assert.rejects(()=>query(raw,['11112222-0000-4000-8000-000000000002']),e=>e.constraint==='booking_display_reference_unique');
  const normal = await query("insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) select customer_id,item_id,pickup_address,current_date-70,'11:00-13:00','cancelled' from booking_appointment limit 1 returning private.ref_code('BK',booking_id) ref");
  assert.match(normal[0].ref,/^BK-[0-9A-F]{8}$/);
  console.log('PASS rerun, preserved booking IDs, three legacy references and historical message, unique guard and default allocation');
  await query("delete from notification");
  await query("insert into notification(recipient_id,category,event_key,title,body,created_at,read_at) select $1,'collection','qa',i::text,'Test',case when i=1 then now()-interval '1 year' else now() end,case when i=1 then null else now() end from generate_series(1,103) i",[buyer]);
  await query("insert into notification(recipient_id,category,event_key,title,body) values($1,'market','qa','Other customer','Test')",[other]);
  await query("select set_config('request.jwt.claim.sub',$1,false)",[buyer]);
  await db.exec('set role authenticated');
  const page = async (before=null) => (await query('select public.my_notification_page($1,$2) p',[before?.created_at ?? null,before?.notification_id ?? null]))[0].p;
  const latest=await page();
  assert.equal(latest.rows.length,100); assert.equal(latest.unread,1); assert.equal(latest.has_more,true);
  assert.ok(latest.rows.every(n=>n.read_at && n.recipient_id===buyer));
  const older=await page(latest.rows.at(-1));
  assert.equal(older.has_more,false); assert.equal(older.rows.length,3); assert.equal(older.rows.at(-1).title,'1');
  assert.equal(new Set([...latest.rows,...older.rows].map(n=>n.notification_id)).size,103);
  await query('select public.mark_notifications_read()');
  assert.equal((await page()).unread,0);
  await query("select set_config('request.jwt.claim.sub',$1,false)",[other]);
  assert.equal((await page()).unread,1);
  console.log('PASS older-only unread, tied cursor pagination, account isolation, mark all across pages');
} finally {
  await db.close();
}
