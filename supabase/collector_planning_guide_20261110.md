# EcoCycle 排班与 Reward 操作说明 — 2026-11-10

本次实现阶段 1、2、4；阶段 3 的请假/调班申请及审批暂不实现。文件已经改在本地工程；没有向共享 Supabase 执行新迁移、创建真实班次或修改积分。截图使用实际 Flutter 页面与隔离示例数据，不代表云端已经部署。

## 1. Supabase 要运行什么

在当前 EcoCycle 项目的 **SQL Editor → New query**，依次完整运行：

1. `supabase/collector_planning_20261110.sql`：两个新表、现有表新增字段、按区域查容量、批量预览发布、推荐派单及权限保护。
2. `supabase/collector_planning_cron_20261110.sql`：开启每天马来西亚时间 00:10 的自动延长任务。只处理管理员明确开启自动延长的模板。
3. 可选：`supabase/collector_planning_verify_20261110.sql`，只读检查字段、Cron、模板状态和 Reward 投影一致性。

本项目原有的 `collector_timetable_20261102.sql`、Home Collection、service flow、反馈安全及队友 Reward 迁移需要已经存在。本次是当前项目的增量升级，**不需要重跑旧的 schema.sql、Reward 初始化或种子数据**。无新增 Edge Function、API key 或 Secrets；Geoapify/地图继续沿用现有设置。

