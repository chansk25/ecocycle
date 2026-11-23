import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {setTimeout as sleep} from 'node:timers/promises';

export async function doorBootHomeScenarios({db,left,right,client,actor,rpc,count,bin,task,collector}){
  await actor(left,null); await actor(right,null);
  const code='QA-DOOR-BOOT';
  await bin(code,2.54883,94);
  const job=(await task(code)).task_id;
  const device=await rpc(db,'provision_smart_bin_device',code,'Boot fixture');
  const boot=(c,nonce)=>rpc(c,'smart_bin_door_boot_home',device.device_id,device.device_secret,nonce);
  const transition=(c,status)=>c.query('update public.bin_clearance set status=$1 where task_id=$2',[status,job]);
  const expireGuards=()=>db.query("update smart_bin_private.door_boot_check set guard_until=clock_timestamp()-interval '1 second' where bin_code=$1",[code]);
  async function race(first,second,inspect){
    await left.query('begin');
    try{
      await first();
      const pending=second().then(value=>({value}),error=>({error}));
      let waiting=false;
      for(let n=0;n<60&&!waiting;n++){
        waiting=await count('select cardinality(pg_blocking_pids($1))>0',[right.processID]);
        if(!waiting) await sleep(20);
      }
      assert.equal(waiting,true);
      await left.query('commit');inspect(await pending);
    }catch(e){await left.query('rollback');throw e;}
  }

  await assert.rejects(boot(client,'ABCDEFGHIJKLMNOP'),/permission denied/);
  assert.equal((await rpc(db,'smart_bin_door_boot_home',device.device_id,'f'.repeat(64),'ABCDEFGHIJKLMNOP')).code,'unauthorized');
  assert.equal((await boot(db,'not-a-boot-id')).code,'invalid_boot');
  // A queued job alone has no collector at the bin.
  const first=await boot(db,'AAAAAAAAAAAAAAAA');
  assert.equal(first.allow_home,true);assert.equal(first.reason,'idle');assert.equal(first.boot_id,'AAAAAAAAAAAAAAAA');
  assert.ok(Date.parse(first.expires_at)>Date.now());assert.ok(Date.parse(first.expires_at)<=Date.now()+6050);
  assert.equal((await boot(db,first.boot_id)).reason,'already_checked');
  await expireGuards();
  await transition(db,'assigned');
  await race(async()=>assert.equal((await boot(left,'BBBBBBBBBBBBBBBB')).allow_home,true),
    ()=>transition(right,'en_route'), outcome=>assert.match(outcome.error?.message??'',/closed position/));
  await expireGuards();
  await race(()=>transition(left,'en_route'),()=>boot(right,'CCCCCCCCCCCCCCCC'), outcome=>{
    assert.equal(outcome.value?.reason,'collector_active');assert.equal(outcome.value.allow_home,false);
  });
  await transition(db,'arrived');
  assert.equal((await boot(db,'DDDDDDDDDDDDDDDD')).reason,'collector_active');
  await transition(db,'completed');
  assert.equal((await boot(db,'DDDDDDDDDDDDDDDD')).reason,'already_checked');

  // Imported/older jobs may have a terminal task status with no close ACK.
  async function addCommand(kind,claimed,success){
    const row=await db.query(`insert into smart_bin_private.clearance_door_command
      (task_id,device_id,collector_id,binding_id,request_id,kind,expires_at,claimed_at,finished_at,succeeded)
      values($1,$2,$3,$4,$5,$6,clock_timestamp()+interval '15 seconds',
      case when $7::boolean then clock_timestamp() end,case when $8::boolean is not null then clock_timestamp() end,$8)
      returning command_id`,[job,device.device_id,collector,randomUUID(),randomUUID(),kind,claimed,success]);
    return row.rows[0].command_id;
  }
  const requested=await addCommand('open_door',false,null);
  assert.equal((await boot(db,'EEEEEEEEEEEEEEEE')).reason,'door_unconfirmed');
  await db.query("update smart_bin_private.clearance_door_command set expires_at=clock_timestamp()-interval '1 second' where command_id=$1",[requested]);
  assert.equal((await boot(db,'FFFFFFFFFFFFFFFF')).allow_home,true);await expireGuards();
  await addCommand('open_door',true,null);
  assert.equal((await boot(db,'GGGGGGGGGGGGGGGG')).reason,'door_unconfirmed');
  await addCommand('close_door',true,false);
  assert.equal((await boot(db,'HHHHHHHHHHHHHHHH')).reason,'door_unconfirmed');
  await addCommand('close_door',true,true);
  assert.equal((await boot(db,'IIIIIIIIIIIIIIII')).allow_home,true);
  console.log('PASS boot decision, badge history, replay and both collector/boot lock races');
}
