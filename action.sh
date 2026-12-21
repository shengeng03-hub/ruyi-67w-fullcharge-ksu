#!/system/bin/sh
# KernelSU action button: show live charging status and recent log.
MODDIR=${0%/*}
echo "== MIX Flip (ruyi) 67W 满血充电 =="
echo "状态: $(cat /sys/class/power_supply/battery/status 2>/dev/null)"
TEMP=$(cat /sys/class/power_supply/battery/temp 2>/dev/null)
[ -n "$TEMP" ] && echo "电池温度: $((TEMP / 10)).$((TEMP % 10))°C (v1.4 无温度分档)"
echo "内核限流 ccc: $(cat /sys/class/power_supply/battery/constant_charge_current 2>/dev/null) uA"
echo "电量: $(cat /sys/class/power_supply/battery/capacity 2>/dev/null)%"
CUR=$(cat /sys/class/power_supply/battery/current_now 2>/dev/null)
VOL=$(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null)
echo "电池电流: ${CUR} uA"
echo "电池电压: ${VOL} uV"
if [ -n "$CUR" ] && [ -n "$VOL" ]; then
  # Power into the battery in mW, sign-independent
  P=$(( CUR * VOL / 1000000000 ))
  [ "$P" -lt 0 ] && P=$(( -P ))
  echo "入电功率约: ${P} mW"
fi
echo "温控投票 charge_control_limit: $(cat /sys/class/power_supply/battery/charge_control_limit 2>/dev/null)"
echo
echo "== 最近日志 =="
tail -n 30 "$MODDIR/charge.log" 2>/dev/null || echo "暂无日志，重启后生效"
