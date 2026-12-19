# MIX Flip 一代 (ruyi) 67W 满血充电 — KernelSU 模块 v1.3

仅限小米 MIX Flip 一代（代号 `ruyi`，原厂 67W HyperCharge、4780mAh）。
安装脚本会校验设备代号，不是 ruyi 直接中止。已在 HyperOS 4 + KernelSU 系管理器（SukiSU Nova）实机验证。

## 策略

守护进程每 1 秒读取电池温度（`/sys/class/power_supply/battery/temp`）：

| 电池温度 | 行为 |
|---|---|
| < 45.0°C | 暂停 `mi_thermald` 并清除其降功率投票（`charge_control_limit` / 电池 cooling device），电流上限放开到原厂 67W 包络（电池侧 12.2A、输入 6.0A） |
| 45.0–46.9°C | 继续暂停 `mi_thermald`，模块自己限流：电池侧 8A、输入 4.5A |
| 47.0–48.9°C | 继续暂停，限流：电池侧 5.5A、输入 3A |
| 49.0–50.9°C | 交还原厂温控（恢复 `mi_thermald`），限流：电池侧 3A、输入 2A |
| ≥ 51.0°C | 大幅限流：电池侧 1.5A、输入 1A |

- 降功率后温度回落到 43.8°C 才恢复满血（防抖），阈值可在 `config.conf` 改。
- 电量 ≥85% 或未充电时不再干预，并恢复 `mi_thermald`。
- 只放开电流上限和清除温控投票；内核阶梯充电、JEITA、电压上限和硬件保护仍然有效，不会突破原厂 67W 硬件包络。暂停的只是 `mi_thermald` 的充电投票时段，CPU 等内核热区不受影响。

## 实测（酷态科 10 Plus + 6A 线，HyperOS 4）

- v1.0（只清投票）：被 `mi_thermald` 冷却投票覆盖，43.1°C/56% 时仅约 3.4W。
- v1.1（45°C 以下暂停 `mi_thermald`）：投票 15→0，65–69% 电量、43–45°C 平均约 22W；但 45°C 恢复 `mi_thermald` 时电流被砸到约 0.3A。
- v1.2（暂停延续到 48.9°C、49°C 交还）：58%→69% 约 4 分钟，平均进电池约 31W（起始 41.8°C）；45.0°C 切档时保持 5.82A（约 25W），不再断流。
- 低温低电量峰值尚未验证：日志中内核 `constant_charge_current` 最高 9.74A（约 40W 电池侧天花板），疑为 JEITA/阶梯充电温度档位所限。

## 打包与安装

```sh
zip -r Ruyi_67W_FullCharge_KSU_v1.3.zip module.prop customize.sh service.sh action.sh uninstall.sh config.conf README.md webroot/index.html
```

1. KernelSU 管理器 → 模块 → 从存储安装，选择 zip。
2. 重启。
3. 用支持小米 67W 协议的充电器 + 6A 线充电，点模块的「操作」按钮看实时温度/电流/功率。

## 界面（v1.3 新增）

模块带 WebUI：在 KernelSU / SukiSU 管理器里点模块的「WebUI」按钮打开，
每秒刷新显示当前充电功率（进电池）、电池电压/电流、USB 输入电压/电流、
电池温度、电量、充电协议状态（小米快充协商 / 普通 5V / 未充电）、
模块档位、内核限流 ccc、输入限流、温控投票和 mi_thermald 状态。
守护进程每秒把状态写到模块目录 `status.json`，界面读它渲染；
协议状态按 USB 侧电压判断（≥7.5V 为小米私有快充协商，约 5V 为未协商快充）。

## 日志与排查

- 日志：`/data/adb/modules/ruyi_67w_fullcharge/charge.log`，含每约 30 秒的功率快照（温度/电量/电池电流电压/USB 电压/各限流节点）。
- 停用/卸载模块后重启，即恢复原厂充电策略。

## 风险

解除温控降功率会让电池更热、老化更快；充电时避免边玩大型游戏、避免在高温环境/被窝里充电。
如机身异常发烫、鼓包或有异味，立即拔掉充电器并停用模块。刷机有风险，后果自负。
