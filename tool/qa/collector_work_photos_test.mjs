// Isolated PostgreSQL with the repository's Supabase Auth and Storage fixtures.
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';

const db = new PGlite({ extensions: { pgcrypto } });
const root = new URL('../../supabase/', import.meta.url);
const query = async (sql, args = []) => (await db.query(sql, args)).rows;
const scalar = async (sql, args) => Object.values((await query(sql,args))[0])[0];
async function actor(user) {
  await db.exec('reset role');
  const role = user ? 'authenticated' : 'postgres';
  await query("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)", [user ?? '', role]);
  if (user) await db.exec('set role authenticated');
}
const bucket = 'collector-work-photos';
const object = (path) => query('insert into storage.objects(bucket_id,name) values($1,$2)', [bucket,path]);
const visible = async (path) => (await query('select name from storage.objects where bucket_id=$1 and name=$2', [bucket,path])).length === 1;
const submit = path => query('select collector_submit_work_photo($1)',[path]);
const review = (id,path,approve) => scalar('select admin_review_collector_work_photo($1,$2,$3)', [id,path,approve]);
const staff = id => query('select * from staff_collector_work_photos(array[$1::uuid])',[id]);
const identity = booking => query('select * from customer_pickup_collectors(array[$1::uuid])',[booking]);
const track = booking => scalar('select customer_tracking_details($1)',[booking]);
const assign = (booking,id) => query('select admin_assign_pickup($1,$2)', [booking,id]);
const file = user => user+'/'+randomUUID()+'.png';

try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const migrations = ['schema.sql','auth_setup.sql','profile_setup.sql','appraisal_setup.sql','appraisal_catalog_seed.sql',
    'booking_setup.sql','home_collection_setup.sql','live_tracking_setup.sql','collector_assignment_conflict.sql',
    'collector_work_photos_20261130.sql','collector_work_photos_20261130.sql'];
  for (const migration of migrations) await db.exec(await readFile(new URL(migration,root),'utf8'));
  const [admin,alice,jason,customer,other] = Array.from({length:5},()=>randomUUID());
  for (const [name,user] of [['Admin',admin],['Alice',alice],['Jason',jason],['Customer',customer],['Other',other]]) {
    await query("insert into auth.users(id,email,raw_user_meta_data) values($1,$2,$3)",[user,user+'@example.invalid',JSON.stringify({display_name:name})]);
  }
  await query("update profiles set role='admin' where id=$1",[admin]);
  await query("update profiles set role='collector' where id in ($1,$2)",[alice,jason]);
  const collector = async (id,plate) => scalar("update collector set availability_status='available',assigned_area='Segamat',vehicle_no=$2 where user_id=$1 returning collector_id",[id,plate]);
  const a = await collector(alice,'J-101'), j = await collector(jason,'J-202');
  const owner = await scalar('select customer_id from customer where user_id=$1',[customer]);
  const item = await scalar("insert into e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Tablet','QA','Device','used','128GB',(select min(reference_id) from appraisal_price_reference)) returning item_id",[owner]);
  const booking = await scalar("insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status) values($1,$2,'QA pickup address',current_date+1,'09:00-11:00','confirmed') returning booking_id",[owner,item]);
  const first=file(alice), replacement=file(alice), next=file(alice), jphoto=file(jason);
  await actor(admin); await assign(booking,a);
  await actor(customer);
  assert.deepEqual(await identity(booking),[{booking_id:booking,collector_name:'Alice',vehicle_no:'J-101',approved_path:null}]);
  await assert.rejects(object(file(customer)),/row.level security/i);
  console.log('PASS assigned legacy collector and customer upload permissions');

  await actor(alice); await object(first); await submit(first); await submit(first);
  assert.equal((await staff(a))[0].pending_path,first);
  await assert.rejects(object(file(jason)),/row.level security/i);
  await assert.rejects(review(a,first,true),/administrator/i);
  await actor(jason); assert.deepEqual(await staff(a),[]); assert.equal(await visible(first),false);
  await actor(customer); assert.equal(await visible(first),false);
  assert.deepEqual(await staff(a),[]); assert.equal((await track(booking)).approved_path,null);
  await actor(admin); assert.ok(await visible(first)); await review(a,first,true);
  await actor(customer); assert.ok(await visible(first)); assert.equal((await track(booking)).approved_path,first);
  await actor(other); assert.deepEqual(await identity(booking),[]); assert.equal(await track(booking),null);
  assert.equal(await visible(first),false);
  console.log('PASS pending, approval, owner-only customer access and staff isolation');

  await actor(alice); await object(replacement); await submit(replacement);
  await object(next); await assert.rejects(submit(next),/already awaiting/);
  assert.equal((await query('delete from storage.objects where bucket_id=$1 and name=$2 returning name',[bucket,first])).length,0);
  await actor(customer); assert.equal((await identity(booking))[0].approved_path,first);
  assert.equal(await visible(replacement),false);
  await actor(admin); assert.equal(await review(a,replacement,false),replacement);
  await actor(alice); assert.equal((await staff(a))[0].last_decision,'rejected'); await submit(next);
  await actor(admin); await assert.rejects(review(a,replacement,true),/no longer awaiting/);
  assert.equal(await review(a,next,true),first);
  await actor(customer); assert.equal(await visible(first),false); assert.ok(await visible(next));
  console.log('PASS replacement, rejection, stale review and protected current file');

  await actor(jason); await object(jphoto); await submit(jphoto);
  await actor(admin); await review(j,jphoto,true); await assign(booking,j);
  await actor(customer); assert.equal(await visible(next),false); assert.ok(await visible(jphoto));
  const assigned=(await identity(booking))[0];
  assert.deepEqual([assigned.collector_name,assigned.vehicle_no,assigned.approved_path],['Jason','J-202',jphoto]);
  for (const status of ['en_route','arrived','completed']) {
    await actor(); await query('update booking_appointment set booking_status=$2 where booking_id=$1',[booking,status]);
    await actor(customer);
    if (status==='completed') {
      assert.deepEqual(await identity(booking),[]); assert.equal(await visible(jphoto),false);
      assert.equal((await track(booking)).approved_path,null);
    } else {
      const t = await track(booking);
      assert.deepEqual([t.collector_name,t.vehicle_no,t.approved_path],['Jason','J-202',jphoto]);
    }
  }
  console.log('PASS reassignment, tracking, doorstep identity and end of access');
} catch (error) {
  console.error(error.message, error.where ?? '');
  process.exitCode=1;
} finally { await db.close(); }
