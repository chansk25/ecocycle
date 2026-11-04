# EcoCycle 测试记录 — 2026-10-25

基线提交：`0314b3d`。本轮只添加 QA 工具、测试入口和证据，没有修改应用业务逻辑或 SQL migration。云端 Weak 系数和 Demo 开关做了往返测试，均已恢复原值。

**状态：主要业务链已完成真实页面测试，仍有阻断问题及待验证项目，不能认定整套系统全部通过。** 已完成回收主流程、Marketplace测试支付及发货、退货审批、异常申诉与结案、重新预约、检查前取消、通知与报表。B已完成注册、停用与恢复、密码恢复及应用端删除；自动登出和Security匿名记录已核对，Supabase Auth邮箱匿名化尚未验证。Smart Bin和Reward按要求排除。

## 已执行检查

| 检查 | 结果 | 范围限制 |
| --- | --- | --- |
| `flutter analyze --no-pub` | 通过，无问题 | 静态分析 |
| `flutter test --reporter expanded` | 220 通过 | 主要为 Fake store / HTTP mock 的单元及组件测试 |
| 新增管理端调价回归测试 | 1 失败 | 捕获保存成功后延迟出现的通用错误，见 QA-06；不包含在基线220项中 |
| `flutter build apk --debug --no-pub` | 成功 | 编译成功不代表实机功能已验证 |
| Edge Function TypeScript check | 7 个入口通过 | checkout/sync/cancel/webhook/refund/return/reverse-geocode |
| `_shared/marketplace_session_test.ts` | 4 通过 | Stripe session 状态测试，使用模拟服务 |
| 本地 PostgreSQL 测试 | 53 通过、3 失败 | 包含 21 次 migration、1 项字段检查、34 组业务场景 |
| Project 1 4.2.2 | 已实现的 13 个实体字段齐全 | 依据仓库 data_dictionary_contract.md；排除未实现的 Smart Bin、Reward |
| 云端匿名访问边界 | 12 个业务表拒绝匿名读取 | 未绕过权限；不能证明所有角色的全部云端 RLS |
| 云端 Edge Function 探测 | 2 个入口 404 | 见问题 QA-04、QA-05 |

原始数据库结果：`results/database.json`。云端探测：`results/cloud.json`。

## 已确认问题

### QA-01：步骤 10–11，估价预览与保存结果不一致（高）

真实页面复现：Apple iPhone 13 128GB，解锁 Yes、屏幕 Flawless、机身 Light scratches、指纹/基本功能/相机 Yes、电池 Reduced capacity、Liquid damage。

- 预览：RM330，基准 RM680，总系数约 49%。
- 点击 Continue to pickup details 后：RM238；没有修改答案。
- 预约 BK-6DFBF2DC 保存的金额也是 RM238。
- 页面没有报错文字；错误表现为价格及保存的答案改变。

原因：`supabase/appraisal_v2.sql` 的 `private.create_customer_appraisal_v2` 先把生物识别、相机、基本功能及 issues 合并为 `functional_value`；调用旧保存函数后，没有用原始 `p_core_functions_ok` 覆盖保存值。Liquid damage 使保存的 `core_functions_ok=false`，再计算时多乘一次 0.72。

本地真实 SQL 同样复现：相同答案预览 495、保存 356。该用例保留为失败回归测试。

建议：保存各题原始答案，预览与保存统一使用 `private.condition_quote`；决定是否修复已有受影响估价时，保留已确认的最终回收价格。

![预览 RM330](F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/10-liquid-damage-quote.jpg)

![保存后 RM238](F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/11-saved-quote-price-changed.jpg)

### QA-02：步骤 31 后，退款商品重新上架会导致下一笔付款无法落单（高）

本地 SQL 复现：退款成功 → product_status=archived → 管理员将同一 product_id 重新上架 → reserve 与 attach session 成功 → verified-payment 落单失败。

错误文字：`duplicate key value violates unique constraint "order_item_product_id_key"`。

原因：`admin_update_marketplace_product` 允许 archived → available，但旧 `order_item` 仍独占该 product_id。可能造成 Stripe 付款成功后应用订单创建失败。

