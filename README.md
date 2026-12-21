# MIX Flip 一代 (ruyi) 67W 满血充电 — KernelSU 模块 v1.7

v1.6 修复（审计发现）：v1.4/v1.5 清除充电冷却投票时用的 `*cp*` 匹配在 ruyi 上会误伤 CPU 冷却设备（`cpufreq-cpu*`、`cpu-cluster*`、`cpu-hotplug*`、`pause-cpu*`，已用实机 cooling device 清单核实），等于每秒把 CPU 温控投票清零、削弱 SoC 热保护；v1.6 只清充电路径设备（ruyi 上实际只有 `battery`）。另加：分档下切 0.3°C 防抖（避免温度在档位边界抖动时限流反复跳变刷日志）、`mi_thermald` 若被 init 重启会自动再次暂停、`status.json` 的目标电流改为实际档位值。50°C 分档策略与 v1.5 一致。

仅限小米 MIX Flip 一代（代号 `ruyi`，原厂 67W HyperCharge、4780mAh）。
安装脚本会校验设备代号，不是 ruyi 直接中止。已在 HyperOS 4 + KernelSU 系管理器（SukiSU Nova）实机验证。

## 策略（v1.5：50°C 起降功率）

守护进程每 1 秒读取电池温度（`/sys/class/power_supply/battery/temp`）：

| 电池温度 | 行为 |
|---|---|
| < 50.0°C | 暂停 `mi_thermald` 并清除其降功率投票（`charge_control_limit` / 全部充电相关 cooling device），电流上限放开到满血（电池侧 15A、输入 6.0A） |
| 50.0–51.9°C | 继续暂停 `mi_thermald`，模块自己限流：电池侧 8A、输入 4.5A |
| 52.0–53.9°C | 继续暂停，限流：电池侧 5.5A、输入 3A |
| 54.0–55.9°C | 交还原厂温控（恢复 `mi_thermald`），限流：电池侧 3A、输入 2A |
| ≥ 56.0°C | 大幅限流：电池侧 1.5A、输入 1A |

- 降功率后温度回落到 48.8°C 才恢复满血（防抖），阈值与各档电流可在 `config.conf` 改。
- 电量 ≥85% 或未充电时不再干预，并恢复 `mi_thermald`（85% 以上是电压恒压收尾）。
- 满血状态下每约 30 秒做一次 ccc 探测：直接写 `constant_charge_current` 后读回，日志记录 `stuck`（写入生效）或 `overwritten`（被内核投票覆盖）。
- 可选硬熔断：`config.conf` 的 `SAFETY_CUTOFF_TEMP` 默认 0（禁用）；设为某温度后达到即交还原厂温控。

### 重要：模块删不掉的那一层

内核 JEITA 阶梯充电投票和恒压（CV）收尾在内核充电驱动里，KernelSU 模块只能清用户态投票、写可写上限节点，删不掉内核投票。实测内核 `constant_charge_current`（ccc）按电池温度分档：10–15°C 为 5.0A、28°C 左右 9.74A（迄今最高，约 40W 进电池）、35–40°C ≤7.43A、40–45°C 为 5.0A。v1.4 的 ccc 探测就是用来确认直写是否被内核覆盖；若日志显示 `overwritten`，要真正删除这层限制只能改内核（设备树 JEITA 表/充电驱动），模块层面做不到。

## 实测（酷态科 10 Plus + 6A 线，HyperOS 4）

- v1.0（只清投票）：被 `mi_thermald` 冷却投票覆盖，43.1°C/56% 时仅约 3.4W。
- v1.1（45°C 以下暂停 `mi_thermald`）：投票 15→0，65–69% 电量、43–45°C 平均约 22W；但 45°C 恢复 `mi_thermald` 时电流被砸到约 0.3A。
- v1.2（暂停延续到 48.9°C、49°C 交还）：58%→69% 约 4 分钟，平均进电池约 31W（起始 41.8°C）；45.0°C 切档时保持 5.82A（约 25W），不再断流。
- v1.3（加 WebUI）：2026-12-21 冷机测试 7%→13%、电池 13–14°C，平均约 18.4W、峰值快照 19.1W，ccc 卡 5.0A（低温 JEITA）。
- v1.4（删除全部温度分档 + ccc 探测）：交付后用户改为 50°C 起降功率，v1.5 在 v1.4 基础上恢复分档并把阈值抬到 50°C，ccc 探测与诊断转储保留。
- v1.5 实测（2026-12-21）：24%→84% 用时 22.2 分钟，平均进电池约 29.9W，峰值快照约 32.7W；ccc 探测 28 次全部 overwritten。后续研究确认：SM8650 的 JEITA/阶梯充电投票在 ADSP 电池管理固件（PMIC GLINK 后）运行，Linux 驱动只是转发投票，DTBO/内核/模块都抬不高固件投票上限，阶梯表在签名的 ADSP 固件镜像里。
- v1.7：新增小米 XM 运行时杠杆探测。首次充电（满血状态、电量 <70%、电池温度 <40°C 护栏内）自动逐个试 `/sys/class/qcom-battery/` 的 `thermal_remove`、`remove_temp_limit`、`constant_power`（若存在）、`mtbf_current`，每阶段记录 ccc 与实际电流，结束或护栏触发立即恢复原值；日志看 `lever` 行。任一杠杆能抬高平台电流，后续版本会把它做成常驻策略（带 40°C/70% 护栏）；全无反应则确认平台就是固件阶梯表。另外建议手动开 HyperOS 的「提升充电速度」（设置→电池→更多设置，如有）单独对比一轮。

## 打包与安装

```sh
zip -r Ruyi_67W_FullCharge_KSU_v1.7.zip module.prop customize.sh service.sh action.sh uninstall.sh config.conf README.md webroot/index.html
```

1. KernelSU 管理器 → 模块 → 从存储安装，选择 zip（覆盖安装即可）。
2. 重启。
3. 用支持小米 67W 协议的充电器 + 6A 线充电，点模块的「操作」按钮看实时温度/电流/功率，或打开 WebUI。

## 界面（v1.3 新增，v1.7 更新）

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

50°C 才降功率比原厂更激进：电池会更热、老化更快；低温大电流充电有锂析出风险（内核 JEITA 仍在压，但不要指望它兜底所有情况）。
充电避免边玩大型游戏、避免在高温环境/被窝里充电；电池温度可在 WebUI 实时看。
如机身异常发烫、鼓包或有异味，立即拔掉充电器并停用模块。刷机有风险，后果自负。
