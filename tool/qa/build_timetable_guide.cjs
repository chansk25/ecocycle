const fs = require('fs'), path = require('path');
const root = path.resolve(__dirname, '../../../EcoCycle_Local_Artifacts/timetable-feedback-2026-11-02');
const shots = [
['01-admin-timetable','排班','管理员日视图','Admin → Collectors → Timetable → Day。每名收集员有四个固定时段，显示工作、休息、已派任务；底部统计为 booked/capacity。'],
['02-edit-schedule','排班','编辑当天工作时段','选择日期，按 Edit schedule，勾选可工作时段，填写备注，再 Save schedule。管理员可修改今天至未来 30 天，已结束时段不可改变。'],
['03-collector-schedule','排班','收集员 My schedule','Collector → Me → My schedule。可查看 Day / Week、日期和任务；没有编辑排班权限。点蓝色任务卡可查看客户和地址，再 Open my tasks。'],
['04-admin-week-navigation','排班','管理员周视图与入口','左栏 Collectors → Timetable → Week。可按收集员筛选；选定一人后可 Copy previous week。第一周需要先手动安排。'],
['05-protected-booked-slot','排班','已有预约时阻止直接休息','已有任务时，取消勾选并保存会收到服务器错误。先安排替代收集员并改派，再把原时段改成 Off duty。未派单的预约也保护名额。'],
['06-assignment-timetable-check','排班','派单检查排班','Home Collection → Confirm → Assign collector。弹窗列出可以接单的人员，以及不能接单的原因，例如没有排班、已接其他任务或当天不可用。'],
['23-customer-slot-capacity','排班','客户看到真实预约名额','客户先完成估价，再选日期。No service = 没有排班；Full = 预约名额已占完；1 left = 尚有一个名额。两种不可用时段都不能选择。'],
['24-collector-schedule-entry','排班','收集员资料与排班入口','Me 中把原 Shift details 改为 Work details，并加入 My schedule。车牌、服务区域和 Available 仍保留；Available 表示当前就绪状态。'],
['07-six-digit-otp','客户','六位验证码','注册验证和忘记密码共用六位数字输入规则。Supabase Auth OTP 已配置为 6 位；图中为示例输入，没有发送验证码。'],
['09-service-home-back','客户','服务首页可返回选择页','Home collection 首页顶部有 Choose service 返回入口；系统 Back 也按层级返回，保留登录。'],
['10-choose-service','客户','Choose service 页面','返回后可重新选择子系统；Smart Bin 的业务开发仍属于队友范围。'],
['11-product-no-stock-cart-badge','客户','商品详情与购物车徽标','客户商品详情移除 Stock 行，保留规格、价格和检测信息。加入购物车后右上角数量立即更新。示例图片为项目已有演示素材。'],
['12-cart-selection','客户','勾选购物车商品','可逐项选择或全选；只计算已选商品的 Selected subtotal。截图选中一件，另一件留在购物车。'],
['13-review-selected-order','客户','确认订单后再支付','Review order 只列出已选商品，核对送货地址、付款方式和总额，再进入 Stripe。'],
['14-notifications-refresh','客户','通知刷新','通知页加入刷新入口和加载状态，也支持下拉刷新及实时更新。'],
['18-customer-wipe-progress','客户','客户擦除进度','申请证书后先等待设备和处理；实际擦除开始后显示 Data wipe in progress at facility。实际完成并签发后才提供证书。'],
['27-bank-account-validation','客户','回收收款账号格式校验','示例 12.3456 被拒绝。Bank account number 为 6–20 位数字，可输入空格或连字符；付款卡号/CVC 仍交给 Stripe。'],
['08-login-error-editable','管理员','错误登录后可以继续修改密码','Staff 登录失败后密码输入框仍可编辑，显示/隐藏按钮可继续使用。截图中的账号和密码均为测试数据。'],
['15-admin-inventory-statuses','管理员','库存状态与退货状态','Inventory 显示 Available、Reserved、Sold、Archived，并支持筛选。退货尚未检查时另有 inspection required 标识。'],
['16-admin-role-protection','管理员','管理员权限保护','普通 Admin 不能修改其他 Admin；Owner 为 ecocycle081@gmail.com。自己的角色及 Owner 账号继续受到保护。权限由服务器判断。'],
['17-admin-wipe-in-progress','管理员','实际擦除与证书签发','设备回收后在 Home Collection → History 记录实际擦除开始。实际完成后才按 Complete wipe & issue certificate，并确认签发。按钮不会代替真实设备擦除。'],
['19-admin-cancel-refund','管理员','已付款未发货订单取消退款','填写取消原因后发起原路退款。Stripe 确认前保持处理中并禁止发货；不能以弹窗提交当作退款成功。'],
['21-booking-confirm-loading','管理员','确认预约处理中提示','点击 Confirm 后当前预约显示 Confirming…，完成后显示成功或错误，避免重复操作。截图保留了加载中的一帧。'],
['22-dashboard-refresh-loading','管理员','Dashboard 刷新状态','刷新时保留旧数据并显示进度。截图为等待响应时的一帧，不能以静态图证明动画播放。'],
['25-email-delivery-panel','管理员','业务邮件发送结果','通知页可查看邮件 Sent / Failed 等状态并按条件重试。截图是隔离的示例记录；之前真实发送的测试邮件已由你确认收到。'],
['26-return-inspection-before-relist','管理员','退货后检查再上架','退款成功不等于商品立即可卖。退货需要收回、检查合格，再由管理员重新上架。原订单和退款记录保留。'],
['20-inspection-rm-spacing','收集员','最终回收价输入间距','On-site inspection 的 RM 前缀与金额留出间距。收集员出发后，客户直接取消预约会由界面和服务器同时阻止。'],
];
const esc = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;').replaceAll('"','&quot;');
const steps=[
['准备人员','Collector → Me → Edit work details','填写车牌和负责区域，保存。Available 表示当前可出发；未来排班不会因为今天关闭 Available 而消失。'],
['管理员发布排班','Admin → Collectors → Timetable','选日期与收集员 → Edit schedule → 勾选时段 → Save schedule。四个时段为 09:00–11:00、11:00–13:00、14:00–16:00、16:00–18:00，统一马来西亚时间。'],
['客户预约','Book → 估价 → Continue to pickup','选择日期和仍有名额的时段，填写地址、收款方式及同意事项。提交中的 pending 预约已经占用名额，不能等到派单时才扣。'],
['确认与派单','Admin → Home Collection','Confirm 后 Assign collector。服务器检查有效账号、车牌/区域、工作排班、同一时段已有任务；当天分配还要求 Available。管理员仍需核对地址是否在人员负责区域。'],
['收集员查看','Collector → Me → My schedule','查看自己的日/周排班，点任务看详情，再进入 Tasks。排班修改只由管理员进行，收集员收到应用内通知。'],
['执行回收','Tasks → Start journey → 到达 → 检查','出发前打开 Available；日期/GPS和已授权 Demo 规则沿用现有逻辑。之后交接码、检查、最终报价、客户接受、支付和评分按原流程执行。'],
['需要改班','先补足人员，再改派，再设休息','有任务不能直接撤掉工作时段。存在未派单预约时，也不能把总容量减到预约数量以下。已经出发的任务不能重新分配。'],
['安排下一周','筛选一名 Collector → Copy previous week','复制工作时段，不复制预约任务；任何冲突都会整批撤回。只处理今天至未来 30 天范围，之前无排班时需先手动建立。'],
];
const fields=[
['schedule_id','UUID PK','工作时段编号'],['collector_id','UUID FK → Collector','所属收集员'],['work_date','DATE','马来西亚服务日期'],['time_slot','VARCHAR(20)','四个固定时段之一'],['schedule_status','VARCHAR(20)','working / off'],['note','TEXT nullable','备注，最多 500 字符'],['created_by','UUID nullable FK → User','创建人；迁移补录可为空'],['updated_by','UUID nullable FK → User','最后修改人'],['created_at','TIMESTAMPTZ','创建时间'],['updated_at','TIMESTAMPTZ','修改时间'],
];
const feedback = [
['Customer','OTP、返回服务选择、移除 Stock','已改','07 / 09 / 10 / 11'],
['Customer','到店回收、店铺地址与营业时间','按你的要求不加入；只保留 Home pickup','—'],
['Customer','收款账号校验、购物车徽标与勾选结账','已改','11 / 12 / 13 / 27'],
['Customer','通知刷新、通知 Email','已改；真实测试邮件已确认收到','14 / 25'],
['Admin','错误登录后不能编辑、刷新与 Confirm 无反馈','已改','08 / 21 / 22'],
['Admin','擦除进度与完成后签发证书、邮件 PDF','已改；完整业务证书发信仍需实机验收','17 / 18 / 25'],
['Admin','库存 Available / Reserved / Sold','已改','15'],
['Admin','普通 Admin 管其他 Admin、付款中停用客户','已改；停用拦截属于服务器回归验证','16'],
['Admin','Collector timetable','本轮已实现并部署','01–06 / 23 / 24'],
['Admin','取消已付未发货订单、退货再上架','代码已实现；Stripe 退款事件订阅仍须核对','19 / 26'],
['Collector','出发后禁止客户直接取消、RM 间距','已改；取消限制有服务器验证','20'],
];
let html=`<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>EcoCycle · 排班流程与修改截图</title><style>
:root{font-family:Segoe UI,Microsoft YaHei,sans-serif;color:#102c29;background:#f1f6f3;line-height:1.75}*{box-sizing:border-box}body{margin:0}main{max-width:1200px;margin:auto;padding:30px 24px 90px}header{background:#063c31;color:#fff;padding:36px;border-radius:24px;margin-bottom:22px}h1{font-size:34px;line-height:1.25;margin:0 0 12px}h2{font-size:24px;margin:36px 0 16px}h3{font-size:19px;margin:0 0 8px}p{margin:10px 0}a{color:#087953}header a{color:#c7ffe8}nav{display:flex;gap:18px;flex-wrap:wrap;margin-top:18px}.tag{font-size:12px;letter-spacing:.1em;text-transform:uppercase;color:#a8dac4}.note{background:#fff7dc;border:1px solid #ebd99c;padding:16px 20px;border-radius:14px}.panel,figure{background:white;border:1px solid #d5e5dc;border-radius:18px;padding:22px;margin:16px 0}.steps{counter-reset:step;display:grid;grid-template-columns:1fr 1fr;gap:14px}.step{counter-increment:step;background:white;border:1px solid #d5e5dc;border-radius:16px;padding:22px}.step h3:before{content:counter(step) ' · ';color:#079a6a}.where{color:#087953;font-weight:600}.table{overflow:auto}table{border-collapse:collapse;width:100%;background:white;font-size:14px}td,th{padding:11px 14px;border:1px solid #dce8e0;text-align:left;vertical-align:top}th{background:#dff0e7}code{background:#eaf1ec;padding:2px 5px;border-radius:4px;overflow-wrap:anywhere}.gallery{display:grid;grid-template-columns:1fr 1fr;gap:18px}.gallery figure{margin:0;min-width:0}figure.wide{grid-column:1/-1}figure img{display:block;max-width:100%;max-height:620px;height:auto;margin:18px auto 0;object-fit:contain;border:1px solid #dbe8df;border-radius:10px}summary{cursor:pointer;color:#087953;font-weight:600}details img{max-height:none;width:100%}figcaption{font-size:14px;color:#4c6660}.figure-id{color:#087953;font-size:12px;font-weight:700}.muted{font-size:13px;color:#5b716b}footer{margin-top:34px;color:#60736e} @media(max-width:720px){main{padding:16px}header{padding:24px}h1{font-size:28px}.steps,.gallery{display:block}.step,figure{margin-bottom:14px!important}}@media print{nav,summary{display:none}header{background:white;color:#102c29}figure{break-inside:avoid}figure img{max-height:580px}.gallery{display:block}}
</style><main><header><div class="tag">EcoCycle · FYP2 · 2 November 2026</div><h1>Collector timetable<br>操作流程与修改截图</h1><p>排班已接入预约名额、派单和收集员查看；此前队友反馈的页面修改也收录在内。</p><nav><a href="#start">先怎样使用</a><a href="#feedback">反馈处理表</a><a href="#data">Supabase / Data Dictionary</a><a href="#shots">${shots.length} 张截图</a><a href="#validation">验证范围</a></nav></header>
<div class="note"><b>截图说明：</b>全部截图由当前项目的真实 Flutter 页面渲染，使用独立的测试账号、商品和预约数据，展示不同状态；不是你生产账号的实时记录。本次截图没有创建云端假订单、退款或发送示例邮件。Supabase 的迁移与只读检查另列在验证部分。</div>
<section id="start"><h2>第一次使用：先发布排班</h2><p><b>先重新运行 App / 刷新管理员页面，再到 Admin → Collectors → Timetable 安排未来时段。</b>迁移只保留原来已分配任务对应的时段，不会自动把收集员未来 30 天全部设为上班。没有排班就没有新的预约名额。</p><div class="steps">${steps.map(([title,where,body])=>`<article class="step"><h3>${title}</h3><p class="where">${where}</p><p>${body}</p></article>`).join('')}</div>
<div class="panel"><h3>名额的计算例子</h3><p>明天 09:00–11:00 排了 2 名有效收集员，已有 1 笔 pending/confirmed/assigned 预约，客户看到 <b>1 left</b>。两笔预约后显示 <b>Full</b>。如果一人负责两笔不同日期或不同时段的任务，则可以正常安排。</p><p>今天关闭 Available 不会取消未来已安排的工作；当天派单和实际出发仍检查即时状态。现阶段每个两小时时段已经包含行车和检查，不额外自动封锁相邻 30 分钟。服务区域采用现有文字字段，由管理员核对地址，未加入地图区域自动匹配或路线优化。</p></div></section>
<section id="feedback"><h2>队友反馈：什么已改、什么未做</h2><div class="table"><table><thead><tr><th>端</th><th>反馈</th><th>处理结果</th><th>截图编号</th></tr></thead><tbody>${feedback.map(row=>'<tr>'+row.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>').join('')}</tbody></table></div></section>
<section id="data"><h2>Supabase 与 Data Dictionary</h2><div class="panel"><p><b>本轮 SQL 已部署，无须再次粘贴：</b><code>supabase/collector_timetable_20261102.sql</code>。没有新的 Edge Function、API key 或 Secret。原有 SMTP 配置继续使用。</p><p>已确认新增表 10 个字段、RLS 开启、客户端无直接写权限；9 笔旧任务已关联到 7 个排班时段。管理员周接口正常返回 28 个时段统计。旧任务共用历史时段的情况保留，新派单仍禁止同人同槽重复安排。</p><p>报告需添加 <b>Collector_Schedule</b>，并在 <b>Pickup_Task</b> 加 <code>schedule_id</code>（UUID 外键，旧取消任务可以为空，新派单必须关联排班）。原有 4.2.2 属性全部保留。</p></div><div class="table"><table><tr><th>Collector_Schedule 属性</th><th>类型</th><th>用途</th></tr>${fields.map(row=>'<tr>'+row.map(v=>'<td>'+esc(v)+'</td>').join('')+'</tr>').join('')}</table></div><p>唯一约束：<code>(collector_id, work_date, time_slot)</code>。ERD：Collector 1 → 多 Collector_Schedule；Collector_Schedule 1 → 多历史 Pickup_Task，同一时段最多一笔有效任务。管理员创建/修改人连接到 User。</p><p>此前更新仍需要写入报告：Data_Wipe_Consent 的 4 个进度属性；Notification_Email_Delivery 邮件队列表；Marketplace_Product.return_state；Order_Item 的库存释放时间/商品快照；Return_Request 的收回检查和退款进度属性。准确字段表已写入 <code>supabase/data_dictionary_contract.md</code>。</p><div class="note"><b>Stripe 仍需你核对：</b>Sandbox → Workbench → Webhooks → 当前 Supabase destination，保留已有 Checkout 事件并确认订阅 <code>refund.created</code>、<code>refund.updated</code>、<code>refund.failed</code>。本轮没有读取或更改 Stripe Dashboard 的事件订阅。</div></section>
<section id="shots"><h2>页面截图</h2><p class="muted">每张图对应当前代码的真实组件。展开可看全尺寸；也可在同目录 screenshots 中取得原始 PNG。</p>`;
for(const group of ['排班','客户','管理员','收集员']){
  html+=`<h2>${group}</h2><div class="gallery">`;
  for(const [file,role,title,caption] of shots.filter(x=>x[1]===group)){
    const bytes=fs.readFileSync(path.join(root,'screenshots',file+'.png'));
    if(bytes.length<1000) throw Error('Invalid PNG '+file);
    const wide=bytes.readUInt32BE(16)>1000;
    html+=`<figure id="shot-${file.slice(0,2)}" class="${wide?'wide':''}"><div class="figure-id">${file.slice(0,2)} / ${role}</div><h3>${title}</h3><figcaption>${caption}</figcaption><details><summary>展开截图 / 再点收起</summary><img alt="${esc(title)}" src="data:image/png;base64,${bytes.toString('base64')}"></details></figure>`;
  }
  html+='</div>';
}
html+=`</section><section id="validation"><h2>验证与使用边界</h2><div class="panel"><p>本轮 <b>287 项 Flutter 测试全部通过，12 个排班数据库场景通过，Flutter analyze 无问题，Web Release 与 Android Debug 编译成功。</b>详细日志索引见同目录 verification.json；数据库场景包括冲突、容量、权限、复制回滚和账号停用保护。</p><p>Supabase 表、关联、RLS 和管理员读取接口已在真实项目检查。PGlite 的数据库测试属于本地回归，不等同于真实多人并发负载测试；截图来自 Flutter 测试渲染，不等同于 Chrome / Android 实机逐步验收。</p><p>业务邮件此前已真实发到 ecocycle081@gmail.com，并由你确认收件。完整回收证书业务发信、Stripe 异步退款及 Android 实机全流程仍建议最后各走一遍。没有改动现有客户密码，也没有向历史客户补发通知。</p></div></section><footer>EcoCycle · 本地操作说明 · 所有图片已嵌入，此 HTML 可单独复制给队友查看。</footer></main></html>`;
fs.writeFileSync(path.join(root,'index.html'),html);
fs.writeFileSync(path.join(root,'screenshots.json'),JSON.stringify(shots.map(([file,role,title,caption])=>({file:file+'.png',role,title,caption})),null,2));
console.log(JSON.stringify({gallery:path.join(root,'index.html'),screenshots:shots.length,bytes:Buffer.byteLength(html)}));