建议：目前的“一台设备只出售一次”设计下，阻止已关联历史订单的商品直接重新上架。若支持二次销售，应设计新的销售批次/商品记录并保留历史订单，不能直接删掉历史订单以绕过约束。

证据：`results/database.json` 的 `31 boundary` 用例。未对云端商品执行该破坏性复现，因此没有真实付款页面截图。

### QA-03：步骤 37–38，未完成 Stripe checkout 没有阻止删除账号（高）

本地 SQL 复现：客户存在状态 open 的 marketplace_checkout，尚未生成 orders；`my_account_deletion_blocker()` 返回 null。

原因：`private.account_deletion_blocker` 检查预约、订单、待付回收款和退货，但没有检查 creating/open 的 checkout。客户可能在付款链接仍有效时删除账号。

建议：删除前阻止未完成 checkout，或先由服务器确认并关闭 Stripe session，确保并发回调也有明确处理方式。

证据：`results/database.json` 的 `37 boundary` 用例。没有删除真实 Customer A，也没有在云端建立此破坏性场景。

### QA-04：步骤 31，云端缺少 marketplace-refund（高，部署问题）

`marketplace-refund` 返回 HTTP 404：

```json
{"code":"NOT_FOUND","message":"Requested function was not found"}
```

仓库有函数代码且 TypeScript 检查通过，但云端未找到同名入口。真实订单 ORD-971DC12C 的退货获批后，管理员点击 Refund now，显示 `Something went wrong. Check your connection and try again.`。订单仍为 Delivered/Paid，退货为 Approved，没有实际退款；不能认定退款流程通过。截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/31-refund-deployment-error.jpg`。

建议部署仓库的 `supabase/functions/marketplace-refund`，核对 Stripe sandbox secret 后，再执行真实测试退款及 webhook/订单一致性验证。

### QA-05：步骤 5，云端缺少 reverse-geocode（中，部署问题）

`reverse-geocode` 返回同样的 HTTP 404。真实客户页面地图可显示并选择坐标，但选点后没有成功填入识别地址；原有手填地址仍保留。此次没有保存地图点变更。

建议部署仓库的 `supabase/functions/reverse-geocode`，配置要求的服务标识后验证定位点 → 可读地址。坐标保存与地址识别应分别显示成功/失败。

### QA-06：步骤 9，Debug 管理端保存系数成功后仍报错（中）

真实将 Weak 0.750 改为 0.740 后先成功，再显示 `Something went wrong. Check your connection and try again.`；列表保持旧值，Refresh 后显示0.740。恢复0.750时同样复现，刷新确认原值已恢复。

原因：`lib/src/screens/admin/admin_pricing_page.dart:66` 使用 `setState(() => _rules = _store.loadPricingRules());`，回调返回 Future，触发 Flutter debug assertion，被 catch 映射成通用错误。建议改成不返回 Future 的块回调。新增 `admin_pricing_regression_test.dart` 等待5秒后捕获第二个 snackbar，确实失败；基线220测试仍通过，因为未验证这段延后错误。

这属于 Debug 模式的已复现问题，不能声称 release 也会抛同一断言。

### QA-07：步骤 28，Stripe 返回页显示 HTML 源码（中）

Sandbox 测试支付成功后，跳转 `marketplace-return?state=success`，页面直接显示 `<!doctype html>...`。HTTP 实际响应 Content-Type 为 `text/plain`；仓库源码设置的是 `text/html; charset=utf-8`。需要处理实际部署入口的内容类型或将返回页放到正常网页托管入口，避免用户误认为付款失败。

支付本身正常：客户尚未点击 Check payment status，管理员已看到 ORD-971DC12C，RM599，Paid/Processing；随后客户端同步成功。截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/28-stripe-return-raw-html.jpg`。

## 39 步覆盖进度

“本地通过”表示真实 SQL 或 Flutter 模拟依赖测试通过，不等于真实云端端到端通过。

