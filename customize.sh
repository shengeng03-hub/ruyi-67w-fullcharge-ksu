#!/system/bin/sh
# KernelSU installer customization (sourced by the module installer)

DEVICE=$(getprop ro.product.device)
ui_print "- 检测到设备代号: $DEVICE"
if [ "$DEVICE" != "ruyi" ]; then
  abort "! 本模块仅限小米 MIX Flip 一代 (ruyi)，当前设备不是 ruyi，已中止安装。"
fi

ui_print "- MIX Flip (ruyi) 67W 满血充电 v1.4"
ui_print "- 策略: 删除全部温度分档，充电全程满血上限（内核 JEITA/恒压保护仍在）"
ui_print "- 电量 >=85% 后不干预，交给原厂恒压收尾"
ui_print "! 警告: 本版无温度保护，高温满血充电会加速电池老化、有鼓包风险"
ui_print "! 充电请勿离人、勿边玩大型游戏、勿盖被子；电池温度可在 WebUI 实时看"
ui_print "! 如机身异常发烫、鼓包或有异味，立即拔掉充电器并停用本模块"
ui_print "! 想恢复保命熔断: 改 config.conf 的 SAFETY_CUTOFF_TEMP=550 后重启"

set_perm_recursive "$MODPATH" 0 0 0755 0644
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
