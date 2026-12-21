#!/system/bin/sh
# KernelSU installer customization (sourced by the module installer)

DEVICE=$(getprop ro.product.device)
ui_print "- 检测到设备代号: $DEVICE"
if [ "$DEVICE" != "ruyi" ]; then
  abort "! 本模块仅限小米 MIX Flip 一代 (ruyi)，当前设备不是 ruyi，已中止安装。"
fi

ui_print "- MIX Flip (ruyi) 67W 满血充电 v1.7"
ui_print "- 策略: 电池 <50°C 满血 67W；50°C 起分级降功率；54°C 交还原厂温控；>=56°C 大幅限流"
ui_print "- v1.7: 首次充电时自动逐个探测小米 XM 运行时杠杆（40°C/70% 护栏内，自动恢复），结果看 charge.log 的 lever 行"
ui_print "- 电量 >=85% 后不干预，交给原厂恒压收尾"
ui_print "! 警告: 50°C 才降功率比原厂更激进，会加速电池老化，充电时请勿边玩大型游戏"
ui_print "! 如机身异常发烫、鼓包或有异味，立即拔掉充电器并停用本模块"

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