| 步骤 | 当前证据与状态 |
| --- | --- |
| 1 注册、邮箱 OTP | Customer B由用户自行输入资料、密码并收取验证码；观察到验证提交后进入subsystem，管理员出现新的Customer/Active记录，真实注册后流程通过。未读取/保存密码或OTP。 |
| 2 登入登出、角色选错 | A 真实登入、登出成功；角色拦截本地测试通过，真实错角色待测 |
| 3 关闭再开保留登录 | A 整页 reload 后仍登录通过；Android 强制关闭再开待测 |
| 4 忘记密码 | 用户自行完成真实邮件验证码、重设密码及新密码登录；观察到B已登录页面，管理员Security记录25 Oct 09:30 Reset password、09:31 Signed in，真实通过。未读取密码或OTP。 |
| 5 资料/地址/头像 | 姓名、电话真实修改并刷新验证，已恢复；现有头像正常；地图显示通过，地址识别 QA-05；新头像上传和裁剪仅组件测试 |
| 6 Users & Roles | 真实管理页显示3账号，自己账号的 Manage 禁用；现有 Collector 角色正确，未改角色。服务器限制本地通过。 |
| 7–8 Collector shift/列表 | 真实显示 JJJ1234、segamat、Available，成功派单；本轮未修改车牌/区域。 |
| 9 AI Pricing | 真实 Weak 0.750→0.740→0.750；刷新验证已恢复。保存成功却报错 QA-06；本地系数影响价格测试通过。管理员搜索 iPhone 13 返回匹配容量/价格，真实通过。 |
| 10 估价 | 真实品牌搜索/机型/容量/8题/液体损坏预览通过；保存差异 QA-01 |
| 11 预约 | 真实非法 DuitNow 被拒；现金预约 BK-6DFBF2DC 成功；第二次预约显示09:00–11:00 Full且禁用，11:00–13:00可选；7日过期估价本地拒绝通过 |
| 12 通知 | 客户与管理员收到新预约通知；派单通知出现在收集员；客户通知中心确认有确认、派单、出发、到达、最终报价、完成、现金收款和证书通知。 |
| 13 派单与审计 | 真实确认及派单成功，审计记录齐全；本地冲突被拒，未做多连接并发压测。 |
| 14 开始行程 | 真实未来日期按钮禁用；Demo OFF 被服务器拒绝、恢复 ON 后开始成功。GPS来自明确标记的测试入口。 |
| 15 追踪 | 真实云端同步模拟位置、客户自动转 On the way，OSRM道路路线约0.7km/2min显示；非真实GPS或后台定位验证。 |
| 16 到达 | 模拟位置距地址约425m，正常按钮禁用；Demo到达成功。精度/过期/200m边界本地通过。 |
| 17–18 交接码/QR | 真实显示六位码和QR；一次错码显示剩4次，正确码+QA序列号验证通过。实际相机扫描待实机。 |
| 19–20 检查/接受 | 真实填写检查表、电池82%、液体损坏、报告、最终RM200；缺照片被拒，合成QA图片上传成功，客户查看并接受。 |
| 21 回收付款 | 真实测试记录现金已付RM200，编号 CASH-5500EB9E；无实际资金交换。转账分支仅本地测试。 |
| 22–23 证书/评价 | 真实管理员签发测试证书，客户可查看BK编号/QA序列号/日期；过程5星与收集员5星保存并在双方显示。 |
| 24–25 无人应门/申诉 | 第二笔BK-A4A91B61真实云端Demo异常上报→客户争议→管理员No customer fault结案通过，双方说明、GPS和结案理由可见，收集员恢复0活跃任务。记录一条明确注明模拟的doorbell；实际位置距423m，正常提交被禁用，使用Demo跳过检查。本地10分钟、2次联系、3分钟边界通过，未真实等待10分钟，不能算现场规则的完整实测。 |
| 26 取消/拒价 | 从已结案异常重新预约BK-0057A771成功，继承数据清除同意与收款方式。派单→Demo到达→客户填写原因取消成功，客户显示Cancelled/Not payable，收集员恢复0活跃任务。最终报价拒绝分支仅本地通过。 |
| 27 翻新上架 | 真实将BK-6DFBF2DC设备翻新并发布[QA TEST] iPhone 13 128GB - 20261025，成本RM100、售价RM599、Grade B、3个月保修、QA图片；客户可搜索和筛选。 |
| 28 支付/收据/PDF | 真实Stripe Sandbox 4242测试付款成功，回调在手动检查前已生成ORD-971DC12C RM599；客户检查付款同步，RC-722BA526收据及1页PDF可预览。浏览器下载至本机未证实；QA-07返回页源码问题。 |
| 29 未付款取消 | 真实先创建未付checkout，后台Reserved=1；取消成功、库存重新Available；旧Stripe链接显示会话结束，可重新购买。 |
| 30 发货/送达 | 真实测试订单发货/送达通过，QA Demo Courier及QA-20261025-971DC12C客户可见；无真实物流。 |
| 31 退货/退款 | 真实7日内退货申请和管理员批准通过；点击实际退款出现通用错误，QA-04入口未部署。订单仍Paid，未假造退款编号。本地7日边界、审批/幂等/归档通过；二次销售QA-02。 |
| 32 取消遭拒后退货 | 真实取消申请阻止发货；空拒绝理由被拒，填理由后发货/送达成功；客户仍可申请退货且已成功提交。 |
| 33 通知 | 真实公告发给1位客户、已读16→15、删除后客户Notices为空；Mark all read使20条全部已读。暂时关闭Visit report needs a response后上报BK-A4A91B61，客户仍All read且没有该条提醒，管理员收到异常提醒、客户Activity可回应。已将开关恢复ON。公告发送/删除审计均可见。 |
| 34 报表/CSV/审计 | 三种CSV复制和真实下载通过：bookings4×12、orders1×12、payouts1×9（回收完成前快照）；新回收/订单完成后报表显示2次完成回收、RM4000最终报价、RM200已付回收款、2笔订单/RM3098、0退款，增量正确。审计可见发货、送达、退货申请/批准、拒绝取消、现金付款、证书、公告操作。 |
| 35 Security/Demo | 真实3活跃账号、登录日志正确；Demo OFF服务器拒绝开始，恢复原 ON 后成功。 |
| 36 停用/恢复B | 真实管理员停用B后显示Customer/Inactive；B刷新资料提示不可用，整页重开显示 `This account is inactive. Please contact EcoCycle support.`，访问被拒。恢复后显示Customer/Active，B点Try again可进入subsystem。没有在停用状态下重新输入密码尝试登录。 |
| 37 有未完成工作不可删除 | 本地预约阻止删除通过；未付款checkout遗漏 QA-03 |
| 38 删除B | 已获用户当场确认并通过应用提交删除；B自动登出，显示账号已删除，Security显示3个Active accounts、1个Deleted by owner，B历史记录改为Deleted user。Users列表的Deleted标记、Supabase Auth邮箱匿名化及删除后原凭据登录拒绝仍待核对；本地Auth fixture通过不能代替真实验证。 |
| 39 不活跃登出 | 本地注入时钟验证客户31天/管理员8天通过；未更改用户手机/电脑系统日期 |

