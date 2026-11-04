# EcoCycle 七项问题回归测试报告

测试日期：2026年10月25日。代码基线：`fc0dae9`；主要修复提交：`83da073`。原始报告：`2026-10-25-test-report.md`，保留原始失败记录。

结论：5项已通过实际页面回归；QA03通过本地SQL隔离测试，云端独立场景待验证；QA05入口已部署，但实际地址识别仍未通过。不能将本轮结果写为7项全部通过。

## 结果总表

| 编号 | 原问题 | 本轮结果 | 证据 |
| --- | --- | --- | --- |
| QA01 | 估价预览与保存金额不一致 | 通过 | 云端同组合RM330 → RM330；本地256种组合一致 |
| QA02 | 退款商品重新上架后无法创建新订单 | 通过 | 云端拒绝重新上架；本地SQL也拒绝 |
| QA03 | 未完成checkout未阻止删除账号 | 本地通过 云端待验证 | 独立checkout拦截及取消后解除拦截均通过 |
| QA04 | marketplace-refund入口不存在 | 通过 | Sandbox订单RM599退款成功；客户与管理员同步 |
| QA05 | reverse-geocode入口不存在且地址不能识别 | 部分修复 功能仍未通过 | 404已消失；选点后仍没有识别地址 |
| QA06 | Debug调价保存后误报错误 | 通过 | 0.750 → 0.740自动更新且无延迟错误；已恢复0.750 |
| QA07 | Stripe返回页显示HTML源码 | 通过 | success与cancel均返回可读文本；HTTP200 |

## 自动化验证

- Flutter测试：225项通过，包含等待保存后延迟反馈的调价回归测试。
- 本地PostgreSQL兼容运行时PGlite：58项通过，0项失败；包含22次migration、字段完整性和业务场景。
- QA01矩阵：5种issues的32种子集 × 3项功能题的8种组合，共256种；检查预览金额、保存金额及原始答案。
- Flutter静态分析：No issues found。仅修正QA专用入口的两个相对import提示，没有改应用业务逻辑。
- 最新Flutter Web release构建成功；管理员使用最新Debug构建复测QA06。
- 云端函数探测：refund和reverse-geocode从404变为401登录保护；401只证明入口存在，不能证明已登录业务功能成功。
- 本轮主要使用浏览器页面连接真实Supabase；未重测Android相机、GPS或整个39步流程。Smart Bin和Reward仍排除。

## 各项复测详情

### QA01 估价预览与保存一致性

使用原失败组合：Apple iPhone 13 128GB；解锁Yes、屏幕Flawless、机身Light scratches、指纹和基本功能及相机Yes、电池Reduced capacity、Liquid damage。云端预览显示RM330、基准RM680、总系数49%。点击Continue to pickup details后，Arrange pickup仍显示RM330。没有提交新的预约。

本地256种组合同时检查原始core_functions_ok、biometric_ok、cameras_ok与issues，避免价格偶然相同掩盖答案被覆盖。本轮只验证新建估价；旧估价不会自动修复，也没有改动已确认最终回收价。

截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/qa01-preview-rm330.jpg`、`qa01-saved-rm330.jpg`。

### QA02 已出售商品重新上架保护

完成QA04退款后，测试商品归档。管理员编辑该商品，取消Archive并保存，收到明确提示：This device was sold before and cannot be listed again. 关闭编辑后商品仍为Archived。本地SQL验证同样的具体错误和归档状态。

本轮验证的是同一product_id禁止再次出售；没有新增销售批次，也没有删除历史order_item。

截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/qa02-relisting-blocked.jpg`。

### QA03 未完成付款与删除账号

本地隔离流程：先确认客户没有删除阻碍 → 创建并关联open Stripe checkout → 返回checkout专属拦截原因 → 取消checkout → 删除阻碍重新变为null。通过，避免将其他订单或预约的阻碍误算为本项通过。

云端Customer A已经存在Processing订单，无法用该账号证明仅checkout导致删除被阻止；专用B已在前轮删除。本轮没有删除真实客户，也没有新建账号。剩余验证需要一个没有进行中订单或预约的专用测试客户，建立未付款checkout后检查删除入口提示，再取消checkout核对阻碍解除。

### QA04 Sandbox退款及状态同步

对前轮已批准退货的测试订单ORD-971DC12C执行Refund now，金额RM599。管理员显示Order Refunded、Payment Refunded、Return Refunded，并记录Stripe退款编号`re_3UUFiNEGTHio57Au184YnMWe`。客户My orders同步为Refunded，测试商品归档。

该操作使用原Sandbox测试订单，没有真实资金交易。本轮未另行打开Stripe Dashboard核对；结论基于实际退款函数完成、退款编号和两端订单状态，不能写成已人工检查Stripe Dashboard。

截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/qa04-refunded-admin.jpg`、`qa04-refunded-customer.jpg`。

### QA05 地图地址识别仍需处理

reverse-geocode匿名调用现在返回401 Sign in required，原404部署问题已消失。已登录Customer A从Me进入Pickup address，选择地图点后点击Use this point，页面仍未提供识别地址；测试期间出现No address found for this pin. Check the address before saving.，原手填地址保留。

测试坐标包括1.86980, 102.94622及邻近点1.86981, 102.94622。独立使用函数相同参数请求公开Nominatim接口时，邻近点返回HTTP200和Jalan Setia Jaya 12、Bandar Penggaram、Batu Pahat、Johor、83050、Malaysia。该结果证明上游存在地址数据，不足以确认Supabase环境中的具体失败原因。

下一步：核对已部署版本和Edge Function调用日志；检查reverse_geocode_cache与claim_reverse_geocode_slot是否可用；检查外部请求、超时及空地址缓存。页面当前将lookupFailed和无地址结果显示为相同提示，不能凭提示确定根因。

未保存任何地址或坐标改动。截图`qa05-address-lookup-result.jpg`记录返回后的原地址表单，短暂错误提示未保留在该截图中。

### QA06 管理员调价反馈

在Debug管理端将Battery Weak由0.750改为0.740，列表自动更新为0.740，无需手动Refresh；观察超过5秒，没有再出现原来的通用错误。恢复0.750后同样自动更新。对应延迟组件测试通过。

截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/qa06-factor-updated.jpg`、`qa06-factor-restored.jpg`。

### QA07 Stripe返回页面

success与cancel入口均为HTTP200，正文为可读提示，页面不再显示HTML源码。success说明返回应用检查付款且不要重复支付；cancel说明返回应用取消未付款checkout以释放商品。本轮检查返回页面，没有为本项重复付款。

当前是纯文字页面，尚未自动跳回App。纯文字展示解决原缺陷，自动返回属于后续体验改进。

截图：`F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/qa07-return-success.jpg`。

## 本轮数据变更及后续

- 保留一笔新的iPhone 13 128GB回归估价RM330，没有提交预约。
- 原QA订单ORD-971DC12C已退款，QA商品已归档；原ORD-624BD471未更改。
- Battery Weak已恢复0.750；客户原地址与头像未修改；没有再次删除账号。
- 只更新QA脚本和测试报告，没有修改生产业务代码或部署SQL。
- 优先修复QA05的已登录地址识别链路；然后补QA03云端独立场景验证。

原始证据目录：`tool/qa/results/regression-2026-10-25/`，包含database.json、cloud.json、构建与分析日志和Flutter测试日志。截图已移至 `F:/StudioProjects1/EcoCycle_Local_Artifacts/qa-results/regression-2026-10-25/screenshots/`。
