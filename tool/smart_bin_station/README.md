# EcoCycle 实体箱桌测

ESP32 经 USB 接电脑的 **COM7，115200 baud**。两个 Logitech C270 也接这台电脑。当前桌测分配为外侧扫码镜头 **2**、箱内拍物品镜头 **0**。手机和电脑都需要能访问项目的 Supabase。

## 启动与停止

先关闭 Arduino 的 Serial Monitor 和占用摄像头的测试网页。在 PowerShell 进入以下目录，然后按需要执行命令。

```powershell
cd F:\StudioProjects1\ecocycle\tool\smart_bin_station
.\Station.cmd start
.\Station.cmd status
```

`status` 会显示进程状态和最近八行日志。看到类似 `Distance 24.0 cm -> fill 50.0%`，表示这笔超声波距离中位数（`distance_cm`）和由它换算的容量（`fill_level`）已一起上报到 Supabase。演示结束执行 `.\Station.cmd stop`，让正在运行的托盘动作完成归位后退出。

本机配置在 `%LOCALAPPDATA%\EcoCycle\smart-bin-station\private\station.json`，里面含有绑定这台箱子的私有设备凭证。请勿复制到 Git、Flutter 或团队聊天。完整日志在 `%LOCALAPPDATA%\EcoCycle\smart-bin-station\station.log`。

## 在手机上走一遍真实流程

1. 用客户账号打开新版 App 的 **Smart Bin → Dispose**，选择 **Taman ABC - DEMO（SB-ABC-003）**，查看 **Fill level**。把物品放在蓝色托盘上。箱名里带 DEMO，但这次使用的是真实设备投放页面。
2. 选择 **Computer mouse** 或 **Phone charger**（手机墙充头），再点 **Generate QR**。点击二维码可全屏显示。把手机正对外侧镜头，保留完整白边。验证后，App 会显示 **Take item photo**。
3. 把一件物品完整放在托盘中央，移开手，再点 **Take item photo**。箱端电脑会分析这张照片，App 会显示结果。若类别不符或照片无法判断，可以调整物品或光线后重拍。单独一条充电线不属于手机充电头。
4. 识别结果和本次 QR 的类别相符后，点 **Open tray**。蓝色 D25 舵机翻下并保持 **5 秒**，然后归位。
5. 鼠标投放会自动用箱内镜头再拍一张。箱端分别上报 D25 翻下与归位的指令回执、复拍照片以及空盘比对结果。**Taman ABC - DEMO** 暂按已核对的鼠标和两次舵机回执发 **100 分**，即使复拍画面不明确也能完成。启用空盘核验的箱子仍需照片确认清空。用户可在投放历史和 Rewards 钱包查看结果。断网后箱端自动重送同一笔结果，一个 QR 最多入账一次。
6. 投放显示待确认时，符合条件的用户可以在原记录补拍一次托盘。补拍只调用箱内镜头。有人开始下次投放或清运、超时或管理员已做决定时，该次补拍会失效。管理员可查看原投放前后照片及可用的补拍照片，批准后按原投放记录补发 100 分，驳回时需要填写原因。

## 安装后校准空托盘

1. 固定箱内镜头，打开平时扫描用的灯，让完整托盘和固定边缘入镜。把蓝色托盘放回接物位置，拿走鼠标、连接线和手。若表面很平整，保留清晰的托盘轮廓，或在边缘贴两个固定的对比色小标记。
2. 在箱子空闲时双击同目录的 **CalibrateTray.cmd**，确认清空后输入 `EMPTY`。在画面中用鼠标框出整个托盘和边沿，按 Enter。程序会再次取景，检查空图是否稳定；成功后自动保存参考并恢复原先运行的箱端。按 Esc 可以放弃重新校准。
3. 在实际托盘中央试放一只鼠标，测试正常落下和物品留在托盘上两种情况。桌面测试的空图只适合当时的桌面机位，装入箱子、移动镜头或更换灯光后重新校准。启用空盘核验的箱子缺少参考图时，鼠标投放会进入待确认。

## 收集员 RFID 卡登记

在空闲的桌测箱上双击 `ReadCard.cmd`，等待读卡提示后把卡贴近 HW-126，再记下显示的 UID。读卡工具暂时占用 COM7，仅用于本机登记。关闭前会恢复原来运行中的箱端程序。在 Admin 的 **Bin dispatch** 页面将该卡分配给对应的 collector。更换卡时应更新绑定。

## 满箱收集

1. 容量达到 **90%** 时，Admin 在 App 通知中心会收到满箱提醒。在 **Bin dispatch** 选择该箱的任务，点 **Assign collector**，选服务区域内可用的收集员班次。
2. Collector 打开 **My bin stops**。在桌测箱 **Taman ABC - DEMO（SB-ABC-003）** 上，任务一经分配就可点 **Start clearance**，即使班次日期在以后或已经过去。普通箱在排班当天开始。到箱前点 **Mark arrival**，再刷该任务收集员绑定的 RFID 卡，黑色 D26 才会接到开门指令。
3. 等 App 显示开门回执后取出物品，使用手机相机拍下清空后的箱子，点 **Save collection photo**。确认手和物品都离开门后点 **Close door**。
4. 收到关门回执后，任务等待超声波的新读数。关门后测得容量低于 **70%** 才完成任务。箱子没有门磁，现场仍需目视检查门的位置。

## 容量与排查

手机装好 App 就可以拔掉 USB，使用 Wi-Fi 或移动数据。电脑保持联网并运行箱端程序，ESP32 和双摄继续接电脑。

**扫码对位**时，双击同目录的 `AimCamera.cmd`，在电脑上查看正在扫码的外侧镜头。让完整二维码和白边占画面宽度约三分之一，避开屏幕反光，然后停稳几秒。按 Q 关闭预览后仍继续扫码。真实投放码生成后两分钟过期，换码后展示最新的一张。

`empty_cm` 填空箱距离，`full_cm` 填允许装满时到料面的距离。桌测示例为空箱 **40 cm**、满箱 **8 cm**，测到 **24 cm** 时显示 **50%**。装进实体箱后重新量两端距离，停站、改配置，再启动。

| 现象 | 检查 |
|---|---|
| 没有新容量 | 看 `status`。COM7 被占用时关闭 Arduino Serial Monitor。连续无有效回波时用平纸板正对 HC-SR04。容量默认每 10 秒上报一次。 |
| 手机不能发码或扫码后没有按钮 | 确认进入真实 Dispose 页面、选对实体箱、箱子可投放且有最近的设备联系和容量读数。QR 过期后重新生成。 |
| 摄像头打开失败或画面反了 | 先停站，关闭其他摄像头应用。运行下方预览，用 Tab 切换两路，用 Q 退出。如有需要，修改配置中的 `front`、`inner` 后重启。 |
| 看得到照片，但一直无法核对类别 | 用 `Station.cmd status` 查看箱端日志，确认启动时有 `Tray item recognition ready`。保持托盘光线均匀，让单个物品占据画面中央，并从 App 重新拍照。 |
| 手机提示托盘动作未确认 | 查看蓝色舵机与 COM7。ESP32 需运行支持 `t` 翻盘、`b` 归位并打印 `Blue tray D25 servo command` 的双舵机程序。先目视检查托盘位置。 |

```powershell
& "$env:LOCALAPPDATA\EcoCycle\smart-bin-station\venv\Scripts\python.exe" .\station.py --preview --front 2 --inner 0
```
