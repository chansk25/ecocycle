import assert from 'node:assert/strict';

export async function clearanceAnytimeScenarios({db,migrate,actor,rpc,count,task,ids,a,area,booking,bin}){
  const demo='SB-ABC-003', ordinary='SB-ABC-003A', second='QA-ANYTIME-ORDINARY';
  await actor(db,null);
  for (const [code,latitude] of [[demo,2.515],[ordinary,2.516],[second,2.517]]) await bin(code,latitude,91);
  const jobs={};
  for (const code of [demo,ordinary,second]) jobs[code]=(await task(code)).task_id;
  const d=offset=>count('select (private.kl_today()+$1::integer)::text',[offset]);
  const target=await d(2),past=await d(-2),far=await d(45),nextDay=await d(3);
  const slot=(who,date,period)=>count(`insert into public.collector_schedule
    (collector_id,work_date,time_slot,schedule_status,service_area_id) values($1,$2,$3,'working',$4) returning schedule_id`,
    [who,date,period,area]);
  const demoSlot=await slot(a,far,'09:00-11:00'),oldSlot=await slot(a,past,'11:00-13:00');
  const originalSlot=await slot(a,await d(1),'09:00-11:00');
  const firstSlot=await slot(a,target,'09:00-11:00'),secondSlot=await slot(a,target,'11:00-13:00');
  const call=async(id,name,...args)=>{await actor(db,id);return rpc(db,name,...args);};
  const dispatch=(job,revision,shift)=>call(ids.admin,'dispatch_bin_clearance',job,revision,shift);
  const options=(job,date)=>call(ids.admin,'bin_clearance_options',job,date);
  const cross=job=>call(ids.admin,'bin_clearance_anytime_options',job);
  const start=code=>call(ids.one,'advance_bin_clearance',jobs[code],1,'start');
  const snapshot=async code=>{await actor(db,null);return task(code);};
  const homeStart=async()=>{await actor(db,null);await db.query("update public.pickup_task set task_status='en_route' where booking_id=$1",[booking]);};
  const clock=async date=>{
    assert.match(date,/^\d{4}-\d{2}-\d{2}$/);
    await actor(db,null);
    await db.query("create or replace function private.kl_today() returns date language sql stable as $$select date '"+date+"'$$");
  };
  async function transaction(run){
    await actor(db,null);await db.query('begin');
    try{await run();}finally{await db.query('rollback');await actor(db,null);}
  }
  async function rejected(fn,pattern){
    await db.query('savepoint expected_denial');
    try{await assert.rejects(fn(),pattern);}finally{await db.query('rollback to expected_denial; release expected_denial');}
  }

  await dispatch(jobs[demo],0,originalSlot);
  await dispatch(jobs[ordinary],0,firstSlot);
  await dispatch(jobs[second],0,secondSlot);
  await assert.rejects(start(demo),/scheduled day/);
  const existing=await snapshot(demo);
  await migrate('smart_bin_clearance_anytime_20261121');
  await migrate('smart_bin_clearance_anytime_20261121');
  assert.deepEqual(await snapshot(demo),existing);
  assert.equal((await call(ids.admin,'bin_clearance_list',demo))[0].clearance_anytime,true);
  assert.equal((await call(ids.admin,'bin_clearance_list',ordinary))[0].clearance_anytime,false);
  assert.deepEqual(await call(ids.two,'bin_clearance_list',demo),[]);
  await assert.rejects(call(ids.two,'advance_bin_clearance',jobs[demo],1,'start'),/Assigned collector/);
  await assert.rejects(call(ids.customer,'bin_clearance_anytime_options',jobs[demo]),/Admin access/);
  await assert.rejects(db.query('insert into smart_bin_private.clearance_anytime_bin(bin_code) values($1)',[ordinary]),/permission/);
  await actor(db,null);await db.query('set role service_role');
  await assert.rejects(db.query('delete from smart_bin_private.clearance_anytime_bin'),/permission/);
  assert.deepEqual(await options(jobs[ordinary],far),[]);
  assert.deepEqual(await options(jobs[ordinary],past),[]);
  assert.deepEqual(await cross(jobs[ordinary]),[]);
  assert.ok((await options(jobs[demo],far)).some(s=>s.schedule_id===demoSlot));
  assert.ok((await options(jobs[demo],past)).some(s=>s.schedule_id===oldSlot));
  const candidates=await cross(jobs[demo]);assert.ok(candidates.length>0);
  await actor(db,null);
  const collectors=await db.query('select distinct collector_id from public.collector_schedule where schedule_id=any($1::uuid[])',
    [candidates.map(s=>s.schedule_id)]);
  assert.equal(collectors.rowCount,candidates.length);
  assert.ok(candidates.every(s=>/^\d{4}-\d{2}-\d{2}$/.test(s.work_date)));
  assert.ok(!(await options(jobs[demo],target)).some(s=>s.schedule_id===firstSlot||s.schedule_id===secondSlot));
  await assert.rejects(dispatch(jobs[demo],1,firstSlot),/unavailable/);
  console.log('PASS exact owner-only anytime policy, untouched existing assignment, admin-only across-date picker and real slot reservations');

  await transaction(async()=>{
    await rejected(()=>start(ordinary),/scheduled day/);
    await start(demo);
    await clock(target);
    await start(ordinary);
    await rejected(()=>start(second),/active clearance/);
    await rejected(homeStart,/active Smart Bin clearance/);
    await clock(nextDay);
    assert.equal((await snapshot(demo)).status,'en_route');
    await call(ids.one,'advance_bin_clearance',jobs[demo],2,'arrive');
    assert.equal((await snapshot(ordinary)).status,'en_route');
  });
  await transaction(async()=>{
    await clock(target);await start(ordinary);
    const realJourney=await snapshot(ordinary);
    await start(demo);
    assert.deepEqual(await snapshot(ordinary),realJourney);
  });
  await transaction(async()=>{
    await start(demo);await homeStart();await clock(target);
    await rejected(()=>start(ordinary),/active home pickup/);
  });
  await transaction(async()=>{
    await homeStart();await start(demo);
    await actor(db,null);
    assert.equal(await count('select task_status from public.pickup_task where booking_id=$1',[booking]),'en_route');
  });
  console.log('PASS demo and real clearance/home pickup can start in either order; normal trips still exclude one another across Malaysia midnight');

  await transaction(async()=>{
    await actor(db,null);await db.query('update public.smart_bin set fill_level=10 where bin_code=$1',[demo]);
    await dispatch(jobs[demo],1,null);
    await actor(db,null);await db.query('update public.smart_bin set fill_level=93 where bin_code=$1',[demo]);
    const next=(await task(demo)).task_id;
    assert.notEqual(next,jobs[demo]);
    await dispatch(next,0,demoSlot);
    await dispatch(next,1,oldSlot);
    await clock(nextDay);
    await call(ids.one,'advance_bin_clearance',next,2,'start');
    assert.equal((await snapshot(demo)).schedule_id,oldSlot);
    assert.equal((await snapshot(demo)).status,'en_route');
  });
  console.log('PASS future clearances inherit the exact bin policy, can change to a past real shift and start on a different day');
  await db.query('update smart_bin_private.clearance_anytime_bin set enabled=false where bin_code=$1',[demo]);
  await migrate('smart_bin_clearance_anytime_20261121');
  assert.equal((await call(ids.admin,'bin_clearance_list',demo))[0].clearance_anytime,false);
  await assert.rejects(start(demo),/scheduled day/);
  assert.deepEqual(await cross(jobs[demo]),[]);
  console.log('PASS database owner can turn the exception off; rerunning the migration preserves that decision');
}
