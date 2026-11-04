# EcoCycle — 队友测试反馈修改记录

日期：2026-11-02。范围：Customer、Admin、Collector；保留 Home pickup。

| 端 | 反馈 | 处理结果 |
| --- | --- | --- |
| Customer | OTP 改为 6 位 | 注册和重设密码限制为 6 位数字；Supabase Auth 邮件 OTP 已改为 6 位。 |
| Customer | 选择服务后不能返回 | 首页返回按钮/系统 Back 可回到 Choose service，保留登录；详情先回上一级。 |
| Customer | Product detail 的 Stock | 移除客户详情页的 Stock 显示；数据库库存和管理员库存仍保留。 |
| Customer | 到店回收、营业时间和地址 | 按最新要求不加入；继续只有 Home pickup。 |
| Customer | 银行号码格式校验 | 回收收款使用 bank account number：允许空格/连字符输入，规范化后 6–20 位数字；非法字符拒绝。付款卡号/CVC 继续由 Stripe 验证。 |
| Customer | Add to cart 后图标没更新 | 商品列表和详情使用一致的购物车数量徽标，添加/移除后同步。 |
| Customer | 选择购物车商品结账 | 增加勾选/全选；总价、Review order 和提交商品一致；未选商品保留在购物车。 |
| Customer | 通知没有刷新 | 增加刷新按钮、加载状态和下拉刷新，保留实时更新；显示最新 100 条。 |
| Customer | 通知 Email | 新通知进入业务邮件队列，每分钟发送；失败重试，结果不确定需管理员检查后手动重试。 |
| Admin | 密码显示/隐藏、错误登录后不能修改 | 固定表单/autofill 身份和 FocusNode，失败后恢复编辑；防止延迟读取记住的邮箱重建密码输入框。 |
| Admin | Home 刷新没有 loading | 刷新保留现有数据，同时显示进度，阻止重复请求。 |
| Admin | Confirm booking 没有反馈 | 当前行显示处理中、成功或错误；允许失败后重试。 |
| Admin | 擦除证书和 Email | 申请后显示等待设备/等待处理；实际开始后显示处理中；实际完成并确认后签发，邮件附 PDF。确认预约不会直接签发。 |
| Admin | 库存状态不清楚 | 增加 Available、Reserved、Sold、Archived 等状态标识/筛选及退货处理状态。 |
| Admin | 普通 Admin 修改其他 Admin | 服务器限制为 Owner 管理其他管理员；Owner 为 ecocycle081@gmail.com。自己的角色和 Owner 账户保护仍保留。 |
| Admin | 客户付款期间可停用 | 活跃 Checkout、未完成订单、处理中退款等会阻止停用；Checkout 与停用通过同一用户行锁避免竞态。 |
| Admin | Collector timetable | 后续获准后已实现并部署：管理员日/周排班、收集员只读查看、预约容量和派单冲突检查；截图及流程见下文。 |
| Admin | 已付款订单无法取消退款 | 未发货订单可填写原因后 Cancel and refund；发货后使用退货流程；Stripe 成功确认前维持锁定。 |
| Admin | 退款商品没有回到市场 | 未发货取消退款后可重新上架；退货需收回、检查合格且退款成功，再手动重新上架。原订单/支付记录保留。 |
| Collector | 出发后客户还能取消 | 客户直接取消只允许任务尚未出发且为 assigned；服务器同步拦截。现场拒绝最终报价的流程仍保留。 |
| Collector | 最终报价 RM 太贴近数字 | 增加 RM 前缀与输入数值的水平间距。 |

## Supabase 与 Stripe

已在项目 `knhzluuoldxpvipzdmdr` 执行：

1. `supabase/feedback_security_20261102.sql`
2. `supabase/marketplace_feedback_20261102.sql`
3. `supabase/notification_email_20261102.sql`
4. `supabase/notification_email_schedule.sql`，每分钟自动处理业务邮件。

已部署 `marketplace-checkout`、`marketplace-refund`、`marketplace-webhook` 和
`notification-email`。OTP 长度已经更新。Owner 状态、4 个擦除属性、库存唯一索引、
邮件表和定时任务均通过云端只读查询确认。不需要再次粘贴这些 SQL。

`NOTIFICATION_SMTP_USER` 和 `NOTIFICATION_SMTP_PASSWORD` 已存在并通过真实 Gmail
SMTP 测试。业务邮件与 Authentication 邮件使用不同执行路径，不能直接读取 Auth
保存的 SMTP 密码。可以使用同一 Gmail / App Password，无需另开邮箱。
`NOTIFICATION_WORKER_KEY` 与对应 Vault secret 已由安装脚本安全生成。

仍需在 **Stripe Sandbox → Workbench → Webhooks → 现有 Supabase destination →
Edit destination / Events** 确认保留原有 Checkout 事件，并加入：

- `refund.created`
- `refund.updated`
- `refund.failed`

沿用现有 `marketplace-webhook` URL 和 signing secret。新增事件用于异步退款结果回传。
本轮无法检查 Stripe Dashboard 订阅状态；不能把代码已部署写成 Stripe 事件已配置。

## Data Dictionary 需要更新的内容

原始 4.2.2 的必需属性全部保留。准确字段、类型、关系已经追加至
`supabase/data_dictionary_contract.md` 的 **Teammate feedback implementation**。