Cron SQL 使用 Supabase 默认 UTC 时区：`10 16 * * *` 对应马来西亚次日 00:10。命名任务重复执行会更新同名任务；不要另外手工建立同功能的第二个任务。若 Cron 扩展未启用且安装报权限/扩展错误，先到 Supabase Dashboard 的 Integrations/Cron 启用，再重跑第 2 个文件。参考 [Supabase Cron 安装说明](https://supabase.com/docs/guides/cron/install)。

运行 SQL 后重启 Flutter App，并刷新 Admin 浏览器。**只有运行 SQL，没有创建区域和发布班次，客户仍然会看到 No service scheduled。**

## 2. 第一次设置：Admin

入口：**Collectors → Timetable → Weekly templates & service areas**。

### A. 创建实际服务区域

1. 打开 **Service areas → Add service area**。
2. 填名称，例如 Segamat；用地图选择服务中心，也可以填写经纬度。
3. 设置服务半径，例如 10 km，并保持 Active。范围应按实际可上门范围决定。
4. Save area。地图以圆形区域匹配客户取件点，不依赖客户手填地址里的城市名称。

可以建立多个区域。如果区域重叠，系统选择包含取件点且中心最近的区域，不把多个区域的人数相加。已有未来工作班次/未完成预约的区域不能直接移动边界或停用，以免已承诺的服务范围改变。

### B. 每位 Collector 保存一次常规周模板

1. **Weekly templates**，选择 Collector 和服务区域。
2. 点击 **Mon–Fri · Full day** 一次填好工作日。
3. 例如周六选 **Morning**，周日选 **Off**；也可以单独勾选时段。
4. 设生效开始日期，需要时设结束日期。
5. 保持 **Template active**；希望每天自动补齐未来班表时，开启 **Keep the next 30 days scheduled**。
6. 点击 **Save weekly template**。

时段为 09:00–11:00、11:00–13:00、14:00–16:00、16:00–18:00，按马来西亚时间。每个两小时班次包含路程及现场检查，一名 Collector 在同一时段只能承接一笔预约。保存模板不会直接覆盖已发布班表；开启自动延长则授权后续定时补齐空白日期。

### C. 预览并发布

1. 保存后点击 **Preview publication**，或进入 **Publish schedule → Weekly template**。
2. 选择日期范围，最多至今天后 30 天。
3. 第一次设置保持 **Fill unconfigured dates only** 开启。
4. 点击 **Preview changes**，检查每一天的工作时段/服务区及结果。
5. 无冲突后点击 **Publish reviewed schedule**。发布后会记录审计并通知该 Collector。

`publish` 表示会更新；`preserved` 表示保留原日期；`conflict` 表示需要处理的冲突。任何冲突都会阻止整批发布。若预览后有人预约/修改班次，服务器会要求重新预览，避免旧预览覆盖新状态。

## 3. 日后怎么操作才省事

| 场景 | 操作 |
|---|---|
| 长期固定上下班 | 保存一份周模板，开启自动延长。每天 00:10 自动补齐明天起至未来 30 天内缺少的日期。 |
| 检查自动任务是否正常 | Weekly templates 查看 Last extension checked / 错误文字；也可点 Run enabled extensions now，随后检查 Timetable。 |
| 某段时间都只上上午 | Publish schedule → Choose days → 选择日期范围和星期 → Morning → 预览 → 发布。 |
| 某一天临时休息/公共假期 | 同上选日期 → Off；如当天已有班次，关闭 Fill unconfigured dates only 后预览。 |
| 复制上一周 | Timetable 先选 Collector，再 Copy previous week；在新页面查看日期范围、预览并发布。仅复制源日期确实存在的班次及区域。 |
| 修改今后固定工作方式 | 改周模板并保存。已发布日期不会被自动改动；若也要更新现有日期，用 Weekly template 发布并关闭 Fill only，经过冲突检查后替换。 |
| 暂停自动生成 | 关闭自动延长并保存。已发布班次保留；停用模板同样不会删除班次。 |

自动延长**不会覆盖人工编辑、已有部分班次或明确的 Off 日**。因此公共假期应保存为 Off，不应依靠删除班次表示休息。未来空白日期按最新模板生成；模板结束日期以后的日期不再生成。

如果某时段已有任务，先给同区域安排替代 Collector，再在 Home Collection 重新分配，才能把原时段改成 Off。即使尚未派单，只要减少人数会低于已预约数量，服务器也会拒绝，避免先接受预约后无人可去。

### 原本已经有的班表

旧班表保留，新字段标为 legacy/无区域；系统不会猜测旧班表应该属于哪个城市。页面会显示未映射数量。

- 没有任务的日期：Choose days 选正确区域与原工作时段，关闭 Fill only，预览后发布。
- 已有任务：只补上与该预约地图点相符的区域，并保留该工作时段，允许原任务继续；改成别的区域/休息仍需先处理派单。
- 旧预约会按已有取件坐标计入当前匹配区域的预约量，避免当成空位重复接单。没有可匹配区域时，应先建立正确覆盖范围，或处理原预约；不要为了通过验证随便填坐标。

## 4. Customer 实际看到什么

1. 照原流程估价 → Continue to pickup。
2. 确认取件地址及地图点 → 选择日期。
3. 页面显示匹配的服务区域，并按区域/日期/时段读取剩余名额。
4. 选可用时段、填写原有同意及收款信息，提交预约。

无覆盖显示 **Outside service area**；区域当天无人排班显示 **No service scheduled**；名额用完显示 **Fully booked**。查询失败时显示重试入口并禁用选时段，不把联网失败误当成有名额。更换地图点/日期会重新查询；改期也使用同一取件点的区域容量。

## 5. Admin 派单与 Collector 工作

Admin：**Home Collection → Confirm → Assign collector**。候选人会显示是否可分配、原因、服务区和当天任务数。系统首先排除休息、异区、账号无效、资料不足及同一时段已派单的人员，再优先推荐当天任务较少的人员。任务数相同时，若有上一站信息，会参考上一站到取件点的直线距离。距离不是交通时间，也不是完整路线优化。Admin 仍需点击确认；提交时服务器再次检查冲突。

Collector：**Me → My schedule** 查看 Day / Week、服务区与已分配任务；仍由 Admin 管理班表。到工作当天，在 **Edit work details** 核对车牌、工作区域并打开 Available，然后按原有任务流程开始行程。未来日期的可预约容量不受“当前是否在线”影响；当天派单仍要求 Available。

## 6. Profile Reward 连接

**Home Collection → Me → Rewards → View wallet** 打开队友已有的 Reward 页面，可继续进入积分记录及兑换功能。Smart Bin 的原 Reward 标签页入口继续保留。

Profile 数字读取原 `profiles.reward_points`；队友现有数据库投影会从 `reward_account.total_points` 同步。返回钱包后、重新进入 Me 或刷新 Profile，会重新加载积分。没有创建第二份钱包，也没有额外添加“完成预约自动加分”的规则；积分发放/扣减继续按队友模块的现有规则执行。截图中的 1200 points 是隔离展示数据，未写到真实客户账号。

## 7. Data Dictionary 需要增加什么

完整属性、类型、约束及含义已补进 `supabase/data_dictionary_contract.md` 顶部的 **Collector planning phases 1, 2 and 4 — 10 November 2026**。

- 新实体 `Collection_Service_Area`：10 个属性。
- 新实体 `Collector_Schedule_Template`：14 个属性。
- 原 `Collector_Schedule` 添加 `service_area_id`、`template_id`、`schedule_source`。
- 原 `Booking_Appointment` 添加 `service_area_id`。
- 原 Collector 的 `assigned_area` 和报告 §4.2.2 的全部原属性保留。
- Reward 无新增表/属性。推荐标记、每日任务数和距离是计算结果，不需要添加持久化字段。

## 8. 验证与截图范围

本地 PostgreSQL 隔离测试覆盖区域容量、超额预约、派单冲突、整批回滚、预览过期、已预约班次保护、旧数据区域匹配、自动延长、权限及 Reward 保护函数保留。Flutter 测试覆盖发布入口、模板保存、错误处理、预约查询与 Reward 导航/积分刷新。

验证结果：Flutter 全套 628 项通过，最终派单/Reward/规划相关补测 56 项通过，数据库隔离测试 18 项通过，`flutter analyze --no-pub` 无问题。

截图使用实际页面的本地示例数据，包含 Light/Dark 及窄屏大字检查。没有执行共享云端迁移、真实 Cron 等待运行、真实账号多端端到端测试。本次新功能的云端测试应在按第 1 节部署并创建区域/班次后进行。

截图目录：`F:/StudioProjects1/EcoCycle_Local_Artifacts/collector-planning-2026-11-10/screenshots/`，全部在项目外。主要文件：

| 文件后缀（light-/dark-） | 页面 |
|---|---|
| 01-service-areas.png | 服务区域 |
| 02-weekly-template.png | 周模板及自动延长开关 |
| 03-reviewed-publication.png | 预览与发布 |
| 04-recommended-dispatch.png | 推荐派单 |
| 05-collector-day.png | Collector 日程 |
| 06-profile-rewards.png | Profile 的积分入口 |
| 07-shared-reward-wallet.png | 队友 Reward 钱包 |
| 08-phone-large-text.png | 窄屏、大字与暗色可读性检查 |
