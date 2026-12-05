// Disposable PostgreSQL with real repository migrations. No hosted writes.
import {receiptGalleryScenarios} from './receipt_gallery_scenarios.mjs';
import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';

const root=new URL('../../',import.meta.url), db=new PGlite({extensions:{pgcrypto}});
const q=async(sql,args=[]) => (await db.query(sql,args)).rows;
const one=async(sql,args=[]) => (await q(sql,args))[0];
const scalar=async(sql,args=[]) => Object.values(await one(sql,args))[0];
async function actor(id=null,role=id?'authenticated':'postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)",[id??'',role]);
  if(role!=='postgres') await db.exec(`set role ${role}`);
}
const rpc=(name,args={})=>scalar(`select public.${name}(${Object.keys(args).map((k,i)=>`${k}=>$${i+1}`).join(',')})`,
  Object.entries(args).map(([k,v])=>k==='p_issues'?v:v!==null && typeof v==='object'?JSON.stringify(v):v));
let passed=0;
async function test(name,fn) {await actor();await db.exec('begin');try{await fn();passed++;console.log('PASS',name);}finally{await db.exec('rollback');await actor();}}
async function rejects(fn,pattern) {await db.exec('savepoint denial');let error;try{await fn();}catch(e){error=e;}await db.exec('rollback to denial; release denial');assert.ok(error,'Expected denial');assert.match(error.message,pattern);}
const ids=Object.fromEntries(['customer','otherCustomer','collector','otherCollector','admin'].map(k=>[k,randomUUID()]));
const answers={unlocked:true,screen_condition:'flawless',body_condition:'flawless',battery:'healthy',biometric_ok:true,core_functions_ok:true,cameras_ok:true,issues:[],data_removal:'customer_removed'};
let reference, customer, collector;
async function fixture({legacy=false,verified=true,status='arrived',referenceId=reference}={}) {
  await actor(ids.customer);
  const appraisal=await rpc('create_customer_appraisal_v2',{p_reference_id:referenceId,p_unlocked:true,p_screen_condition:'flawless',p_body_condition:'flawless',p_battery:'healthy',p_biometric_ok:true,p_core_functions_ok:true,p_cameras_ok:true,p_issues:[]});
  await actor();
  const item=await scalar('select item_id from price_appraisal where appraisal_id=$1',[appraisal]);
  if(legacy) await q('update price_appraisal set pricing_snapshot=null where appraisal_id=$1',[appraisal]);
  const booking=await scalar("insert into booking_appointment(customer_id,item_id,pickup_address,pickup_date,pickup_time,booking_status,pickup_lat,pickup_lng,service_area_id) values($1,$2,'QA only 18 Jalan Maju',private.kl_today(),'09:00-11:00',$3,3.15,101.7,(select service_area_id from collection_service_area limit 1)) returning booking_id",[customer,item,status]);
  const task=await scalar('insert into pickup_task(booking_id,collector_id,task_status) values($1,$2,$3) returning pickup_task_id',[booking,collector,status]);
  if(verified) await q("insert into pickup_handover(pickup_task_id,booking_id,handover_code,verified_at,verified_by,verify_method,device_serial) values($1,$2,'123456',now(),$3,'code','QA12345') on conflict(pickup_task_id) do update set verified_at=now(),verified_by=$3,verify_method='code',device_serial='QA12345'",[task,booking,ids.collector]);
  const photo=`${ids.collector}/${task}/${randomUUID()}.jpg`;
  await q("insert into storage.objects(bucket_id,name) values('ecocycle-pickup-proofs',$1)",[photo]);
  await actor(ids.collector);
  return {appraisal,item,booking,task,photo};
}
const preview=(f,a=answers)=>rpc('collector_preview_inspection',{p_pickup_task_id:f.task,p_condition_answers:a});
const image=(a=answers,extra={})=>({prediction:'no_obvious_crack',confidence:.9,model_version:'fixture-only',image_sha256:'ab'.repeat(32),declared_screen_condition:a.screen_condition,confirmed_screen_condition:a.screen_condition,reason:'Synthetic QA evidence.',resolution_note:'',...extra});
async function submission(f,{a=answers,price,adjustment=null,check=image(a),token}={}) {
  const p=await preview(f,a);
  return {p_pickup_task_id:f.task,p_condition_answers:a,p_battery_health_pct:90,
    p_inspection_report:'Physical inspection completed; these are synthetic QA findings.',
    p_proposed_price:price??p.recommended_price,p_proof_image_url:f.photo,
    p_preview_token:token??p.preview_token,p_price_adjustment_reason:adjustment,p_image_check:check};
}
try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const baseline=await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const names=[...baseline.match(/const migrations = \[([\s\S]*?)\];/)[1].matchAll(/'([^']+\.sql)'/g)].map(x=>x[1]);
  for(const name of [...names,'feedback_security_20261102.sql','marketplace_feedback_20261102.sql',
    'notification_email_20261102.sql','collector_timetable_20261102.sql','marketplace_relist_20261105.sql',
    'appraisal_image_check.sql','smart_bin_phase2a_20261104.sql','shared_reward_phase3_20261105.sql',
    'reward_tiers_20261105.sql','reward_lifetime_earned_20261106.sql','reward_vouchers_20261105.sql','collector_planning_20261110.sql']) {
    if(name==='smart_bin_phase2a_20261104.sql') {
      // Team-provided dictionary prerequisites, same fixture as the Smart Bin suite.
      const binTest=await readFile(new URL('smart_bin_phase2a_test.mjs',import.meta.url),'utf8');
      const ddl=binTest.match(/await db\.exec\(`(create table public\.bin_location[\s\S]*?)`\);/)[1];
      await db.exec(ddl);
    }
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  }
  const columns=await q("select table_name,column_name,data_type from information_schema.columns where table_schema='public'");
  const migration=await readFile(new URL('supabase/onsite_appraisal_20261116.sql',root),'utf8');
  await db.exec(migration);await db.exec(migration);
  const approvalMigration=await readFile(new URL('supabase/collection_price_approval_20261116.sql',root),'utf8');
  await db.exec(approvalMigration);await db.exec(approvalMigration);
  const batteryMigration=await readFile(new URL('supabase/appraisal_battery_health_20261124.sql',root),'utf8');
  await db.exec(batteryMigration); await db.exec(batteryMigration);
  await db.exec(await readFile(new URL('supabase/collector_accounts_buyback_20261117.sql',root),'utf8'));
  const cashMigration=await readFile(new URL('supabase/collection_cash_handover_20261125.sql',root),'utf8');
  await db.exec(cashMigration); await db.exec(cashMigration);
  const scratchesMigration = await readFile(new URL('supabase/screen_scratches_20261126.sql', root), 'utf8');
  await db.exec(scratchesMigration);
  await db.exec(scratchesMigration);
  const keepCrackedMigration = await readFile(new URL('supabase/appraisal_keep_cracked_20261205.sql', root), 'utf8');
  await db.exec(keepCrackedMigration);
  await db.exec(keepCrackedMigration);
  const after=await q("select table_name,column_name,data_type from information_schema.columns where table_schema='public'");
  for(const col of columns) assert.ok(after.some(x=>JSON.stringify(x)===JSON.stringify(col)));
  console.log('PASS migration applies twice with all latest modules; every existing column retained');passed++;
  for(const [name,id] of Object.entries(ids)) await q("insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)",[id,`${name}@qa.invalid`,JSON.stringify({display_name:name})]);
  await q("update profiles set role='admin' where id=$1",[ids.admin]);
  await q("update profiles set role='collector' where id=any($1::uuid[])",[[ids.collector,ids.otherCollector]]);
  customer=await scalar('select customer_id from customer where user_id=$1',[ids.customer]);
  collector=await scalar('select collector_id from collector where user_id=$1',[ids.collector]);
  reference=await scalar('select min(reference_id) from appraisal_price_reference where active');
  await q('update appraisal_price_reference set trade_in_reference_rm=1000 where reference_id=$1',[reference]);
  await q("update collector set vehicle_no='QA1234',assigned_area='QA Kuala Lumpur',availability_status='available'");
  await actor(ids.admin);
  const area=await rpc('admin_save_collection_area',{p_area:{name:'QA Kuala Lumpur',latitude:3.15,longitude:101.7,radius_km:10}});
  await actor();
  await q("insert into collector_schedule(collector_id,work_date,time_slot,schedule_status,service_area_id) select collector_id,private.kl_today(),'09:00-11:00','working',$1 from collector",[area]);

  await test('measured Apple estimates persist the reading and existing pricing bands atomically',async()=>{
    const apple=await scalar("select reference_id from appraisal_price_reference where brand='Apple' and model ilike '%iphone%' and active limit 1");
    const android=await scalar("select reference_id from appraisal_price_reference where brand<>'Apple' and active limit 1");
    const params={p_reference_id:apple,p_unlocked:true,p_screen_condition:'flawless',p_body_condition:'flawless',p_biometric_ok:true,p_core_functions_ok:true,p_cameras_ok:true,p_issues:[]};
    await actor(ids.customer);
    for (const [pct,band] of [[0,'weak'],[79,'weak'],[80,'reduced'],[89,'reduced'],[90,'healthy'],[100,'healthy']]) {
      const id=await rpc('create_measured_battery_appraisal',{...params,p_battery_health_pct:pct});
      const saved=await scalar('select condition_answers from price_appraisal where appraisal_id=$1',[id]);
      assert.equal(saved.battery,band);assert.equal(saved.battery_health_pct,pct);
    }
    await actor();
    const photo=ids.customer+'/'+randomUUID()+'.jpg';
    await q("insert into storage.objects(bucket_id,name) values('ecocycle-appraisals',$1)",[photo]);
    await actor(ids.customer);
    const withPhoto={...params,p_battery_health_pct:86,p_screen_condition:'minor_scratches',p_image_path:photo,
      p_image_check:{prediction:'inconclusive',model_version:'qa-glare',image_sha256:'aa'.repeat(32),
        declared_screen_condition:'minor_scratches',confirmed_screen_condition:'minor_scratches',
        consistency_status:'inconclusive',user_decision:'acknowledged',reason:'Reflection in the glass.'}};
    const photoId=await rpc('create_measured_battery_appraisal',withPhoto);
    const before=await scalar('select count(*)::int from price_appraisal');
    await rejects(()=>rpc('create_measured_battery_appraisal',{...withPhoto,p_image_check:{...withPhoto.p_image_check,confirmed_screen_condition:'cracked'}}),/confirmed screen/);
    assert.equal(await scalar('select count(*)::int from price_appraisal'),before);
    await actor();const evidence=await one('select e.photo_path,e.prediction,p.condition_answers from appraisal_image_check e join price_appraisal p using(appraisal_id) where appraisal_id=$1',[photoId]);
    assert.equal(evidence.photo_path,photo);assert.equal(evidence.prediction,'inconclusive');
    assert.equal(evidence.condition_answers.battery_health_pct,86);assert.equal(evidence.condition_answers.screen_condition,'minor_scratches');
    await actor(ids.customer);
    await rejects(()=>rpc('create_measured_battery_appraisal',{...params,p_battery_health_pct:101}),/percentage/);
    await rejects(()=>rpc('create_measured_battery_appraisal',{...params,p_reference_id:android,p_battery_health_pct:95}),/iPhone or iPad/);
    await actor(ids.collector);await rejects(()=>rpc('create_measured_battery_appraisal',{...params,p_battery_health_pct:95}),/customer/);
  });
  await test('customer scratch evidence and price store the mapped grade together', async () => {
    const path = ids.customer + '/' + randomUUID() + '.jpg';
    await q("insert into storage.objects(bucket_id,name) values('ecocycle-appraisals',$1)", [path]);
    await actor(ids.customer);
    const check = {prediction:'scratches', model_version:'fixture_surface', image_sha256:'ab'.repeat(32),
      reason:'Fixture photo', declared_screen_condition:'cracked', confirmed_screen_condition:'heavy_scratches',
      consistency_status:'possible_mismatch', user_decision:'changed_answer'};
    const args = {p_reference_id:reference,p_unlocked:true,p_screen_condition:'heavy_scratches',p_body_condition:'flawless',
      p_battery:'healthy',p_biometric_ok:true,p_core_functions_ok:true,p_cameras_ok:true,p_issues:[],p_image_path:path,p_image_check:check};
    const save = 'create_customer_appraisal_with_image_check';
    await rejects(() => rpc(save, {...args,p_screen_condition:'cracked',p_image_check:{...check,confirmed_screen_condition:'cracked'}}), /scratch assessment/);
    const id = await rpc(save, args);
    const row = await one('select declared_screen_condition, confirmed_screen_condition from appraisal_image_check where appraisal_id=$1',[id]);
    assert.deepEqual(row, {declared_screen_condition:'cracked',confirmed_screen_condition:'heavy_scratches'});
    assert.equal(await scalar("select condition_answers->>'screen_condition' from price_appraisal where appraisal_id=$1",[id]), 'heavy_scratches');
  });

  await test('a customer may keep a declared crack against a scratch result', async () => {
    const path = ids.customer + '/' + randomUUID() + '.jpg';
    await q("insert into storage.objects(bucket_id,name) values('ecocycle-appraisals',$1)", [path]);
    await actor(ids.customer);
    const check = {prediction:'scratches', model_version:'fixture_surface', image_sha256:'cd'.repeat(32),
      reason:'Fixture photo', declared_screen_condition:'cracked', confirmed_screen_condition:'cracked',
      consistency_status:'possible_mismatch', user_decision:'kept_answer'};
    const args = {p_reference_id:reference,p_unlocked:true,p_screen_condition:'cracked',p_body_condition:'flawless',
      p_battery:'healthy',p_biometric_ok:true,p_core_functions_ok:true,p_cameras_ok:true,p_issues:[],p_image_path:path,p_image_check:check};
    const save = 'create_customer_appraisal_with_image_check';
    // Only Cracked may stand; a Flawless answer still follows the photo.
    await rejects(() => rpc(save, {...args,p_screen_condition:'flawless',
      p_image_check:{...check,declared_screen_condition:'flawless',confirmed_screen_condition:'flawless'}}), /scratch assessment/);
    const id = await rpc(save, args);
    const row = await one('select declared_screen_condition, confirmed_screen_condition, user_decision from appraisal_image_check where appraisal_id=$1',[id]);
    assert.deepEqual(row, {declared_screen_condition:'cracked',confirmed_screen_condition:'cracked',user_decision:'kept_answer'});
    assert.equal(await scalar("select condition_answers->>'screen_condition' from price_appraisal where appraisal_id=$1",[id]), 'cracked');
  });
  await test('booked tablet category and scratch grade reach the assigned collector', async () => {
    const tabletRef = await scalar("select reference_id from appraisal_price_reference where category='Tablet' and active limit 1");
    assert.ok(tabletRef);
    const f = await fixture({referenceId:tabletRef});
    assert.equal(await rpc('collector_inspection_category',{p_pickup_task_id:f.task}), 'Tablet');
    const a = {...answers,screen_condition:'minor_scratches'};
    const args = await submission(f,{a,check:image(a,{prediction:'scratches', declared_screen_condition:'flawless'})});
    const save = 'collector_submit_inspection_v2';
    await rejects(() => rpc(save,{...args,p_image_check:{...args.p_image_check,declared_screen_condition:'cracked'}}), /match the current screen answer/);
    await rpc(save,args);
    await actor();
    const row = await one('select prediction,declared_screen_condition,confirmed_screen_condition,consistency_status from inspection_image_check where pickup_task_id=$1',[f.task]);
    assert.deepEqual(row,{prediction:'scratches',declared_screen_condition:'flawless',confirmed_screen_condition:'minor_scratches',consistency_status:'consistent'});
  });
  await test('new quotes snapshot all rules; preview is read-only and agrees with customer estimate',async()=>{
    const f=await fixture();const p=await preview(f);assert.equal(+p.recommended_price,1000);assert.equal(p.pricing_snapshot.source,'original_estimate');
    assert.equal(Object.keys(p.pricing_snapshot.rules).length,27);
    assert.equal((await preview(f)).preview_token,p.preview_token);
    await actor();assert.equal(await scalar('select count(*)::int from pickup_inspection'),0);
    assert.equal(+(await one('select estimated_price from price_appraisal where appraisal_id=$1',[f.appraisal])).estimated_price,1000);
  });
  await test('saved snapshot remains stable after administrator factor/reference edits',async()=>{
    const f=await fixture();await actor();await q("update appraisal_condition_rule set factor=.1 where condition_key='battery' and answer_key='weak'");
    await q('update appraisal_price_reference set trade_in_reference_rm=2000 where reference_id=$1',[reference]);
    await actor(ids.collector);const p=await preview(f,{...answers,battery:'weak'});assert.equal(+p.recommended_price,750);
  });
  await test('legacy estimates explicitly use current rules; stale preview rejects the whole submission',async()=>{
    const f=await fixture({legacy:true});const a={...answers,battery:'weak'};const p=await preview(f,a);
    assert.equal(p.pricing_snapshot.source,'legacy_current_rules');
    const s=await submission(f,{a,token:p.preview_token});await actor();await q("update appraisal_condition_rule set factor=.1 where condition_key='battery' and answer_key='weak'");
    await actor(ids.collector);await rejects(()=>rpc('collector_submit_inspection_v2',s),/preview changed/);
    await actor();assert.equal(await scalar('select count(*)::int from pickup_inspection'),0);
  });
  await test('same shared formula retains no-power, swollen-battery and duplicate-issue safeguards',async()=>{
    const f=await fixture();
    const n={...answers,issues:['no_power'],screen_condition:'not_working',biometric_ok:false,cameras_ok:false,core_functions_ok:false};
    assert.equal(+(await preview(f,n)).recommended_price,280);
    assert.equal(+(await preview(f,{...answers,battery:'weak',issues:['swollen_battery']})).recommended_price,550);
    assert.equal(+(await preview(f,{...answers,issues:['liquid_damage','liquid_damage']})).recommended_price,550);
  });
  await test('invalid/missing/typed-as-string answers cannot be priced',async()=>{
    const f=await fixture();
    for(const a of [{...answers,unlocked:'true'},{...answers,battery:null},{...answers,screen_condition:'unknown'},
      {...answers,issues:[null]},{...answers,issues:['none']},{...answers,issues:{}},{...answers,cameras_ok:null}])
      await rejects(()=>preview(f,a),/condition|answer/i);
  });
  await test('customer, admin, other collector and anonymous cannot preview this assigned task',async()=>{
    const f=await fixture();
    for(const id of [ids.customer,ids.admin,ids.otherCollector]) {await actor(id);await rejects(()=>preview(f),/collector|assigned/i);}
    await actor(null,'anon');await rejects(()=>preview(f),/permission denied/);
  });
  await test('arrived status and verified handover are both required',async()=>{
    const f=await fixture({verified:false});await rejects(()=>preview(f),/handover/);
    const g=await fixture({status:'en_route'});await rejects(()=>preview(g),/arrived/);
  });
  await test('different final price needs a reason and rejects non-finite/excess precision values',async()=>{
    const f=await fixture();const s=await submission(f,{price:900});
    await rejects(()=>rpc('collector_submit_inspection_v2',s),/Explain why/);
    for(const value of [0,-1,'NaN','Infinity','999999999999',900.123])
      await rejects(()=>rpc('collector_submit_inspection_v2',{...s,p_proposed_price:value,p_price_adjustment_reason:'Documented physical findings.'}),/valid inspection/);
  });
  await test('photo path must belong to this collector and task and exist in private Storage',async()=>{
    const f=await fixture();const s=await submission(f);
    for(const path of [null,`${ids.otherCollector}/${f.task}/x.jpg`,`${ids.collector}/${f.task}/missing.jpg`])
      await rejects(()=>rpc('collector_submit_inspection_v2',{...s,p_proof_image_url:path}),/Upload/);
  });
  await test('inconclusive and mismatch evidence require a physical-check explanation',async()=>{
    const f=await fixture();
    for(const prediction of ['inconclusive','cracked']) {
      const s=await submission(f,{check:image(answers,{prediction})});
      await rejects(()=>rpc('collector_submit_inspection_v2',s),/physical check/);
    }
  });
  await test('evidence must match confirmed screen; malformed confidence/hash rejected atomically',async()=>{
    const f=await fixture();const s=await submission(f);
    for(const check of [null,image(answers,{confirmed_screen_condition:'cracked'}),image(answers,{image_sha256:'wrong'}),image(answers,{confidence:1.2})])
      await rejects(()=>rpc('collector_submit_inspection_v2',{...s,p_image_check:check}),/photo|confidence/i);
    await actor();assert.equal(await scalar('select count(*)::int from pickup_inspection'),0);
  });
  await test('submit saves suggestion + adjustment + separate photo check; final price awaits customer',async()=>{
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f,{price:950,adjustment:'Connector damage found during the physical check.'}));
    await actor();const row=await one('select * from pickup_inspection where pickup_task_id=$1',[f.task]);assert.equal(+row.recommended_price,1000);assert.equal(+row.proposed_price,950);
    assert.equal(await scalar('select final_price from price_appraisal where appraisal_id=$1',[f.appraisal]),null);
    assert.equal(await scalar('select count(*)::int from inspection_image_check'),1);
    assert.equal(await scalar('select booking_status from booking_appointment where booking_id=$1',[f.booking]),'awaiting_customer');
    await actor(ids.customer);const review=await rpc('customer_collection_review',{p_booking_id:f.booking});assert.equal(+review.recommended_price,1000);assert.equal(review.image_check.photo_path,f.photo);assert.equal(review.original_answers.screen_condition,'flawless');
    await rpc('customer_respond_inspection',{p_booking_id:f.booking,p_accept:true});
    await actor();assert.equal(+(await scalar('select final_price from price_appraisal where appraisal_id=$1',[f.appraisal])),950);
    assert.equal(+(await scalar('select estimated_price from price_appraisal where appraisal_id=$1',[f.appraisal])),1000);
  });
  for (const method of ['cash','bank_transfer','duitnow']) {
    await test('customer handover and rating order: '+method, async()=>{
      const f=await fixture(), booking={p_booking_id:f.booking};
      const rating={...booking,p_process_rating:5,p_collector_rating:4};
      const ack={...booking,p_action:'received'};
      assert.ok(await rpc('collector_inspection_category',{p_pickup_task_id:f.task}));
      await actor(ids.otherCollector);
      assert.equal(await rpc('collector_inspection_category',{p_pickup_task_id:f.task}),null);
      await actor();
      await q("insert into buyback_payout(booking_id,customer_id,payout_method,account_name,account_ref,bank_name) values($1,$2,$3,$4,$5,$6)",[f.booking,customer,method,method==='cash'?null:'QA holder',method==='cash'?null:'123456789',method==='bank_transfer'?'QA bank':null]);
      await actor(ids.collector);
      await rpc('collector_submit_inspection_v2',await submission(f));
      await actor(ids.customer);
      await rpc('customer_respond_inspection',{...booking,p_accept:true});
      const read=()=>rpc('customer_collection_review',booking);
      assert.equal((await read()).offer_status,'accepted');
      if(method==='cash'){
        assert.equal((await read()).booking_status,'awaiting_customer');
        await rejects(()=>rpc('customer_rate_collection',rating),/closed/);
        await rejects(()=>rpc('customer_buyback_response',ack),/recorded/);
        await actor(ids.otherCollector);
        await rejects(()=>rpc('collector_mark_cash_paid',{p_pickup_task_id:f.task}),/No payout/);
        await actor(ids.collector);
        await rpc('collector_mark_cash_paid',{p_pickup_task_id:f.task});
        await actor(ids.otherCustomer);await rejects(()=>rpc('customer_buyback_response',ack),/No payment/);
        await actor(ids.customer);
        const paid=await read();assert.equal(paid.payout_status,'paid');assert.equal(paid.cash_received,false);
        assert.equal(paid.booking_status,'awaiting_customer');
        await rejects(()=>rpc('customer_rate_collection',rating),/closed/);
        await rpc('customer_buyback_response',ack);await rpc('customer_buyback_response',ack);
        assert.equal((await read()).cash_received,true);
      }
      assert.equal((await read()).booking_status,'completed');
      await rpc('customer_rate_collection',rating);
      await actor();
      assert.ok(await scalar('select completed_at from pickup_task where pickup_task_id=$1',[f.task]));
      assert.equal(await scalar('select count(*)::int from collection_feedback where booking_id=$1',[f.booking]),1);
    });
  }
  await test('photo mismatch is advisory and cannot secretly reduce price or forge consistency',async()=>{
    const f=await fixture();const s=await submission(f,{check:image(answers,{prediction:'cracked',consistency_status:'consistent',resolution_note:'A removable protector is cracked; the device glass was checked.'})});
    await rpc('collector_submit_inspection_v2',s);await actor(ids.customer);const review=await rpc('customer_collection_review',{p_booking_id:f.booking});
    assert.equal(+review.proposed_price,1000);assert.equal(review.image_check.consistency_status,'possible_mismatch');
    await rpc('customer_respond_inspection',{p_booking_id:f.booking,p_accept:false,p_decline_reason:'Customer declines this inspected offer.'});
    await actor();assert.equal(await scalar('select final_price from price_appraisal where appraisal_id=$1',[f.appraisal]),null);
  });
  await test('assigned collector/admin read full evidence; other users and direct table access cannot',async()=>{
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f));
    for(const id of [ids.collector,ids.admin]) {await actor(id);assert.ok((await rpc('staff_inspection_review',{p_booking_id:f.booking})).image_check);}
    for(const id of [ids.otherCollector,ids.customer,ids.otherCustomer]) {await actor(id);await rejects(()=>rpc('staff_inspection_review',{p_booking_id:f.booking}),/Only an administrator/);}
    await actor(ids.otherCustomer);assert.equal(await rpc('customer_collection_review',{p_booking_id:f.booking}),null);
    await rejects(()=>q('select * from inspection_image_check'),/permission denied/);
  });
  await test('suspended collector denied; old endpoint cannot bypass new checks; duplicate submit denied',async()=>{
    const f=await fixture();const s=await submission(f);await actor();await q("update profiles set status='inactive' where id=$1",[ids.otherCollector]);
    await actor(ids.otherCollector);await rejects(()=>rpc('collector_submit_inspection_v2',s),/Active collector/);
    await actor();await q("update profiles set status='active' where id=$1",[ids.otherCollector]);await actor(ids.collector);
    const old=Object.fromEntries(Object.entries(s).filter(([k])=>!['p_preview_token','p_price_adjustment_reason','p_image_check'].includes(k)));
    await rejects(()=>rpc('collector_submit_inspection',old),/Update EcoCycle/);
    await rpc('collector_submit_inspection_v2',s);await rejects(()=>rpc('collector_submit_inspection_v2',s),/no longer ready/);
  });
  await test('manual adjustment boundaries use BOTH 10 percent and RM100 in either direction',async()=>{
    for(const [price,status] of [[900,'pending_customer'],[1100,'pending_customer'],[899.99,'pending_admin'],[1100.01,'pending_admin']]) {
      await actor();await db.exec('savepoint boundary');
      const f=await fixture(); await rpc('collector_submit_inspection_v2',await submission(f,{price,adjustment:'Documented physical inspection findings.'}));
      assert.equal((await rpc('staff_inspection_review',{p_booking_id:f.booking})).offer_status,status);
      await actor();await db.exec('rollback to boundary;release boundary');
    }
    await actor();await q('update appraisal_price_reference set trade_in_reference_rm=2000 where reference_id=$1',[reference]);
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f,{price:2100.01,adjustment:'Documented physical inspection findings.'}));
    assert.equal((await rpc('staff_inspection_review',{p_booking_id:f.booking})).offer_status,'pending_admin');
  });
  await test('large rule-based change from original customer estimate does not need approval',async()=>{
    const f=await fixture();const a={...answers,screen_condition:'cracked'};
    await rpc('collector_submit_inspection_v2',await submission(f,{a,check:image(a,{prediction:'cracked'})}));
    const r=await rpc('staff_inspection_review',{p_booking_id:f.booking});assert.equal(+r.recommended_price,620);assert.equal(r.offer_status,'pending_customer');
  });
  await test('outsize price is held; customer, another collector and anonymous cannot approve or accept',async()=>{
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f,{price:1000000,adjustment:'Manual amount intentionally outside the policy.'}));
    const args={p_booking_id:f.booking,p_expected_version:1,p_approve:true};
    for(const id of [ids.customer,ids.collector,ids.otherCollector]) {await actor(id);await rejects(()=>rpc('admin_review_inspection_price',args),/administrator/);}
    await actor(ids.customer);await rejects(()=>rpc('customer_respond_inspection',{p_booking_id:f.booking,p_accept:true}),/ready|awaiting|offer/i);
    await actor(null,'anon');await rejects(()=>rpc('admin_review_inspection_price',args),/permission denied/);
    await actor();assert.equal(await scalar('select final_price from price_appraisal where appraisal_id=$1',[f.appraisal]),null);
    assert.equal(await scalar('select booking_status from booking_appointment where booking_id=$1',[f.booking]),'arrived');
    assert.equal(await scalar("select count(*)::int from notification where related_id=$1 and event_key='offer_ready'",[f.booking]),0);
    await rejects(()=>q("update pickup_inspection set offer_status='accepted' where pickup_task_id=$1",[f.task]),/approval/);
  });
  await test('administrator approval unlocks customer decision once; stale version/duplicate denied',async()=>{
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f,{price:1200,adjustment:'A documented accessory increases the price.'}));
    await actor(ids.admin);await rejects(()=>rpc('admin_review_inspection_price',{p_booking_id:f.booking,p_expected_version:2,p_approve:true}),/changed/);
    const args={p_booking_id:f.booking,p_expected_version:1,p_approve:true};await rpc('admin_review_inspection_price',args);
    await rejects(()=>rpc('admin_review_inspection_price',args),/changed/);
    await actor(ids.customer);const r=await rpc('customer_collection_review',{p_booking_id:f.booking});assert.equal(r.price_review_status,'approved');assert.equal(r.offer_status,'pending_customer');
    await rpc('customer_respond_inspection',{p_booking_id:f.booking,p_accept:true});
    await actor();assert.equal(+(await scalar('select final_price from price_appraisal where appraisal_id=$1',[f.appraisal])),1200);
    assert.equal(await scalar("select count(*)::int from notification where related_id=$1 and event_key='offer_ready'",[f.booking]),1);
  });
  await test('rejection needs reason; revision preserves evidence and invalidates old approval',async()=>{
    const f=await fixture();await rpc('collector_submit_inspection_v2',await submission(f,{price:1200,adjustment:'Documented physical inspection findings.'}));
    await actor(ids.admin);const args={p_booking_id:f.booking,p_expected_version:1,p_approve:false};
    await rejects(()=>rpc('admin_review_inspection_price',args),/correction/);
    await rpc('admin_review_inspection_price',{...args,p_note:'Please correct the accessory valuation.'});
    await actor(ids.otherCollector);await rejects(()=>rpc('collector_revise_inspection_price',{p_booking_id:f.booking,p_expected_version:1,p_proposed_price:1150,p_reason:'Accessory value corrected after review.'}),/revision/);
    await actor(ids.collector);await rpc('collector_revise_inspection_price',{p_booking_id:f.booking,p_expected_version:1,p_proposed_price:1150,p_reason:'Accessory value corrected after review.'});
    let r=await rpc('staff_inspection_review',{p_booking_id:f.booking});assert.equal(r.quote_version,2);assert.equal(r.offer_status,'pending_admin');assert.equal(r.proof_image_url,f.photo);assert.deepEqual(r.condition_answers,answers);
    await actor(ids.admin);await rejects(()=>rpc('admin_review_inspection_price',{...args,p_approve:true}),/changed/);
    await rpc('admin_review_inspection_price',{...args,p_expected_version:2,p_note:'Use the recommendation without accessories.'});
    await actor(ids.collector);await rpc('collector_revise_inspection_price',{p_booking_id:f.booking,p_expected_version:2,p_proposed_price:1000,p_reason:'Using the recommendation after checking again.'});
    r=await rpc('staff_inspection_review',{p_booking_id:f.booking});assert.equal(r.quote_version,3);assert.equal(r.offer_status,'pending_customer');assert.equal(r.price_review_status,'not_required');
    await actor();assert.equal(await scalar('select jsonb_array_length(price_review_history) from pickup_inspection where pickup_task_id=$1',[f.task]),5);
    assert.equal(await scalar('select count(*)::int from inspection_image_check where pickup_task_id=$1',[f.task]),1);
  });
  await receiptGalleryScenarios({db,q,scalar,actor,ids,rpc,fixture,submission,test,rejects,customer});
  console.log(`${passed} tests passed`);
} catch(error) {console.error('FAIL',error.message,error.code??'',error.detail??'',error.where??'');process.exitCode=1;}
finally {await db.close();}