清单第10步应调整：只看预览不会保存；点击 **Continue to pickup details** 才保存至 Quotes。这符合之前的需求。

## 真实测试数据与恢复情况

- A 姓名 `sk` → `sk QA` → **已恢复 `sk`**。
- A 电话空 → `0123456789` → **已恢复空**。
- 原头像、默认地址及坐标 **未更改**。
- 新增一条 iPhone 13 128GB 估价，保存额 RM238（QA-01）。
- 新增预约 **BK-6DFBF2DC**：2026-10-26，09:00–11:00，现金，资料清除证书已请求。已通过模拟定位完成回收，最终RM200，检查/评级文字明确注明 QA TEST ONLY；照片也是明确标记的合成测试图。
- 该预约通知已标已读。其余原记录未删除。
- Weak系数已恢复0.750；Demo开关已恢复原ON。专用测试B已完成应用端删除；没有云端改角色或真实资金交易。Stripe Sandbox测试付款RM599已成功，不涉及真实卡款。
- 测试记录 CASH-5500EB9E 表示模拟现金确认，无实际资金交换；测试证书并不证明任何真实设备已经擦除。
- 数据库套件的所有测试用户/订单/资金/GPS均为本机内存数据，运行结束销毁。

![资料恢复](F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/05-profile-restored.jpg)

