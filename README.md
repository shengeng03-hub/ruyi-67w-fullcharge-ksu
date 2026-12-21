# MIX Flip 一代 (ruyi) 67W 满血充电 — KernelSU 模块 v1.4

仅限小米 MIX Flip 一代（代号 `ruyi`，原厂 67W HyperCharge、4780mAh）。
安装脚本会校验设备代号，不是 ruyi 直接中止。已在 HyperOS 4 + KernelSU 系管理器（SukiSU Nova）实机验证。

## 策略（v1.4：删除全部温度分档）

应用户要求，v1.4 删除了 v1.3 以前的全部电池温度分档。充电期间守护进程每 1 秒：

- 暂停 `mi_thermald`，清除其降功率投票（`charge_control_limit`）和所有充电相关 cooling device（battery/charg/usb 等）；
- 把全部可写的充电电流上限节点写到满血值（电池侧 15A、输入 6.0A）；
- 每约 30 秒做一次 ccc 探测：直接写 `constant_charge_current` 后读回，日志记录 `stuck`（写入生效）或 `overwritten`（被内核投票覆盖）。

不再按电池温度降功率。电量 ≥85% 或未充电时不再干预，并恢复 `mi_thermald`（85% 以上是电压恒压收尾，不是温度控制）。

可选保命线：`config.conf` 的 `SAFETY_CUTOFF_TEMP` 默认 0（禁用）；设为 550（55.0°C）后，电池温度达到该值时交还原厂温控。

### 重要：模块删不掉的那一层

内核 JEITA 阶梯充电投票和恒压（CV）收尾在内核充电驱动里，KernelSU 模块只能清用户态投票、写可写上限节点，删不掉内核投票。实测内核 `constant_charge_current`（ccc）按电池温度分档：10–15°C 为 5.0A、28°C 左右 9.74A（迄今最高，约 40W 进电池）、35–40°C ≤7.43A、40–45°C 为 5.0A。v1.4 的 ccc 探测就是用来确认直写是否被内核覆盖；若日志显示 `overwritten`，要真正删除这层限制只能改内核（设备树 JEITA 表/充电驱动），模块层面做不到。

## 实测（酷态科 10 Plus + 6A 线，HyperOS 4）

- v1.0（只清投票）：被 `mi_thermald` 冷却投票覆盖，43.1°C/56% 时仅约 3.4W。
- v1.1（45°C 以下暂停 `mi_thermald`）：投票 15→0，65–69% 电量、43–45°C 平均约 22W；但 45°C 恢复 `mi_thermald` 时电流被砸到约 0.3A。
- v1.2（暂停延续到 48.9°C、49°C 交还）：58%→69% 约 4 分钟，平均进电池约 31W（起始 41.8°C）；45.0°C 切档时保持 5.82A（约 25W），不再断流。
- v1.3（加 WebUI）：2026-12-21 冷机测试 7%→13%、电池 13–14°C，平均约 18.4W、峰值快照 19.1W，ccc 卡 5.0A（低温 JEITA）。
- v1.4 待实测：看 ccc 探测结果与甜点区（电池 25–30°C、电量 <30%）峰值。

## 打包与安装

```sh
zip -r Ruyi_67W_FullCharge_KSU_v1.4.zip module.prop customize.sh service.sh action.sh uninstall.sh config.conf README.md webroot/index.html
```

1. KernelSU 管理器 → 模块 → 从存储安装，选择 zip（覆盖安装即可）。
2. 重启。
3. 用支持小米 67W 协议的充电器 + 6A 线充电，点模块的「操作」按钮看实时温度/电流/功率，或打开 WebUI。

## 界面（v1.3 新增，v1.4 更新）

模块带 WebUI：在 KernelSU / SukiSU 管理器里点模块的「WebUI」按钮打开，
每秒刷新显示当前充电功率（进电池）、电池电压/电流、USB 输入电压/电流、
电池温度、电量、充电协议状态（小米快充协商 / 普通 5V / 未充电）、
模块状态、内核限流 ccc、ccc 直写探测结果、输入限流、温控投票和 mi_thermald 状态。
守护进程每秒把状态写到模块目录 `status.json`，界面读它渲染；
协议状态按 USB 侧电压判断（≥7.5V 为小米私有快充协商，约 5V 为未协商快充）。

## 日志与排查

- 日志：`/data/adb/modules/ruyi_67w_fullcharge/charge.log`，含每约 30 秒的功率快照与 ccc 探测行、启动时的充电节点/cooling device/debugfs 诊断转储。
- 停用/卸载模块后重启，即恢复原厂充电策略。

## 风险

v1.4 无温度保护：高温满血充电会让电池更热、老化更快，有鼓包风险；低温大电流充电有锂析出风险（内核 JEITA 仍在压，但不要指望它兜底所有情况）。
充电请勿离人、避免边玩大型游戏、避免在高温环境/被窝里充电；电池温度可在 WebUI 实时看，超过 50°C 建议拔线降温。
如机身异常发烫、鼓包或有异味，立即拔掉充电器并停用模块。刷机有风险，后果自负。
