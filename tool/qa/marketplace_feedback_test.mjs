import { PGlite } from '@electric-sql/pglite';
import { pgcrypto } from '@electric-sql/pglite/contrib/pgcrypto';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';

// Local disposable database only. No Supabase/Stripe network connection.
const root = new URL('../../', import.meta.url);
const db = new PGlite({ extensions: { pgcrypto } });
const q = async (sql, args=[]) => (await db.query(sql,args)).rows;
const one = async (sql,args=[]) => (await q(sql,args))[0];
const rpc = async (name,args={}) => (await one(`select public.${name}(${Object.keys(args).map((k,i)=>`${k} => $${i+1}`).join(',')}) value`, Object.values(args).map(v=> v && typeof v==='object' ? JSON.stringify(v) : v))).value;
async function actor(id=null,role='postgres') {
  await db.exec('reset role');
  await q("select set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claim.role',$2,false)",[id??'',role]);
  if(role!=='postgres') await db.exec(`set role ${role}`);
}
let count=0;
async function test(name,fn) { await fn(); count++; console.log('PASS',name); }
const admin=randomUUID(), buyer=randomUUID(), other=randomUUID();
let product, co, order, ret, secondOrder, secondCo, secondReturn;
const address='Local QA only, Kuala Lumpur';
async function reserve(user=buyer) { await actor(null,'service_role'); return rpc('marketplace_reserve_checkout',{p_customer_user_id:user,p_items:[{product_id:product,quantity:1}],p_delivery_address:address}); }
async function pay(checkout) { await actor(null,'service_role'); await rpc('marketplace_attach_stripe_session',{p_checkout_id:checkout,p_session_id:`cs_${checkout}`}); return rpc('marketplace_complete_checkout',{p_checkout_id:checkout,p_session_id:`cs_${checkout}`,p_amount_cents:80000,p_currency:'myr',p_transaction_ref:`pi_${checkout}`}); }
async function prepare(id,checkout) { await actor(null,'service_role'); return rpc('marketplace_prepare_refund',{p_return_id:id,p_admin_user_id:admin,p_payment_intent:`pi_${checkout}`}); }
async function apply(id,checkout,status='succeeded',overrides={}) { await actor(null,'service_role'); return rpc('marketplace_apply_refund',{p_return_id:id,p_refund_id:`re_${id}`,p_payment_intent:`pi_${checkout}`,p_amount_cents:80000,p_currency:'myr',p_status:status,...overrides}); }
async function relist() {
  await actor(admin,'authenticated');
  const p=await one('select * from marketplace_product where product_id=$1',[product]);
  const r=await one('select * from refurbishment_record where refurbishment_id=$1',[p.refurbishment_id]);
  const result=await rpc('admin_publish_marketplace_product',{
    p_item_id:p.item_id,p_condition_after:'Reviewed condition after return',
    p_repair_note:'Repair and diagnostic checks completed',p_refurbishment_cost:r.refurbishment_cost,
    p_product_name:'Updated resale device',p_price:800,p_diagnostics:'All diagnostic checks passed',
    p_warranty_months:6,p_image_path:p.image_path,p_grade:'B',p_battery_health_pct:90});
  assert.equal(result,product); // no duplicate device/refurbishment or new product ID
  const updated=await one('select * from marketplace_product where product_id=$1',[product]);
  assert.equal(updated.refurbishment_id,p.refurbishment_id);
  assert.equal(updated.image_path,p.image_path);
  return result;
}
try {
  await db.exec(await readFile(new URL('bootstrap.sql',import.meta.url),'utf8'));
  const original = await readFile(new URL('database_test.mjs',import.meta.url),'utf8');
  const migrationNames = [...original.split('const migrations = [')[1].split('];')[0].matchAll(/'([^']+\.sql)'/g)].map(m=>m[1]);
  // Parent security migration is optional while parallel work is in progress.
  for(const name of [...migrationNames,'feedback_security_20261102.sql','marketplace_feedback_20261102.sql','marketplace_relist_20261105.sql']) {
    await db.exec(await readFile(new URL(`supabase/${name}`,root),'utf8'));
  }
  await test('migration is rerunnable and all Project 1 marketplace attributes remain',async()=> {
    await db.exec(await readFile(new URL('supabase/marketplace_feedback_20261102.sql',root),'utf8'));
    await db.exec(await readFile(new URL('supabase/marketplace_relist_20261105.sql',root),'utf8'));
    const contract=await readFile(new URL('supabase/data_dictionary_contract.md',root),'utf8');
    const baseline = contract.replaceAll('\r\n', '\n').split(/^## /m)
      .find(section => section.startsWith('Original baseline\n'));
    assert.ok(baseline, 'Missing Project 1 baseline section');
    const tables = new Set(['marketplace_product', 'refurbishment_record', 'orders', 'order_item', 'payment']);
    for (const line of baseline.split(/\r?\n/)) {
      const cells = line.split('|').map(cell => cell.trim());
      const table = cells[1];
      if (!tables.delete(table)) continue;
      assert.equal(cells.length, 4, `Unexpected baseline format for ${table}`);
      for (const column of cells[2].split(/,\s*/)) {
        assert.ok(await one("select 1 from information_schema.columns where table_schema='public' and table_name=$1 and column_name=$2", [table,column]), `Missing ${table}.${column}`);
      }
    }
    assert.equal(tables.size, 0, `Missing baseline tables: ${[...tables]}`);
  });
  await actor();
  for(const [id,name] of [[admin,'admin'],[buyer,'buyer'],[other,'other']]) await q("insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values($1,$2,now(),$3)",[id,`${name}@example.invalid`,JSON.stringify({display_name:name})]);
  await q("update profiles set role='admin' where id=$1",[admin]);
  const customer=(await one('select customer_id from customer where user_id=$1',[buyer])).customer_id;
  const adminId=(await one('select admin_id from admin where user_id=$1',[admin])).admin_id;
  const item=(await one("insert into e_waste_item(customer_id,category,brand,model,condition_status,capacity,reference_id) values($1,'Smartphone','QA','Phone','used','128GB',(select min(reference_id) from appraisal_price_reference)) returning item_id",[customer])).item_id;
  const refurb=(await one("insert into refurbishment_record(item_id,admin_id,condition_before,condition_after,repair_note,refurbishment_cost,refurbishment_status) values($1,$2,'used','tested','tested',10,'listed') returning refurbishment_id",[item,adminId])).refurbishment_id;
  product=(await one("insert into marketplace_product(item_id,refurbishment_id,product_name,price,category,brand,model,capacity,grade,diagnostics,warranty_months) values($1,$2,'Original device',800,'Smartphone','QA','Phone','128GB','A','All diagnostic checks passed',3) returning product_id",[item,refurb])).product_id;
  await q("insert into storage.objects(bucket_id,name) values('ecocycle-marketplace',$1)",[`${other}/original.jpg`]);
  await q('update marketplace_product set image_path=$1 where product_id=$2',[`${other}/original.jpg`,product]);
  await test('inactive profile cannot reserve; customer cannot call server refund RPC',async()=> {
    await q("update profiles set status='inactive' where id=$1",[buyer]);
    await assert.rejects(()=>reserve(),/Active customer/);
    await actor(buyer,'authenticated');
    await assert.rejects(()=>rpc('marketplace_prepare_refund',{p_return_id:randomUUID(),p_admin_user_id:admin,p_payment_intent:'pi_fake'}),/permission denied/);
    await actor(); await q("update profiles set status='active' where id=$1",[buyer]);
  });
  await test('reservation prevents second buyer and duplicate checkout; payment is idempotent',async()=> {
    co=await reserve();
    await assert.rejects(()=>reserve(other),/no longer available/);
    await assert.rejects(()=>reserve(),/earlier checkout/);
    order=await pay(co);
    assert.equal(await rpc('marketplace_complete_checkout',{p_checkout_id:co,p_session_id:`cs_${co}`,p_amount_cents:80000,p_currency:'myr',p_transaction_ref:`pi_${co}`}),order);
  });
  await test('admin cancellation requires reason and serializes against shipping',async()=> {
    await actor(admin,'authenticated');
    await assert.rejects(()=>rpc('admin_cancel_marketplace_order',{p_order_id:order,p_reason:'short'}),/reason/);
    ret=await rpc('admin_cancel_marketplace_order',{p_order_id:order,p_reason:'Inventory damaged before shipment'});
    assert.equal(await rpc('admin_cancel_marketplace_order',{p_order_id:order,p_reason:'Retry same cancellation request'}),ret);
    await assert.rejects(()=>rpc('admin_ship_marketplace_order',{p_order_id:order,p_courier:'Pos Laju',p_tracking_no:'TEST1234'}),/cancel|request/i);
    await assert.rejects(()=>rpc('admin_record_manual_refund',{p_return_id:ret,p_reference:'re_fake'}),/verify/);
  });
  await test('pending, error, wrong amount and foreign refunds never release inventory',async()=> {
    await prepare(ret,co);
    await apply(ret,co,'pending');
    await rpc('marketplace_refund_error',{p_return_id:ret,p_error:'Network timeout'});
    await assert.rejects(()=>apply(ret,co,'succeeded',{p_amount_cents:1}),/does not match/);
    await assert.rejects(()=>apply(ret,co,'succeeded',{p_payment_intent:'pi_foreign'}),/does not match/);
    await assert.rejects(()=>relist(),/cannot be edited|held/);
    await assert.rejects(()=>reserve(other),/no longer available/);
    await actor(admin,'authenticated');
    await assert.rejects(()=>rpc('admin_ship_marketplace_order',{p_order_id:order,p_courier:'Pos Laju',p_tracking_no:'TEST1234'}),/cancel|request/i);
  });
  await test('successful cancellation refund releases inventory and resale keeps old snapshot',async()=> {
    await apply(ret,co);
    await actor(admin,'authenticated');
    assert.ok((await q('select * from admin_marketplace_candidates()')).some(c=>c.item_id===item));
    await relist();
    secondCo=await reserve(other); secondOrder=await pay(secondCo);
    await actor();
    const rows=await q('select order_id,product_snapshot,inventory_released_at from order_item where product_id=$1 order by inventory_released_at nulls last',[product]);
    assert.equal(rows.length,2); assert.equal(rows[0].product_snapshot.product_name,'Original device');
    assert.equal(rows[0].product_snapshot.warranty_months,3); assert.equal(rows[1].product_snapshot.warranty_months,6);
    await apply(ret,co); // old webhook cannot archive the new sale
    await actor(); assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'sold');
  });
  await test('shipping wins: cancellation is rejected; delivered return needs receipt and checks',async()=> {
    await actor(admin,'authenticated');
    await rpc('admin_ship_marketplace_order',{p_order_id:secondOrder,p_courier:'Pos Laju',p_tracking_no:'TEST5678'});
    await assert.rejects(()=>rpc('admin_cancel_marketplace_order',{p_order_id:secondOrder,p_reason:'Cannot cancel shipped order'}),/unshipped/);
    await rpc('admin_advance_marketplace_order',{p_order_id:secondOrder,p_next_status:'completed'});
    await actor(other,'authenticated');
    secondReturn=await rpc('customer_request_return',{p_order_id:secondOrder,p_reason_code:'defective',p_details:'Device failed after delivery'});
    await actor(admin,'authenticated'); await rpc('admin_decide_return',{p_return_id:secondReturn,p_approve:true});
    await assert.rejects(()=>rpc('admin_inspect_marketplace_return',{p_return_id:secondReturn,p_passed:true,p_note:'Inspection before receipt must fail'}),/receipt/);
    await prepare(secondReturn,secondCo); await apply(secondReturn,secondCo);
    await assert.rejects(()=>relist(),/held/);
    await actor(admin,'authenticated'); await rpc('admin_receive_marketplace_return',{p_return_id:secondReturn});
    await assert.rejects(()=>relist(),/held/);
    await rpc('admin_inspect_marketplace_return',{p_return_id:secondReturn,p_passed:false,p_note:'Device failed diagnostic tests'});
    await assert.rejects(()=>relist(),/held/);
    await rpc('admin_inspect_marketplace_return',{p_return_id:secondReturn,p_passed:true,p_note:'Repaired and all checks passed'});
    await relist();
  });
  await test('third sale retains all historical orders; late return actions cannot mutate it',async()=> {
    const thirdCo=await reserve(); await pay(thirdCo);
    await apply(secondReturn,secondCo);
    await actor(admin,'authenticated'); await rpc('admin_receive_marketplace_return',{p_return_id:secondReturn});
    await assert.rejects(()=>rpc('admin_inspect_marketplace_return',{p_return_id:secondReturn,p_passed:false,p_note:'Old return may not alter new sale'}),/already cleared/);
    await actor(); assert.equal((await one('select count(*)::integer n from order_item where product_id=$1',[product])).n,3);
    assert.equal((await one('select product_status from marketplace_product where product_id=$1',[product])).product_status,'sold');
  });
  await test('unattached session success/expiry is recoverable and failed refund replacement is verified', async()=> {
    await actor();
    const third=(await one('select order_id from order_item where product_id=$1 and inventory_released_at is null',[product])).order_id;
    const thirdCheckout=(await one('select checkout_id from orders where order_id=$1',[third])).checkout_id;
    await actor(admin,'authenticated');
    const thirdReturn=await rpc('admin_cancel_marketplace_order',{p_order_id:third,p_reason:'Third sale cancelled before shipment'});
    await prepare(thirdReturn,thirdCheckout);
    await apply(thirdReturn,thirdCheckout,'failed');
    await assert.rejects(()=>relist(),/cannot be edited|held/);
    await apply(thirdReturn,thirdCheckout,'succeeded',{p_refund_id:'re_replacement'});
    await apply(thirdReturn,thirdCheckout,'failed'); // late failed old attempt does not regress
    await relist();
    const unbound=await reserve();
    await actor(null,'service_role');
    await rpc('marketplace_release_checkout',{p_checkout_id:unbound,p_session_id:'cs_expiredUnbound'});
    const payable=await reserve();
    const recovered=await rpc('marketplace_complete_checkout',{p_checkout_id:payable,p_session_id:'cs_recovered',p_amount_cents:80000,p_currency:'myr',p_transaction_ref:'pi_recovered'});
    assert.ok(recovered);
    await actor(); assert.equal((await one('select checkout_status from marketplace_checkout where checkout_id=$1',[unbound])).checkout_status,'expired');
  });
  console.log(`${count} marketplace database scenarios passed (PGlite; no concurrent sessions).`);
} finally { await db.close(); }