![预约确认](F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/11-booking-confirmed.jpg)

![DuitNow验证](F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/11-invalid-duitnow.jpg)

- Marketplace测试订单ORD-971DC12C，收据RC-722BA526，RM599。取消申请被测试拒绝后，已模拟发货/送达并提交退货。旧ORD-624BD471未改动。
- ORD-971DC12C退货已批准但退款失败，保持Paid/Approved待部署退款函数后继续。没有伪造Stripe退款编号。
- 新增Samsung S23 256GB完好估价RM600，预览与保存一致；BK-A4A91B61（26 Oct 11:00–13:00）已作为模拟无人应门案例结案，No customer fault。GPS和doorbell均为明确标识的测试数据。
- 测试公告已删除，A通知已按测试要求全部标为已读。Visit report needs a response原ON，测试OFF后已恢复ON。
- 第三笔BK-0057A771为BK-A4A91B61的重新预约（27 Oct 09:00–11:00），已完成到达后、检查前取消。没有遗留活跃回收任务。
- Customer B（Alvin）由用户完成注册及密码恢复；停用与恢复测试后，已获确认执行账号删除。自动登出和Security的Deleted by owner计数已核对，历史登录记录匿名显示Deleted user。Supabase Auth邮箱匿名化尚未验证。头像Choose from gallery在内嵌浏览器中两次未获得文件选择事件，没有应用报错；作为浏览器交互限制待实机验证，不记作已证实产品缺陷。
- 最后一次报表快照：6笔预约、2次完成回收、4次取消、3次异常、最终回收报价合计RM4000、已付回收款RM200、市场2笔/RM3098、0退款、2位新增客户；与本轮3笔新增预约（1完成、2取消）和B注册一致。`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/34-final-reports.jpg`。
- 收据复制首次读取拿到旧剪贴板内容，重试读取为空；内嵌浏览器未能取得有效复制文本，不能记作通过，也尚不能排除工具剪贴板限制。PDF一页预览已验证，实际本机下载与复制留待普通浏览器/手机复测。

## 尚需完成的真实环境检查

- B应用端删除、自动登出及Security匿名记录已验证；仍需检查Users列表Deleted标记、Supabase Authentication邮箱是否为deleted+…@deleted.invalid，以及原凭据是否无法登录。删除前已核对B对应UID；删除后的Auth页面刷新未完成，不能将旧页面当作删除失败的证据。
- Android实机的相机QR扫描、头像选择/裁剪/上传、真实GPS移动、权限拒绝/恢复及后台定位；浏览器模拟位置无法证明这些功能。
- 真正关掉Android应用再重开，以及实机闲置登出；本轮只有网页重载和注入时钟单元测试。
- 正常现场10分钟等待和两次联系间隔；本轮云端使用Demo异常报告，本地SQL覆盖时间边界。
- 云端转账回收付款、拒绝最终报价、错角色登录、账号删除阻止流程的UI实测；这些相关逻辑已有本地覆盖，但不能替代云端验证。
- 部署缺失的退款及反查地址函数后，复测Stripe Sandbox退款、订单/库存状态和地图地址自动识别。

## 后续衔接

管理员51373、收集员51374、客户A51375保持登录；51374使用单独的debug模拟GPS入口（橙色标记），业务代码/鉴权未替换。客户B已完成应用端删除，51376回到登录页并显示删除成功提示；该测试账号不应继续用于业务测试。

接下来补验B的真实Auth邮箱匿名化、Users列表状态和原凭据登录拒绝。密码恢复已通过页面日志核对；相关Security页面截图为F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/screenshots/04-b-password-recovery-log.jpg。退款和地址识别需要先部署缺失函数才能复测。密码、登录OTP、Stripe secret不写入QA文件。