| 实体 | 更新 |
| --- | --- |
| Admin | 原有 admin_role / permission_level 增加 owner 值，无新登录角色。 |
| Data_Wipe_Consent | 增加 wipe_started_at、wipe_started_by、wipe_completed_at、wipe_note。 |
| Notification_Email_Delivery | 新增邮件队列表，14 个字段，包括通知/收件人外键、状态、重试次数、时间和发送结果。 |
| Marketplace_Product | 增加 return_state；保留 stock_quantity。 |
| Order_Item | 增加 inventory_released_at、product_snapshot；允许保留退款后的历史销售行，同时只允许一笔有效库存占用。 |
| Return_Request | 增加发起人、收回/检查人员和时间、检查结果，以及 Stripe 退款状态和标识，共 12 个字段。 |
| Collector_Schedule | 新增排班表，10 个字段；每名收集员、日期、时段唯一。 |
| Pickup_Task | 增加 schedule_id 外键，新派单关联排班；历史取消任务允许为空。 |

购物车勾选、OTP、导航、刷新状态、密码显示/隐藏、RM 间距没有新增数据库字段。
没有新增 Drop-off / Shop；排班使用 Collector_Schedule，不另建 Collector_Shift。

## Collector timetable 已实现流程

完整图文说明：`F:/StudioProjects1/EcoCycle_Local_Artifacts/timetable-feedback-2026-11-02/index.html`，包含 27 张当前
Flutter 页面截图。截图使用隔离的测试数据，不是生产账号的实时交易记录。

1. Collector → Me → Edit work details：填写车牌、负责区域；Available 表示当前可出发。
2. Admin → Collectors → Timetable：日/周视图，选择收集员和日期，编辑工作时段与备注。
   每天固定 09:00–11:00、11:00–13:00、14:00–16:00、16:00–18:00；统一马来西亚时间。
3. 客户估价后预约：没有排班显示 No service，容量用尽显示 Full，pending 预约也占名额。
4. Admin → Home Collection：确认后派单。服务器检查账号、车牌/区域、排班和已有任务；
   当天分配额外检查 Available。未来排班不受今天 Available 开关影响。
5. Collector → Me → My schedule：只读查看自己的日/周安排，打开任务详情并进入 Tasks。
6. 已有任务的时段不能直接改休息：先安排替代人员并改派。未派单预约同样保护总容量。
7. 筛选一名收集员后可 Copy previous week；只复制工作时段，冲突时整批撤回。

可编辑今天至未来 30 天，已结束时段不能修改。每个两小时时段包含行车和检查，不再
额外封锁相邻 30 分钟。服务区域沿用文字字段，由管理员核对客户地址；没有自动地图
区域匹配。排班变动通知收集员并记审计日志，客户预约实际变化时沿用相应通知。

`supabase/collector_timetable_20261102.sql` 已部署，无需新增 Secret 或 Edge Function。
已确认 10 个字段、RLS 和客户端禁写，9 笔旧任务关联 7 个时段；未自动添加未来工作日。
首次使用必须由管理员安排未来排班，否则客户没有新预约名额。

最新排班回归：287 项 Flutter 测试通过、12 个 PGlite 排班场景通过、Flutter analyze
无问题。真实 Supabase 管理员周接口返回 28 个时段统计。最终编译结果和验证边界记录在
`F:/StudioProjects1/EcoCycle_Local_Artifacts/timetable-feedback-2026-11-02/verification.json`。

## 此前反馈修改的验证记录

| 检查 | 结果 |
| --- | --- |
| 最终全量 Flutter 测试 | 281 passed，0 failed；日志 results/feedback-flutter-tests-final.log。 |
| Flutter analyze | No issues found。 |
| Web 编译 | build web 成功。 |
| Android 编译 | build apk --debug 成功。 |
| 安全/邮件 SQL 回归 | 42 passed，0 failed；包括迁移、权限、队列和 89 个原始字段检查。 |
| Marketplace SQL 回归 | 9 个本地场景通过。 |
| 支付 Deno 测试 | 14 项通过。 |
| 邮件 Deno 测试 | 3 项通过：HTML/主题处理、SMTP 不确定结果、PDF 生成。 |
| 云端 SMTP 与实际收件 | Owner 测试邮件第 1 次尝试发送成功，发送时间为 2026-11-02 17:53:47（Asia/Kuala_Lumpur）；用户于 2026-11-02 确认收到。 |
| 未认证调用邮件函数 | HTTP 401，拒绝匿名派发。 |

测试曾发现导航通知反复触发重建及邮件面板测试等待问题；修复后运行以上最终全量测试。
测试计数中的 SQL 检查包括迁移检查，不表示 42 次真实线上业务交易。

本轮包含本地 Flutter 测试、PGlite 数据库回归、Deno 邮件/支付逻辑测试、编译及云端
部署检查。PGlite 不等于真实并发 PostgreSQL 负载测试；真实 Stripe 新退款和 Android
实机完整交易流程仍需最后走一遍。浏览器自动化因工具无法可靠识别当前 Windows Chrome
URL 而停止，未把该项标记为真实浏览器操作通过。

邮件云端测试发送一封到 Owner（ecocycle081@gmail.com），SMTP 接受且数据库为 sent；
用户已确认收到标题为“EcoCycle business email test”的邮件，业务邮件发送与实际收件验证通过。
本次收件确认针对该测试邮件；预约、订单和擦除证书的完整业务触发流程仍按相应验收步骤验证。
没有向所有历史客户补发旧通知，也没有删除旧订单或改动现有客户密码。
